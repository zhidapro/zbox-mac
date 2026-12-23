import AppKit
import ToolboxCore
import ToolboxUI
import PluginPackages
import AppUpdates

/// Opt-in development driver over inherited pipes. No listening port or public action endpoint.
extension HostApp {
    func testCommand(_ request: Message) {
        func respond(_ action: String = "ok", _ values: [String: String] = [:]) { testing?.send(Message(action, id: request.id, values)) }
        let id = request.values["plugin"] ?? "dev.native"
        switch request.action {
        case "update.inspect":
            respond("update", ["status": updater.status, "version": updater.release?.version ?? ""])
        case "update.preview":
            do {
                updater.release = try AppRelease.parse(Data((request.values["manifest"] ?? "").utf8), version: request.values["version"] ?? "", system: "26.0.0")
                window?.refreshUpdate(); respond()
            } catch { respond("error", ["message": error.localizedDescription]) }
        case "ui.hover":
            func findTile(_ view: NSView) -> LauncherTile? {
                if let tile = view as? LauncherTile, tile.id == id { return tile }
                return view.subviews.lazy.compactMap(findTile).first
            }
            guard let root = window?.contentView, let tile = findTile(root) else { respond("error"); return }
            tile.setHovered(request.values["hovered"] == "true"); respond()
        case "ui.cards":
            guard let window, let root = window.contentView else { respond("error"); return }
            window.contentView?.layoutSubtreeIfNeeded()
            func cards(_ view: NSView) -> [[String: String]] {
                let state = (view as? DiscoveryCard)?.hoverState ?? ((view as? CardButton)?.lightApp == true ? (view as? CardButton)?.hoverState : nil)
                if let state {
                    let rect = window.convertToScreen(view.convert(view.bounds.intersection(view.visibleRect), to: nil))
                    return [["hovered": String(state.hovered), "x": String(Double(rect.minX)), "y": String(Double((NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY)), "width": String(Double(rect.width)), "height": String(Double(rect.height)), "key": String(window.isKeyWindow)]]
                }
                return view.subviews.flatMap(cards)
            }
            let data = try! JSONEncoder().encode(cards(root))
            respond("cards", ["json": String(data: data, encoding: .utf8)!])
        case "clipboard.blacklist.add":
            guard let window, let data = request.values["paths"]?.data(using: .utf8),
                  let paths = try? JSONDecoder().decode([String].self, from: data) else { respond("error"); return }
            do { try window.addClipboardExcludedApps(paths.map { URL(fileURLWithPath: $0) }); respond() }
            catch { respond("error", ["code": error.localizedDescription]) }
        case "permission.accessibility":
            testingAccessibilityDenied = request.values["denied"] == "true"; respond()
        case "inspect":
            var result = processMetrics()
            result["plugins"] = runtime.runs.map { "\($0.key):\($0.value.process.processIdentifier)" }.sorted().joined(separator: ",")
            result["sessionFiles"] = String((try? FileManager.default.subpathsOfDirectory(atPath: runtime.sessionRoot.path).filter { $0.hasSuffix(".png") }.count) ?? -1)
            result["windowNumber"] = window.map { String($0.windowNumber) }
            result["frontmostBundle"] = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "unknown"
            if let window, let header = window.windowHeader {
                let center = header.convert(NSPoint(x: 0, y: header.bounds.midY), to: nil).y
                let offsets = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { type -> Double? in
                    guard let button = window.standardWindowButton(type) else { return nil }
                    return Double(button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil).y - center)
                }
                result["buttonOffsets"] = offsets.map(String.init(describing:)).joined(separator: ",")
            }
            respond("metrics", result)
        case "plugin.inspect":
            guard let run = runtime.runs[id] else { respond("absent"); return }
            run.send(Message("inspect")) { message in respond(message.action, message.values) }
        case "window.open": let start = monotonicMS(); showWindow(); respond("opened", ["elapsedMS": String(monotonicMS() - start)])
        case "window.close": window?.close(); respond()
        case "window.frame":
            guard let window else { respond("error"); return }
            if request.values["x"] != nil {
                let values = ["x", "y", "width", "height"].compactMap { request.values[$0].flatMap(Double.init) }
                guard values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 else { respond("error"); return }
                window.setFrame(CGRect(x: values[0], y: values[1], width: values[2], height: values[3]), display: true)
            }
            let frame = window.frame
            respond("window.frame", ["x": String(Double(frame.minX)), "y": String(Double(frame.minY)),
                                     "width": String(Double(frame.width)), "height": String(Double(frame.height))])
        case "navigate": window?.navigate(request.values["page"] ?? "home"); window?.displayIfNeeded(); respond()
        case "statistics.inspect":
            let records: [String: PluginUsage]
            do { records = try runtime.usage.snapshot() }
            catch { respond("error", ["message": error.localizedDescription]); return }
            let summaries = records.mapValues { ["name": $0.name, "count": String($0.count), "duration": String($0.duration), "lastUsed": String($0.lastUsed?.timeIntervalSince1970 ?? 0)] }
            let data = try! JSONEncoder().encode(summaries)
            respond("statistics", ["json": String(data: data, encoding: .utf8)!, "range": String(window?.usageRange.rawValue ?? -1), "plugin": window?.usagePlugin ?? "", "page": window?.page ?? ""])
        case "ui.popup":
            func picker(_ view: NSView) -> Popup? {
                if let control = view as? Popup, control.identifier?.rawValue == request.values["identifier"] { return control }
                return view.subviews.lazy.compactMap(picker).first
            }
            guard let control = window?.contentView.flatMap(picker),
                  let index = control.choices.firstIndex(where: { $0.1 == request.values["value"] }) else { respond("error"); return }
            control.selectItem(at: index); control.sendAction(control.action, to: control.target); respond()
        case "statistics.select":
            func picker(_ view: NSView) -> NSPopUpButton? { (view as? NSPopUpButton) ?? view.subviews.lazy.compactMap(picker).first }
            guard window?.page == "statistics", let root = window?.contentView, let control = picker(root),
                  let item = control.itemArray.first(where: { ($0.representedObject as? String ?? "") == (request.values["plugin"] ?? "") }) else { respond("error"); return }
            control.select(item); control.sendAction(control.action, to: control.target); respond()
        case "ui.export":
            guard let view = request.values["frame"] == "true" ? window?.contentView?.superview : window?.contentView,
                  let path = request.values["path"] else { respond("error"); return }
            view.layoutSubtreeIfNeeded()
            let image: NSBitmapImageRep?
            if request.values["scale"] == "2" {
                image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width * 2),
                                         pixelsHigh: Int(view.bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                image?.size = view.bounds.size
            } else { image = view.bitmapImageRepForCachingDisplay(in: view.bounds) }
            guard let rep = image else { respond("error"); return }
            view.cacheDisplay(in: view.bounds, to: rep)
            do { try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)); respond() }
            catch { respond("error") }
        case "ui.settings.state":
            guard let window else { respond("error"); return }
            window.contentView?.layoutSubtreeIfNeeded()
            respond("settings", ["categories": window.categories.keys.sorted().joined(separator: ","),
                                 "selected": window.categoryButtons.filter { $0.value.selected || $0.value.state == .on }.keys.sorted().joined(separator: ","),
                                 "innerY": String(Double(window.settingsScroll?.contentView.bounds.minY ?? 0)),
                                 "outerY": String(Double(window.scroll?.contentView.bounds.minY ?? 0))])
        case "ui.window.key":
            guard let window, let code = request.values["code"].flatMap(UInt16.init),
                  let key = [12: "q", 13: "w", 46: "m"][code] else { respond("error"); return }
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
            if code == 12 {
                respond("key.sent")
                DispatchQueue.main.async { NSApp.sendEvent(event) }
                return
            }
            _ = window.performKeyEquivalent(with: event)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in respond("window", ["miniaturized": String(window.isMiniaturized), "alive": String(!quitting)]) }
        case "ui.section": window?.selectCategory(request.values["title"] ?? ""); respond()
        case "ui.search", "ui.search.state":
            func find(_ view: NSView) -> NSSearchField? {
                if let field = view as? NSSearchField, field.accessibilityLabel() == request.values["label"] { return field }
                return view.subviews.lazy.compactMap(find).first
            }
            guard let field = request.values["label"] == nil ? window?.search : window?.contentView.flatMap(find) else { respond("error"); return }
            if request.action == "ui.search.state" {
                respond("search", ["identity": String(describing: ObjectIdentifier(field)), "text": field.stringValue,
                                   "query": window?.query ?? "", "focused": String(field.currentEditor() != nil),
                                   "immediate": String(field.sendsSearchStringImmediately), "wholeString": String(field.sendsWholeSearchString),
                                   "large": String(field.controlSize == .large), "width": String(describing: field.frame.width), "height": String(describing: field.frame.height),
                                   "placeholder": field.placeholderString ?? ""]); return
            }
            if request.values["focus"] == "true" { window?.makeFirstResponder(field) }
            if let operation = request.values["operation"] {
                guard let editor = field.currentEditor() as? NSTextView else { respond("error"); return }
                let text = request.values["query"] ?? ""
                switch operation {
                case "insert": editor.insertText(text, replacementRange: editor.selectedRange())
                case "mark": editor.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0), replacementRange: editor.selectedRange())
                case "commit": editor.insertText(text, replacementRange: editor.markedRange())
                case "clear":
                    guard let cell = field.cell as? NSSearchFieldCell else { respond("error"); return }
                    cell.cancelButtonCell?.performClick(field)
                default: respond("error"); return
                }
                respond(); return
            }
            field.stringValue = request.values["query"] ?? ""; field.sendAction(field.action, to: field.target); respond()
        case "ui.snapshot":
            func texts(_ view: NSView) -> [String] {
                guard !view.isHidden else { return [] }
                return (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(texts)
            }
            respond("snapshot", ["page": window?.page ?? "", "text": window?.contentView.map { texts($0).joined(separator: "\n") } ?? "",
                                 "clipboard": NSPasteboard.general.string(forType: .string) ?? ""])
        case "ui.launcher":
            guard let window, window.page == "home", let root = window.contentView else { respond("error"); return }
            func tiles(_ view: NSView) -> [String] {
                if let tile = view as? LauncherTile { return [tile.id] }
                return ((view as? NSStackView)?.arrangedSubviews ?? view.subviews).flatMap(tiles)
            }
            respond("launcher", ["ids": tiles(root).joined(separator: ","), "query": window.homeQuery,
                                 "immediate": String(window.search?.sendsSearchStringImmediately == true),
                                 "searchFocused": String(window.search?.currentEditor() != nil)])
        case "ui.drag":
            guard let window, let root = window.contentView,
                  let from = request.values["from"], let to = request.values["to"] else { respond("error"); return }
            root.layoutSubtreeIfNeeded()
            func find(_ view: NSView, _ id: String) -> NSView? {
                if view.identifier?.rawValue == id { return view }
                return view.subviews.lazy.compactMap { find($0, id) }.first
            }
            guard let source = find(root, from) as? HotNewsHandle, let target = find(root, to) as? HotNewsHandle else {
                respond("error"); return
            }
            func mouse(_ type: NSEvent.EventType, at view: NSView) -> NSEvent? {
                let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
                return NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                         clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
            }
            guard let down = mouse(.leftMouseDown, at: source), let move = mouse(.leftMouseDragged, at: target),
                  let up = mouse(.leftMouseUp, at: target),
                  root.hitTest(root.superview?.convert(down.locationInWindow, from: nil) ?? down.locationInWindow) === source else {
                respond("error"); return
            }
            source.mouseDown(with: down)
            source.mouseDragged(with: move)
            if let path = request.values["export"], let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                root.cacheDisplay(in: root.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            source.mouseUp(with: up)
            respond()
        case "ui.click":
            func find(_ view: NSView) -> NSView? {
                let matches = request.values["identifier"].map { view.identifier?.rawValue == $0 } ?? (view.accessibilityLabel() == request.values["title"])
                if matches, view is NSButton || view is CardButton || view is LauncherTile { return view }
                return view.subviews.lazy.compactMap(find).first
            }
            guard let root = window?.contentView, let control = find(root) else { respond("error"); return }
            var dialogs = request.values["dialogs"].flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode([[String: String]].self, from: $0) } ?? []
            var timer: Timer?
            func scheduleDialog() {
                guard !dialogs.isEmpty else { return }
                timer = Timer(timeInterval: 0.05, repeats: false) { _ in
                    guard let dialog = dialogs.first else { return }
                    guard let root = NSApp.modalWindow?.contentView else { scheduleDialog(); return }
                    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
                    let views = descendants(root)
                    let buttons = views.compactMap { $0 as? NSButton }.filter { $0.title == dialog["button"] }
                    let index = Int(dialog["index"] ?? "0") ?? 0
                    guard buttons.indices.contains(index) else { scheduleDialog(); return }
                    let button = buttons[index]
                    if let path = dialog["export"], let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                        root.cacheDisplay(in: root.bounds, to: rep); try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                    }
                    if let value = dialog["operation"] { views.compactMap { $0 as? NSPopUpButton }.first?.selectItem(withTitle: value) }
                    if let value = dialog["field"], let field = views.compactMap({ $0 as? NSTextField }).first(where: { $0.isEditable }) {
                        if let editor = field.currentEditor() { editor.string = value }
                        field.stringValue = value
                    }
                    if let value = dialog["text"] { views.compactMap { $0 as? NSTextView }.first(where: { $0.isEditable && !$0.isFieldEditor })?.string = value }
                    if let value = dialog["group"] { views.compactMap { $0 as? NSPopUpButton }.first?.selectItem(withTitle: value) }
                    dialogs.removeFirst()
                    scheduleDialog()
                    button.performClick(nil)
                }
                if let timer { RunLoop.main.add(timer, forMode: .modalPanel) }
            }
            scheduleDialog()
            defer { timer?.invalidate() }
            if let picker = control as? NSPopUpButton, let title = request.values["item"] {
                guard let item = picker.item(withTitle: title) else { respond("error"); return }
                if picker.pullsDown {
                    guard let action = item.action else { respond("error"); return }
                    NSApp.sendAction(action, to: item.target, from: item)
                } else { picker.select(item); picker.sendAction(picker.action, to: picker.target) }
            }
            else if let button = control as? NSButton { button.performClick(nil) }
            else if let card = control as? CardButton { _ = card.accessibilityPerformPress() }
            else if let tile = control as? LauncherTile {
                if let rawCode = request.values["keyCode"], let code = UInt16(rawCode),
                   let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber, context: nil, characters: code == 49 ? " " : "\r", charactersIgnoringModifiers: code == 49 ? " " : "\r", isARepeat: false, keyCode: code) {
                    window?.makeFirstResponder(tile); window?.sendEvent(event); respond(); return
                }
                let point = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
                guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
                      let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: window!.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0) else { respond("error"); return }
                tile.mouseDown(with: down); tile.mouseUp(with: up)
            }
            respond()
        case "ui.resize":
            window?.setContentSize(NSSize(width: Double(request.values["width"] ?? "1280") ?? 1280, height: Double(request.values["height"] ?? "824") ?? 824)); respond()
        case "market.inspect":
            let installed = runtime.states.filter { $0.value.installed }.keys.sorted()
            respond("market", ["welcome": String(market.needsWelcome), "installed": installed.joined(separator: ","),
                               "active": market.progress.keys.sorted().joined(separator: ","),
                               "failed": market.failures.keys.sorted().joined(separator: ","),
                               "updates": market.updateIDs.joined(separator: ","), "error": market.catalogError ?? "",
                               "refreshing": String(market.refreshing), "ids": market.ids.joined(separator: ",")])
        case "market.refresh": market.refresh(force: true); respond()
        case "market.cancel": market.cancel(id); respond()
        case "install":
            if id.hasPrefix("official.") {
                market.install(id) { result in
                    do {
                        _ = try result.get()
                        try self.runtime.finishWelcome()
                        respond()
                    } catch { respond("error", ["code": "install_failed", "message": error.localizedDescription]) }
                }
            } else {
                do { try runtime.install(id); respond() } catch { respond("error", ["code": "install_failed", "message": error.localizedDescription]) }
            }
        case "package.review":
            guard let path = request.values["path"] else { respond("error"); return }
            application(NSApp, open: [URL(fileURLWithPath: path)])
            respond()
        case "package.review.state":
            let inspection = window?.localInspection, preview = inspection?.preview
            respond("review", ["id": preview?.manifest.id ?? "", "issue": inspection?.issue ?? "",
                               "kind": preview.map { String(describing: $0.kind) } ?? "",
                               "active": String(importingPackage), "previous": runtime.previousVersion(id) ?? "",
                               "granted": runtime.localPermissions(id).sorted().joined(separator: ","),
                               "adoption": String(runtime.needsLocalAdoption(id))])
        case "package.restore", "package.adopt":
            let done: (Result<String, Error>) -> Void = { result in
                do { respond("installed", ["plugin": try result.get()]) }
                catch { respond("error", ["message": error.localizedDescription]) }
            }
            if request.action == "package.restore" { runtime.restoreLocal(id, completion: done) }
            else { runtime.adoptLocal(id, completion: done) }
        case "package.import":
            guard let path = request.values["path"] else { respond("error"); return }
            runtime.importPackage(PluginInstallRequest(file: URL(fileURLWithPath: path))) { result in
                switch result {
                case .success(let id): respond("installed", ["plugin": id])
                case .failure(let error): respond("error", ["message": error.localizedDescription])
                }
            }
        case "actions.list":
            guard let manifest = runtime.manifests[id], let data = try? JSONEncoder().encode(manifest.declaredActions) else { respond("error"); return }
            respond("actions", ["json": String(data: data, encoding: .utf8)!])
        case "actions.invoke":
            let arguments = request.values["arguments"].flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
            let invocation = PluginInvocation(pluginID: id, action: request.values["action"] ?? "open", arguments: arguments)
            runtime.invokeAction(invocation, forAgent: request.values["agent"] == "true") { result in
                let data = try! JSONEncoder().encode(result)
                respond(result.ok ? "action.completed" : "error", ["json": String(data: data, encoding: .utf8)!])
            }
        case "shortcut.inspect":
            let key = request.values["key"] ?? id
            let number = shortcutNumbers[key]
            func find(_ view: NSView) -> NSView? {
                if view.identifier?.rawValue == "shortcut.clear." + key { return view }
                return view.subviews.lazy.compactMap(find).first
            }
            let clear = window?.contentView.flatMap(find) as? NSButton
            respond("shortcut", ["configured": String(preferences.shortcuts[key] != nil),
                                 "registered": String(number.flatMap { hotkeys.refs[$0] } != nil),
                                 "hasAction": String(number.flatMap { hotkeys.actions[$0] } != nil),
                                 "clearVisible": String(clear != nil), "clearEnabled": String(clear?.isEnabled == true),
                                 "failure": shortcutFailures[key] ?? ""])
        case "shortcut.input":
            let key = request.values["key"] ?? id
            func find(_ view: NSView) -> ShortcutField? {
                if let field = view as? ShortcutField, field.identifier?.rawValue == key { return field }
                return view.subviews.lazy.compactMap(find).first
            }
            guard let window, let field = window.contentView.flatMap(find),
                  let code = UInt16(request.values["code"] ?? ""),
                  let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(request.values["flags"] ?? "0") ?? 0), timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) else { respond("error"); return }
            window.makeFirstResponder(field); field.keyDown(with: event); respond()
        case "shortcut.bind":
            let success = bind(request.values["key"] ?? id, code: UInt16(request.values["code"] ?? "18") ?? 18, flags: NSEvent.ModifierFlags(rawValue: UInt(request.values["flags"] ?? "1572864") ?? 1572864), display: "Synthetic test binding")
            respond(success ? "ok" : "error")
        case "shortcut.key":
            guard let target = runtime.runs["dev.native"]?.process.processIdentifier,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
                  let code = UInt16(request.values["code"] ?? ""),
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { respond("error", ["code": "synthetic_target_not_focused"]); return }
            down.flags = [.maskCommand, .maskControl, .maskAlternate]; up.flags = down.flags
            down.post(tap: .cghidEventTap); up.post(tap: .cghidEventTap); respond()
        case "tool.open": openTool(id); respond()
        case "panel.key":
            guard id == "official.clipboard", let target = runtime.runs[id]?.process.processIdentifier,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
                  let code = UInt16(request.values["code"] ?? ""),
                  let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
                  let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { respond("error"); return }
            down.flags = []; up.flags = []
            down.postToPid(target); up.postToPid(target); respond()
        case "enable": runtime.setEnabled(id, true) { respond($0 ? "ok" : "error") }
        case "disable": runtime.setEnabled(id, false, decision: request.values["decision"]) { respond($0 ? "ok" : "cancelled") }
        case "uninstall": runtime.uninstall(id, decision: request.values["decision"]) { respond($0 ? "ok" : "cancelled") }
        case "invoke":
            let started = monotonicMS()
            var values = request.values; values["plugin"] = nil
            invoke(id, action: values.removeValue(forKey: "command") ?? "open", values: values) { message in
                var values = message.values; values["elapsedMS"] = String(monotonicMS() - started)
                respond(message.action, values)
            }
        case "capture":
            capture(exercise: true, values: request.values) { message in respond(message.action, message.values) }
        case "context":
            preferences.theme = request.values["theme"] ?? "system"; preferences.language = request.values["language"] ?? "zh-CN"
            savePreferences(); respond()
        case "fixture":
            window?.orderOut(nil)
            guard let screen = NSScreen.main else { respond("error"); return }
            let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue - 1)
            window.isReleasedWhenClosed = false; window.contentView = CalibrationView(frame: CGRect(origin: .zero, size: screen.frame.size))
            window.orderFrontRegardless(); window.displayIfNeeded(); fixture = window
            respond("fixture.ready", ["widthPoints": String(describing: screen.frame.width), "heightPoints": String(describing: screen.frame.height), "scale": String(describing: screen.backingScaleFactor), "windowNumber": String(window.windowNumber)])
        case "fixture.close": fixture?.close(); fixture = nil; respond()
        case "fixture.lower": fixture?.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1); respond()
        case "clipboard.inspect":
            if let image = NSImage(pasteboard: .general), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                respond("clipboard.image", ["width": String(cg.width), "height": String(cg.height)])
            } else { respond("empty") }
        case "clipboard.write":
            NSPasteboard.general.clearContents()
            if request.values["kind"] == "files", let data = request.values["files"]?.data(using: .utf8), let paths = try? JSONDecoder().decode([String].self, from: data) {
                respond(NSPasteboard.general.writeObjects(paths.map { NSURL(fileURLWithPath: $0) }) ? "ok" : "error")
            } else if request.values["kind"] == "image" {
                let size = NSSize(width: max(1, min(4096, Int(request.values["width"] ?? "40") ?? 40)), height: max(1, min(4096, Int(request.values["height"] ?? "30") ?? 30)))
                let image = NSImage(size: size, flipped: false) { bounds in NSColor.blue.setFill(); bounds.fill(); return true }
                respond(NSPasteboard.general.writeObjects([image]) ? "ok" : "error")
            } else { respond(NSPasteboard.general.setString(request.values["text"] ?? "synthetic", forType: .string) ? "ok" : "error") }
        case "clipboard.text": respond("text", ["text": NSPasteboard.general.string(forType: .string) ?? ""])
        case "quit": respond(); quit(forUpdate: request.values["forUpdate"] == "true")
        default: respond("error", ["code": "unknown_test_action"])
        }
    }
}

