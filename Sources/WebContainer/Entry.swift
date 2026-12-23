import AppKit
import WebKit
import UniformTypeIdentifiers
import ToolboxCore
import ToolboxUI

final class CloseReminderPanel: NSPanel {
    override func cancelOperation(_ sender: Any?) { NSApp.stopModal(withCode: .cancel) }
}

final class ContextWebView: WKWebView {
    var appearanceChanged: (() -> Void)?
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); appearanceChanged?() }
}

@main
final class WebApp: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    let connection = PluginConnection()
    var local: LocalWebSession?
    var localResources: LocalWebResources?
    var expiration: Timer?
    weak var localSavePanel: NSSavePanel?
    var initialized = false
    var window: NSWindow?
    var web: WKWebView?
    var root: URL?
    var manifest: Manifest?
    var dirty = false
    var confirmBeforeClosing = false
    var settings: [String: String] = [:]
    var clipboardGrant: String?
    var context = ["theme": "system", "language": "zh-CN"]
    var pendingOpens: [Message] = []
    var pageReady = false
    var actionRequests: [String: Message] = [:]
    var networkRequests: [String: WebNetworkRequest] = [:]
    var modelRequests: [String: (task: UserModelRequest, model: UserModelEndpoint)] = [:]
    var modelStore: UserModelStore? {
        guard let manifest, manifest.web?.userConfiguredModels == true,
              let path = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"] else { return nil }
        return UserModelStore(plugin: manifest.id, root: URL(fileURLWithPath: path).deletingLastPathComponent())
    }
    let anonymousCookies = URLSessionConfiguration.ephemeral.httpCookieStorage
    var storage: WebStorage?
    let transfers = BoundedTransfers()
    var exportDirectory: URL?
    var exportJournal: ExportJournal?
    var imageRequests: [String: PublicImageRequest] = [:]
    var wakeObserver: NSObjectProtocol?
    var clockObserver: NSObjectProtocol?
    static func main() {
        let app = NSApplication.shared; let delegate = WebApp(); app.delegate = delegate
        app.setActivationPolicy(.accessory); app.run()
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), application = NSMenuItem(), edit = NSMenuItem()
        application.submenu = NSMenu(); application.submenu?.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"); menu.addItem(application)
        edit.submenu = NSMenu(title: "Edit")
        for (title, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")] { edit.submenu?.addItem(withTitle: title, action: action, keyEquivalent: key) }
        menu.addItem(edit); NSApp.mainMenu = menu
        connection.receive = { [weak self] in self?.receive($0) }
        connection.inspect = { [weak self] in
            var values = ["dirty": String(self?.dirty ?? false), "windows": self?.window == nil ? "0" : "1",
                          "windowNumber": self?.window.map { String($0.windowNumber) } ?? ""]
            if let self, local != nil {
                values["pageReady"] = String(pageReady)
                values["initialized"] = String(initialized)
            }
            return values
        }
        connection.start(readyValues: ["localWebPolicy": "1", "bridgeVersion": "1"])
    }
    func receive(_ request: Message) {
        switch request.action {
        case "web.policy": receivePolicy(request)
        case "settings":
            settings = request.values
            for item in Array(modelRequests.values) {
                if (try? selectedModel(item.model.id, revision: item.model.revision)) == nil { item.task.cancel() }
            }
            if settings["readClipboardOnOpen"] != "true" { clipboardGrant = nil }
            confirmBeforeClosing = request.values["confirmBeforeClosing"] == "true"
            publishSettings()
            connection.reply(request)
        case "context":
            context = request.values; applyContext(context)
            updateWindowTitle()
            guard let data = try? JSONEncoder().encode(effectiveContext()), let json = String(data: data, encoding: .utf8) else { return }
            web?.evaluateJavaScript("window.__toolboxContext(\(json))", completionHandler: nil)
        case "open":
            do { try open(request) }
            catch { connection.reply(request, "error", ["code": "invalid_package"]); NSApp.terminate(nil) }
        case "prepareClose":
            let allow = confirmClose(testDecision: request.values["decision"])
            connection.reply(request, "close.prepared", ["allowed": String(allow)])
        case "action.invoke":
            guard let action = request.values["action"],
                  manifest?.declaredActions.contains(where: { $0.id == action && $0.id != "open" }) == true,
                  let data = request.values["arguments"]?.data(using: .utf8),
                  let arguments = try? JSONDecoder().decode([String: String].self, from: data),
                  let manifest, web != nil, local == nil || (local?.active == true && pageReady), actionRequests.count < 32 else {
                connection.reply(request, "error", ["code": "invalid_action"]); return
            }
            let invocation = PluginInvocation(pluginID: manifest.id, action: action, arguments: arguments, requestID: request.id)
            guard (try? invocation.validate(manifest: manifest, forAgent: false)) != nil,
                  let encoded = try? JSONEncoder().encode(invocation), let json = String(data: encoded, encoding: .utf8) else {
                connection.reply(request, "error", ["code": "invalid_arguments"]); return
            }
            actionRequests[request.id] = request
            web?.evaluateJavaScript("window.__toolboxInvoke(\(json)); null") { [weak self] _, error in
                if error != nil, let pending = self?.actionRequests.removeValue(forKey: request.id) {
                    self?.connection.reply(pending, "error", ["code": "action_failed"])
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                if let pending = self?.actionRequests.removeValue(forKey: request.id) { self?.connection.reply(pending, "error", ["code": "timeout"]) }
            }
        case "stop": destroy(); connection.reply(request); NSApp.terminate(nil)
        case "web.edit" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            web?.evaluateJavaScript("document.querySelector('textarea').value='Synthetic test draft'; document.querySelector('textarea').dispatchEvent(new Event('input'))") { [weak self] _, error in
                self?.connection.reply(request, error == nil ? "edited" : "error")
            }
        case "web.evaluate" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            web?.evaluateJavaScript(request.values["script"] ?? "null") { [weak self] result, error in
                self?.connection.reply(request, error == nil ? "evaluated" : "error", ["result": result.map { String(describing: $0) } ?? "null"])
            }
        case "web.window" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            guard let window else { connection.reply(request, "error"); return }
            if let width = request.values["width"].flatMap(Double.init), let height = request.values["height"].flatMap(Double.init) {
                let minimum = window.contentMinSize
                window.setContentSize(NSSize(width: max(minimum.width, width), height: max(minimum.height, height)))
            }
            if request.values["minimize"] == "true" { window.miniaturize(nil) }
            let size = window.contentView?.bounds.size ?? .zero
            connection.reply(request, "window", ["title": window.title, "width": String(Double(size.width)), "height": String(Double(size.height)), "miniaturized": String(window.isMiniaturized)])
            if request.values["close"] == "true" { window.performClose(nil) }
            if request.values["key"] == "q", let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "q", charactersIgnoringModifiers: "q", isARepeat: false, keyCode: 12) {
                _ = NSApp.mainMenu?.performKeyEquivalent(with: event)
            }
        case "web.screenshot" where ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1":
            guard let path = request.values["path"] else { return }
            web?.takeSnapshot(with: nil) { [weak self] image, error in
                guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { self?.connection.reply(request, "error"); return }
                do { try writePNG(cg, to: URL(fileURLWithPath: path)); self?.connection.reply(request, "exported") }
                catch { self?.connection.reply(request, "error") }
            }
        default: connection.reply(request, "error", ["code": "unknown_action"])
        }
    }
    func effectiveContext() -> [String: String] {
        let theme = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "dark" : "light"
        var value = local?.manifest.schemaVersion == 3 ? context.filter { ["theme", "language"].contains($0.key) } : context
        value["icon"] = manifest?.iconPath()
        return value.merging(["theme": context["theme"] == "system" ? theme : context["theme"] ?? theme, "language": context["language"] ?? "zh-CN"]) { _, new in new }
    }
    func open(_ request: Message) throws {
        guard Set(request.values.keys).isSubset(of: ["root", "userInitiated"]), let path = request.values["root"],
              request.values["userInitiated"] == nil || ["true", "false"].contains(request.values["userInitiated"]!) else {
            connection.reply(request, "error", ["code": "invalid_arguments"]); return
        }
        if let local {
            guard local.active else {
                connection.reply(request, "error", ["code": "permission_revoked"])
                return
            }
            guard local.policy.root.resolvingSymlinksInPath().path == URL(fileURLWithPath: path).resolvingSymlinksInPath().path else { throw WireError.invalid }
        }
        if web != nil {
            guard root?.path == URL(fileURLWithPath: path).resolvingSymlinksInPath().path else { throw WireError.invalid }
            if window?.isMiniaturized == true { window?.deminiaturize(nil) }
            window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            emitLifecycle("resume")
            if pageReady { notifyOpen(request); connection.reply(request, "opened", ["state": "opened"]) }
            else if pendingOpens.count < 32 { pendingOpens.append(request) }
            else { connection.reply(request, "error", ["code": "busy"]) }
            return
        }
        let root = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath()
        let manifest: Manifest
        if let local {
            manifest = local.manifest
        } else {
            // Only existing official and development sessions use the old, file-based loader.
            manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: root.appendingPathComponent("manifest.json")))
            guard manifest.runtime == "web", manifest.schemaVersion < 3,
                  manifest.id.hasPrefix("official.") || manifest.id.hasPrefix("dev.") else { throw WireError.invalid }
        }
        let entry = try manifest.resolvedEntry(in: root)
        Assets.configureApplicationIcon(root: root)
        self.root = root; self.manifest = manifest; pendingOpens = [request]
        if local == nil, manifest.capabilities.contains("file.export"), let path = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"] {
            exportJournal = ExportJournal(root: URL(fileURLWithPath: path).deletingLastPathComponent()); exportJournal?.cleanup()
        }
        if let configuration = manifest.web {
            if let local {
                storage = WebStorage(root: local.policy.businessRoot, configuration: configuration, local: true)
            } else if let path = ProcessInfo.processInfo.environment["TOOLBOX_WINDOW_STATE_DIRECTORY"] {
                storage = WebStorage(root: URL(fileURLWithPath: path).deletingLastPathComponent(), configuration: configuration)
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.emitLifecycle("resume") }
        clockObserver = NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in self?.emitLifecycle("clockChanged") }
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        if let local {
            let resources = try LocalWebResources(session: local)
            resources.configure(config, gestures: self)
            self.localResources = resources
        }
        config.userContentController.add(self, name: "toolbox")
        let json = String(data: try JSONEncoder().encode(effectiveContext()), encoding: .utf8)!
        let settingsJSON = String(data: try encodedSettings(), encoding: .utf8)!
        let extraAPI = local == nil ? "" : """
            bridgeVersion: 1,
            capabilities: Object.freeze({get: () => send('capabilities.get', null), onChanged: f => subscribe('capabilities', f)}),
        """
        let readyAPI = local == nil ? "" : "ready: () => send('lifecycle.ready', null),"
        let sdk = """
        (() => {
          let context = \(json), settings = \(settingsJSON), lastOpen = null, counter = 0, pending = new Map(), listeners = new Set(), actions = new Map(), lifecycle = new Map();
          const send = (method, value) => new Promise((resolve, reject) => {
            if (pending.size >= 32) { reject(new Error('busy')); return; }
            const id = String(++counter), timeout = ['archive.choose', 'archive.save', 'archive.saveReusing', 'archive.remove', 'archive.restore', 'archive.rename', 'archive.checkpoint', 'file.choose', 'file.save'].includes(method) ? 0 : method === 'network.request' && value?.revision !== undefined ? 185000 : 25000;
            const timer = timeout ? setTimeout(() => { pending.delete(id); reject(new Error('timeout')); }, timeout) : null;
            pending.set(id, {resolve,reject,timer});
            window.webkit.messageHandlers.toolbox.postMessage({id, method, value});
          });
          window.__toolboxReply = (id, ok) => { const p = pending.get(id); if(p) { clearTimeout(p.timer); (ok ? p.resolve : p.reject)(ok); pending.delete(id); } };
          window.__toolboxDataReply = (id, result) => { const p = pending.get(id); if(p) { clearTimeout(p.timer); pending.delete(id); result.ok ? p.resolve(result.value) : p.reject(Object.assign(new Error(result.code), {code:result.code})); } };
          window.__toolboxLifecycle = (event, value) => { if(event === 'open') lastOpen = value; (lifecycle.get(event) || []).forEach(f => f(value)); };
          window.__toolboxSettings = value => { settings = value; window.__toolboxLifecycle('settings', {...value}); };
          const subscribe = (event, f) => { if(typeof f !== 'function') throw new Error('invalid_listener'); if(!lifecycle.has(event)) lifecycle.set(event, new Set()); lifecycle.get(event).add(f); return () => lifecycle.get(event).delete(f); };
          window.__toolboxClose = () => { pending.forEach(p => { clearTimeout(p.timer); p.reject(new Error('cancelled')); }); pending.clear(); lifecycle.clear(); listeners.clear(); };
          window.__toolboxContext = value => { context = value; listeners.forEach(f => f({...context})); };
          window.__toolboxInvoke = request => {
            Promise.resolve().then(() => {
              const handler = actions.get(request.action);
              if (!handler) throw new Error('action_not_implemented');
              return handler(Object.freeze({...request.arguments}));
            }).then(values => {
              window.webkit.messageHandlers.toolbox.postMessage({id: request.requestID, method: 'action.result', ok: true, values});
            }).catch(() => {
              window.webkit.messageHandlers.toolbox.postMessage({id: request.requestID, method: 'action.result', ok: false});
            });
          };
          window.toolbox = Object.freeze({
            \(extraAPI)
            getContext: () => Promise.resolve({...context}),
            onContextChanged: f => { listeners.add(f); return () => listeners.delete(f); },
            actions: Object.freeze({register: (id, handler) => {
              if (typeof id !== 'string' || typeof handler !== 'function' || actions.has(id)) throw new Error('invalid_action');
              actions.set(id, handler); return () => actions.delete(id);
            }}),
            clipboard: Object.freeze({writeText: text => send('clipboard.writeText', text), readText: openID => send('clipboard.readText', openID), writeRichText: value => send('clipboard.writeRichText', value)}),
            archive: Object.freeze({location: () => send('archive.location', null), choose: migrate => send('archive.choose', {migrate: !!migrate}), list: () => send('archive.list', null), versions: id => send('archive.versions', {id}), rename: (id, title) => send('archive.rename', {id,title}), restore: (id, revision) => send('archive.restore', {id,revision}), checkpoint: id => send('archive.checkpoint', {id}), remove: id => send('archive.remove', {id}), save: value => send('archive.save', value), saveReusing: value => send('archive.saveReusing', value), read: value => send('archive.read', value), reveal: () => send('archive.reveal', null)}),
            files: Object.freeze({saveExport: (name, transfer) => send('file.save', {name, transfer}), chooseExportDirectory: () => send('file.choose', null), writeExport: (name, transfer) => send('file.write', {name, transfer}), finishExport: () => send('file.finish', null)}),
            transfer: Object.freeze({begin: size => send('transfer.begin', {size}), append: value => send('transfer.append', value), chunk: value => send('transfer.chunk', value), discard: id => send('transfer.discard', {id})}),
            network: Object.freeze({fetch: url => send('network.fetch', url), request: value => send('network.request', value), cancel: requestID => send('network.cancel', requestID), image: url => send('network.image', {url})}),
            settings: Object.freeze({get: () => send('settings.read', null), onChanged: f => subscribe('settings', f), open: () => send('settings.open', null)}),
            storage: Object.freeze({readText: key => send('storage.readText', key), writeText: (key, text) => send('storage.writeText', {key,text})}),
            lifecycle: Object.freeze({\(readyAPI)setDirty: value => send('lifecycle.setDirty', !!value), onOpen: f => { const off = subscribe('open', f); if(lastOpen) queueMicrotask(() => f(lastOpen)); return off; }, onResume: f => subscribe('resume', f), onClockChanged: f => subscribe('clockChanged', f)})
          });
        })();
        """
        config.userContentController.addUserScript(WKUserScript(source: sdk, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let web = ContextWebView(frame: .zero, configuration: config)
        self.web = web
        web.navigationDelegate = self
        if let localResources { web.uiDelegate = localResources }
        else { web.uiDelegate = self }
        web.appearanceChanged = { [weak self] in
            guard let self, let data = try? JSONEncoder().encode(effectiveContext()), let json = String(data: data, encoding: .utf8) else { return }
            self.web?.evaluateJavaScript("window.__toolboxContext?.(\(json))", completionHandler: nil)
        }
        let options = manifest.web?.window
        let window = LightAppWindow(contentRect: CGRect(x: 0, y: 0, width: options?.width ?? 1080, height: options?.height ?? 760), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        if let options { window.contentMinSize = NSSize(width: options.minimumWidth, height: options.minimumHeight) }
        else { window.minSize = NSSize(width: 720, height: 540) }
        window.title = manifest.name; window.delegate = self; window.isReleasedWhenClosed = false
        self.window = window
        LightAppWindowChrome.install(in: window, content: web, english: context["language"] == "en", settings: { [weak self] in
            self?.connection.channel.send(Message("settings.open"))
        })
        updateWindowTitle()
        if let localResources {
            web.unregisterDraggedTypes()
            loadLocalPage(in: web, resources: localResources)
        } else {
            web.loadFileURL(entry, allowingReadAccessTo: root)
        }
        window.center()
        if let fraction = options?.initialHeightFraction, let screen = window.screen ?? NSScreen.main {
            let minimum = window.frameRect(forContentRect: CGRect(origin: .zero, size: window.contentMinSize)).height
            let frame = WebWindowSizing.initialFrame(window.frame, screen: screen.frame, visible: screen.visibleFrame, minimumHeight: minimum, fraction: fraction)
            window.setFrame(frame, display: false)
        }
        WindowPlacement.remember(window)
        window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if let local { handleLocalMessage(message, session: local); return }
        guard message.frameInfo.isMainFrame, let root, let url = message.frameInfo.request.url,
              url.isFileURL, url.resolvingSymlinksInPath().path.hasPrefix(root.path + "/"),
              let body = message.body as? [String: Any], let id = body["id"] as? String, id.utf8.count <= 128,
              let method = body["method"] as? String else { return }
        if method == "action.result" { finishAction(id: id, body: body); return }
        if method.hasPrefix("archive.") || method.hasPrefix("file.") || method.hasPrefix("transfer.") || method == "clipboard.writeRichText" || method == "network.image" {
            handleArchiveService(id: id, method: method, body: body); return
        }
        if ["network.fetch", "storage.readText", "storage.writeText"].contains(method) {
            handleService(id: id, method: method, body: body); return
        }
        if ["network.request", "network.cancel", "settings.read", "settings.open", "clipboard.readText"].contains(method) {
            handleExtendedService(id: id, method: method, body: body); return
        }
        var success = false
        if method == "lifecycle.setDirty", let value = body["value"] as? Bool { dirty = manifest?.web?.window?.readOnly == true ? false : value; success = true }
        if method == "clipboard.writeText", manifest?.capabilities.contains(method) == true,
           let text = body["value"] as? String, text.utf8.count <= 16_000_000 {
            NSPasteboard.general.clearContents(); success = NSPasteboard.general.setString(text, forType: .string)
        }
        if let data = try? JSONEncoder().encode(id), let safeID = String(data: data, encoding: .utf8) {
            web?.evaluateJavaScript("window.__toolboxReply(\(safeID),\(success))", completionHandler: nil)
        }
    }
    func finishAction(id: String, body: [String: Any]) {
        guard let request = actionRequests.removeValue(forKey: id) else { return }
        guard body["ok"] as? Bool == true, let values = body["values"] as? [String: String],
              let encoded = try? JSONEncoder().encode(values), encoded.count < 48_000 else {
            connection.reply(request, "error", ["code": "invalid_action_result"]); return
        }
        if let local, local.manifest.schemaVersion == 3 {
            guard let action = local.manifest.declaredActions.first(where: { $0.id == request.values["action"] }),
                  Set(values.keys).isSubset(of: action.output.keys) else {
                connection.reply(request, "error", ["code": "invalid_action_result"]); return
            }
        }
        connection.reply(request, "action.completed", values)
    }
    func updateWindowTitle() {
        guard let manifest else { return }
        let name = manifest.schemaVersion == 3 ? manifest.localizedName(context["language"] ?? "zh-CN") : manifest.name
        window?.title = context["language"] == "en" ? manifest.web?.window?.englishTitle ?? name : name
        (window?.contentView as? LightAppWindowChrome)?.update(english: context["language"] == "en")
        if manifest.web?.window?.readOnly == true, let menu = NSApp.mainMenu?.items.first?.submenu {
            let item = menu.items.first(where: { $0.keyEquivalent == "q" })
                ?? menu.addItem(withTitle: "", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")
            item.title = context["language"] == "en" ? "Quit \(window?.title ?? manifest.name)" : "退出\(manifest.name)"
        }
    }
    func emitLifecycle(_ event: String) {
        web?.evaluateJavaScript("window.__toolboxLifecycle?.('\(event)')", completionHandler: nil)
    }
    func notifyOpen(_ request: Message) {
        let canRead = local == nil && request.values["userInitiated"] == "true" && settings["readClipboardOnOpen"] == "true" && manifest?.capabilities.contains("clipboard.readText") == true
        clipboardGrant = canRead ? request.id : nil
        let event: [String: Any] = ["id": request.id, "readClipboard": canRead]
        if let data = try? JSONSerialization.data(withJSONObject: event), let json = String(data: data, encoding: .utf8) {
            web?.evaluateJavaScript("window.__toolboxLifecycle?.('open', \(json))", completionHandler: nil)
        }
    }
    func handleExtendedService(id: String, method: String, body: [String: Any]) {
        do {
            let capability = method == "network.cancel" ? "network.request" : method
            guard let manifest, manifest.capabilities.contains(capability) else { throw WebServiceError(code: "permission_denied") }
            switch method {
            case "settings.read": serviceReply(id, .success(settings))
            case "settings.open": connection.channel.send(Message("settings.open")); serviceReply(id, .success(true))
            case "clipboard.readText":
                guard let token = body["value"] as? String, token == clipboardGrant, settings["readClipboardOnOpen"] == "true" else { throw WebServiceError(code: "permission_denied") }
                clipboardGrant = nil
                let text = try Self.readPlainText(NSPasteboard.general)
                serviceReply(id, .success(text))
            case "network.cancel":
                guard let token = body["value"] as? String else { throw WebServiceError(code: "invalid_arguments") }
                networkRequests["request:" + token]?.cancel(); modelRequests["request:" + token]?.task.cancel(); serviceReply(id, .success(true))
            default:
                guard let value = body["value"] as? [String: Any], Set(value.keys).isSubset(of: ["endpoint", "query", "body", "requestID", "revision"]),
                      let token = value["requestID"] as? String, WebRequestEndpoint.validName(token), let endpointID = value["endpoint"] as? String,
                      let configuration = manifest.web, value["query"] == nil || value["query"] is [String: String], value["body"] == nil || value["body"] is String else { throw WebServiceError(code: "invalid_arguments") }
                let key = "request:" + token
                guard networkRequests[key] == nil, modelRequests[key] == nil, networkRequests.count + modelRequests.count < 8 else { throw WebServiceError(code: "busy") }
                if configuration.userConfiguredModels == true, endpointID.hasPrefix("custom-") {
                    guard let revision = value["revision"] as? Int, let text = value["body"] as? String, value["query"] == nil else { throw WebServiceError(code: "invalid_arguments") }
                    let model = try selectedModel(endpointID, revision: revision)
                    let secret = try modelStore?.secret(for: model)
                    let task = UserModelRequest(); modelRequests[key] = (task, model)
                    task.start(model: model, body: text, secret: secret) { [weak self] result in
                        guard let self else { return }; self.modelRequests.removeValue(forKey: key)
                        guard (try? self.selectedModel(endpointID, revision: revision)) != nil else {
                            self.serviceReply(id, .failure(UserModelError("configuration_changed"))); return
                        }
                        self.serviceReply(id, result.map { $0.value as Any })
                    }
                } else {
                    guard value["revision"] == nil, let endpoint = configuration.requestEndpoints?.first(where: { $0.id == endpointID }) else { throw WebServiceError(code: "invalid_arguments") }
                    let task = WebNetworkRequest(configuration: configuration, cookieStore: anonymousCookies); networkRequests[key] = task
                    task.start(endpoint: endpoint, plugin: manifest.id, query: value["query"] as? [String: String] ?? [:], body: value["body"] as? String) { [weak self] result in
                        self?.networkRequests.removeValue(forKey: key); self?.serviceReply(id, result.map { $0 as Any })
                    }
                }
            }
        } catch { serviceReply(id, .failure(error)) }
    }
    func selectedModel(_ id: String, revision: Int) throws -> UserModelEndpoint {
        guard let store = modelStore, let channels = try store.settings()["channels"], channels.split(separator: ",").contains(Substring(id)) else { throw UserModelError("configuration_changed") }
        return try store.resolve(id, revision: revision)
    }
    static func readPlainText(_ pasteboard: NSPasteboard) throws -> String {
        guard !(pasteboard.types ?? []).contains(where: { $0 == .fileURL || UTType($0.rawValue)?.conforms(to: .image) == true }),
              let text = pasteboard.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw WebServiceError(code: "clipboard_empty") }
        guard text.utf8.count <= 12_288, text.count <= 3000 else { throw WebServiceError(code: "too_large") }
        return text
    }
    func serviceReply(_ id: String, _ result: Result<Any, Error>) {
        let body: [String: Any]
        switch result {
        case .success(let value): body = ["ok": true, "value": value]
        case .failure(let error): body = ["ok": false, "code": (error as? WebServiceError)?.code ?? (error as? UserModelError)?.code ?? "io_error"]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: [id, body]),
              let json = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.__toolboxDataReply(...\(json))", completionHandler: nil)
    }
    func handleService(id: String, method: String, body: [String: Any]) {
        do {
            guard manifest?.capabilities.contains(method) == true, let configuration = manifest?.web,
                  let encoded = try? JSONSerialization.data(withJSONObject: body), encoded.count <= 1024 * 1024 else { throw WebServiceError(code: "permission_denied") }
            if method == "network.fetch" {
                guard networkRequests[id] == nil, networkRequests.count + modelRequests.count < 8 else { throw WebServiceError(code: "busy") }
                guard let text = body["value"] as? String, text.utf8.count <= 2048, let url = URL(string: text) else { throw WebServiceError(code: "invalid_arguments") }
                let task = WebNetworkRequest(configuration: configuration); networkRequests[id] = task
                task.start(url) { [weak self] result in
                    self?.networkRequests.removeValue(forKey: id)
                    self?.serviceReply(id, result.map { $0 as Any })
                }
            } else {
                guard let storage else { throw WebServiceError(code: "storage_unavailable") }
                if method == "storage.readText" {
                    guard let key = body["value"] as? String else { throw WebServiceError(code: "invalid_arguments") }
                    let value: Any = try storage.read(key).map { $0 as Any } ?? NSNull()
                    guard local?.grants.contains(method) != false else { throw WebServiceError(code: "permission_revoked") }
                    serviceReply(id, .success(value))
                } else {
                    guard let value = body["value"] as? [String: String], Set(value.keys) == ["key", "text"], let key = value["key"], let text = value["text"] else { throw WebServiceError(code: "invalid_arguments") }
                    try storage.write(key, text: text) { local?.grants.contains(method) != false }
                    serviceReply(id, .success(true))
                }
            }
        } catch { serviceReply(id, .failure(error)) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let localResources {
            guard local?.active == true, let url = navigationAction.request.url, localResources.isEntry(url),
                  navigationAction.targetFrame?.isMainFrame == true,
                  !navigationAction.shouldPerformDownload, navigationAction.request.httpMethod == "GET",
                  !pageReady || url.fragment != nil else { decisionHandler(.cancel); return }
            decisionHandler(.allow)
            return
        }
        guard let url = navigationAction.request.url, url.isFileURL, let root,
              url.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else { decisionHandler(.cancel); return }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard local == nil, frame.isMainFrame, let window else { completionHandler(nil); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = !parameters.allowsDirectories
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        if manifest?.id == "official.sql", let sqlType = UTType(filenameExtension: "sql") {
            panel.allowedContentTypes = [sqlType]
        } else if manifest?.id == "official.json" {
            panel.allowedContentTypes = [.json]
        }
        panel.beginSheetModal(for: window) { response in completionHandler(response == .OK ? panel.urls : nil) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard local != nil else { finishOpen(); return }
        let check = "window.__zboxOffline === true && window.__zboxStartupFailed === false && window.toolbox?.bridgeVersion === 1 && typeof window.toolbox?.getContext === 'function'"
        webView.evaluateJavaScript(check) { [weak self, weak webView] result, error in
            guard let self, let webView, self.web === webView else { return }
            guard error == nil, result as? Bool == true, self.local?.active == true else {
                self.failLoad(code: "bridge_unavailable")
                return
            }
            self.publishSettings()
            self.finishOpen()
        }
    }
    private func finishOpen() {
        pageReady = true
        if let latest = pendingOpens.last { notifyOpen(latest) }
        pendingOpens.forEach { connection.reply($0, "opened", ["state": "opened"]) }; pendingOpens.removeAll()
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        failLoad()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failLoad() }
    func failLoad(code: String = "load_failed") {
        pendingOpens.forEach { connection.reply($0, "error", ["code": code]) }; pendingOpens.removeAll()
        destroy(); NSApp.terminate(nil)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        connection.channel.send(Message("error", ["code": "web_content_terminated", "unsaved": "unknown"]))
        if local != nil { failLoad(code: "web_content_terminated"); return }
        // Unknown unsaved state must not silently become a clean session.
        dirty = true
    }
    func confirmClose(testDecision: String? = nil) -> Bool {
        guard manifest?.preparesClose != false, manifest?.web?.window?.readOnly != true, manifest?.id != "official.json", dirty && confirmBeforeClosing else { return true }
        if ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let testDecision { return testDecision == "discard" }
        let english = context["language"] == "en"
        let panel = CloseReminderPanel(contentRect: CGRect(x: 0, y: 0, width: 400, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = english ? "Close confirmation" : "关闭提醒"; panel.isReleasedWhenClosed = false
        panel.backgroundColor = Style.surface
        let title = label(english ? "Close this window?" : "关闭当前窗口？", size: 17, weight: .semibold)
        let message = label(english ? "Closing clears your current input. It cannot be restored." : "关闭后，当前输入将被清空且无法恢复。", secondary: true)
        let hint = label(english ? "You can turn off this reminder in the light app’s settings." : "可在轻应用设置中关闭此提醒。", size: 11, secondary: true)
        let cancel = ActionButton(english ? "Keep editing" : "继续编辑", primary: true) { NSApp.stopModal(withCode: .cancel) }
        let discard = ActionButton(english ? "Discard and close" : "放弃并关闭") { NSApp.stopModal(withCode: .OK) }
        panel.defaultButtonCell = cancel.cell as? NSButtonCell
        let buttonWidth = ceil(max(112, cancel.intrinsicContentSize.width, discard.intrinsicContentSize.width))
        for button in [cancel, discard] {
            button.widthAnchor.constraint(equalToConstant: buttonWidth).isActive = true
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        }
        let actions = stack([NSView(), discard, cancel], vertical: false, spacing: 10)
        let content = stack([title, message, hint, actions], spacing: 8)
        content.setCustomSpacing(20, after: hint)
        fill(content, in: panel.contentView!, inset: 24)
        actions.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        for text in [title, message, hint] {
            text.preferredMaxLayoutWidth = 352
            text.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
            text.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        panel.setContentSize(CGSize(width: 400, height: content.fittingSize.height + 48))
        centerDialog(panel, relativeTo: window); NSApp.activate(ignoringOtherApps: true)
        if local != nil { connection.channel.send(Message("web.closePrompt", ["visible": "true"])) }
        panel.makeKeyAndOrderFront(nil)
        defer {
            panel.orderOut(nil)
            if local != nil { connection.channel.send(Message("web.closePrompt", ["visible": "false"])) }
        }
        return NSApp.runModal(for: panel) == .OK
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard confirmClose() else { return false }
        destroy(); NSApp.terminate(nil); return false
    }
    func applicationWillTerminate(_ notification: Notification) { destroy() }
    func destroy() {
        expiration?.invalidate(); expiration = nil
        local?.revoke()
        resetLocalOperations()
        if local != nil {
            web?.configuration.userContentController.removeScriptMessageHandler(forName: "activation", contentWorld: LocalWebResources.gestures)
        }
        imageRequests.values.forEach { $0.cancel() }; imageRequests.removeAll()
        transfers.clear()
        if let exportDirectory { exportDirectory.stopAccessingSecurityScopedResource() }; exportDirectory = nil; exportJournal = nil
        clipboardGrant = nil
        anonymousCookies?.removeCookies(since: .distantPast)
        web?.evaluateJavaScript("window.__toolboxClose?.()", completionHandler: nil)
        Array(modelRequests.values).forEach { $0.task.cancel() }; modelRequests.removeAll()
        Array(networkRequests.values).forEach { $0.cancel() }; networkRequests.removeAll(); storage = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }; wakeObserver = nil
        if let clockObserver { NotificationCenter.default.removeObserver(clockObserver) }; clockObserver = nil
        web?.stopLoading(); web?.configuration.userContentController.removeScriptMessageHandler(forName: "toolbox")
        web?.navigationDelegate = nil; window?.contentView = nil; web = nil
        window?.delegate = nil; window?.close(); window = nil
    }
}