final class CalibrationView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(srgbRed: 0.965, green: 0.973, blue: 0.988, alpha: 1).setFill(); bounds.fill()
        for x in stride(from: 0, to: Int(bounds.width), by: 80) {
            for y in stride(from: 0, to: Int(bounds.height), by: 80) {
                if (x / 80 + y / 80) % 2 == 0 {
                    NSColor(srgbRed: 0.88, green: 0.92, blue: 0.99, alpha: 1).setFill()
                    CGRect(x: x, y: y, width: 80, height: 80).fill()
                }
            }
        }
        Style.blue.setFill(); CGRect(x: 0, y: bounds.height - 100, width: bounds.width, height: 100).fill()
        NSColor.systemOrange.setFill(); CGRect(x: 0, y: 0, width: bounds.width, height: 80).fill()
        ("ZBox · 合成测试画面 · \(Int(bounds.width)) × \(Int(bounds.height)) pt" as NSString).draw(at: CGPoint(x: 130, y: 580), withAttributes: [.font: NSFont.systemFont(ofSize: 38, weight: .semibold), .foregroundColor: NSColor.labelColor])
        ("ScreenCaptureKit → 单屏选区 → 矩形 / 箭头 / 文字 / 马赛克 → PNG → 独立贴图进程" as NSString).draw(at: CGPoint(x: 130, y: 520), withAttributes: [.font: NSFont.systemFont(ofSize: 21), .foregroundColor: Style.blue])
    }
}
