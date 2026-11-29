import AppKit
import XCTest
@testable import ToolboxCore
import ToolboxUI
@testable import zBox

@MainActor final class UserModelSettingsTests: XCTestCase {
    func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    func control<T: NSView>(_ key: String, in window: NSWindow, as type: T.Type) throws -> T {
        try XCTUnwrap(descendants(try XCTUnwrap(window.contentView)).first { $0.identifier?.rawValue == key } as? T)
    }
    func snapshot(_ view: NSView, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["ZBOX_MODEL_REVIEW_DIR"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent(name + ".png"))
    }
    func testHostConfigurationDefaultsEditingPersistenceAndSkinChanges() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("{}".utf8).write(to: root.appendingPathComponent("registry.json"))
        let host = HostApp(); host.testing = Channel(input: .nullDevice, output: .nullDevice)
        host.runtime = try PluginRuntime(dataRootOverride: root, bundledRoot: root.appendingPathComponent("seeds"), hostVersionOverride: "0.9.0")
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("WebTools/translator/manifest.json")
        host.runtime.manifests["official.translator"] = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: source))
        host.runtime.states["official.translator"] = PluginState(installed: true, enabled: false)
        let window = HostWindow(host: host); host.window = window
        defer { window.modelEditor?.cancel(); window.modelEditor = nil; host.window = nil; window.close(); applyContext(["skin":"classic", "theme":"system"]) }
        window.navigate("official.translator"); window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(try control("translator.channel.youdao", in: window, as: Toggle.self).state, .on)
        XCTAssertEqual(try control("translator.channel.bing", in: window, as: Toggle.self).state, .off)
        XCTAssertEqual(window.readToolSettings("official.translator")["channels"], "youdao")
        XCTAssertFalse(descendants(window.contentView!).compactMap { $0 as? NSTextField }.contains { $0.stringValue.contains("GLM-4") })
        try control("model.add", in: window, as: ActionButton.self).performClick(nil)
        XCTAssertEqual(window.modelEditor?.model.authentication, "apiKey")
        let preset = try control("model.preset", in: window, as: Popup.self)
        XCTAssertEqual(preset.numberOfItems, 8); preset.selectItem(at: 7); preset.changed()
        XCTAssertEqual(window.modelEditor?.model.authentication, "none")
        XCTAssertEqual(window.modelEditor?.model.url, "http://127.0.0.1:11434/v1/chat/completions")
        for (key,value) in [("name","My local translator"), ("model","demo-local:latest")] {
            let field = try control("model." + key, in: window, as: NSTextField.self)
            field.stringValue = value; field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        }
        XCTAssertFalse(try control("model.test", in: window, as: ActionButton.self).isEnabled)
        let draftID = window.modelEditor?.model.id
        for skin in ["classic", "clear-sky"] { for theme in ["light", "dark"] {
            applyContext(["skin":skin,"theme":theme]); window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
            window.render(); window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(window.modelEditor?.model.id, draftID); XCTAssertEqual(window.modelEditor?.model.model, "demo-local:latest")
            XCTAssertEqual(try control("model.preset", in: window, as: Popup.self).indexOfSelectedItem, 7)
            try snapshot(window.contentView!, name: "host-editor-\(skin)-\(theme)")
        } }
        try control("model.save", in: window, as: ActionButton.self).performClick(nil)
        XCTAssertNil(window.modelEditor)
        let store = UserModelStore(plugin: "official.translator", root: host.runtime.businessRoot("official.translator"))
        let saved = try XCTUnwrap(store.models().first)
        XCTAssertEqual(saved.name, "My local translator"); XCTAssertEqual(saved.authentication, "none")
        XCTAssertEqual(try store.settings()["channels"], "youdao")
        XCTAssertFalse(try control("translator.channel." + saved.id, in: window, as: Toggle.self).state == .on)
        let row = try control("translator.channel." + saved.id, in: window, as: Toggle.self)
        row.scrollToVisible(row.bounds); window.contentView?.layoutSubtreeIfNeeded()
        try snapshot(window.contentView!, name: "host-model-list")
        window.editUserModel("official.translator", model: saved)
        XCTAssertEqual(try control("model.preset", in: window, as: Popup.self).numberOfItems, 8)
        XCTAssertTrue(window.leaveUserModelEditor()) // Opening an unchanged saved record is not dirty.
        window.selectModelChannel("official.translator", channel: "youdao", enabled: false)
        XCTAssertEqual(try store.settings()["channels"], "")
        let values = host.runtime.settingsValues("official.translator")
        XCTAssertEqual(values["channels"], ""); XCTAssertFalse((values["userModels"] ?? "").contains("credential"))
    }
    func testEditorEnglishLayoutAndDefaultAPIKey() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for (width,skin,theme) in [(500.0,"classic","dark"),(640.0,"clear-sky","light")] {
            applyContext(["skin":skin,"theme":theme])
            let editor = UserModelEditor(plugin: "test.models", model: nil); editor.advanced = true
            let view = UserModelEditorView(editor: editor, english: true, store: UserModelStore(plugin: "test.models", root: root), allowed: { true }, rerender: {}, save: {}, cancel: {})
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 1400), styleMask: [], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
            let canvas = Surface(Style.canvas); window.contentView = canvas
            view.translatesAutoresizingMaskIntoConstraints = false; canvas.addSubview(view)
            NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: canvas.leadingAnchor, constant: 20), view.trailingAnchor.constraint(equalTo: canvas.trailingAnchor, constant: -20), view.topAnchor.constraint(equalTo: canvas.topAnchor, constant: 20)])
            canvas.layoutSubtreeIfNeeded(); canvas.layoutSubtreeIfNeeded()
            window.setContentSize(CGSize(width: width, height: view.frame.height + 40)); canvas.layoutSubtreeIfNeeded()
            XCTAssertEqual(try control("model.authentication", in: window, as: Popup.self).titleOfSelectedItem, "API Key")
            for field in descendants(view).compactMap({ $0 as? NSControl }) where !field.isHidden && !field.bounds.isEmpty {
                let rect = field.superview!.convert(field.alignmentRect(forFrame: field.frame), to: view)
                XCTAssertTrue(view.bounds.insetBy(dx: -1, dy: -1).contains(rect), "\(field.identifier?.rawValue ?? "label") outside \(rect) / \(view.bounds)")
            }
            try snapshot(canvas, name: "editor-en-\(Int(width))-\(theme)")
            editor.finishTest(.success(UserModelReply(status: 429, text: #"{"error":{"code":"provider_rate_limit_exceeded_for_the_selected_model_and_account"}}"#)))
            canvas.layoutSubtreeIfNeeded()
            window.setContentSize(CGSize(width: width, height: view.frame.height + 40)); canvas.layoutSubtreeIfNeeded()
            let button = try control("model.test", in: window, as: ActionButton.self)
            let details = try control("model.test.error", in: window, as: NSTextField.self)
            XCTAssertEqual(button.title, "Connection failed"); XCTAssertTrue(details.stringValue.contains("HTTP 429"))
            XCTAssertLessThanOrEqual(details.superview!.convert(details.frame, to: view).maxX, button.superview!.convert(button.frame, to: view).minX)
            let requiredHeight = try XCTUnwrap(details.cell).cellSize(forBounds: CGRect(x: 0, y: 0, width: details.bounds.width, height: 1000)).height
            XCTAssertLessThanOrEqual(requiredHeight, details.bounds.height + 2)
            try snapshot(canvas, name: "connection-feedback-failure-en-\(Int(width))-\(theme)")
            editor.cancel(); window.close()
        }
        applyContext(["skin":"classic", "theme":"system"])
    }
    func testConnectionButtonFeedbackExpiresButFailureDetailsRemain() async throws {
        _ = NSApplication.shared
        applyContext(["skin":"clear-sky", "theme":"light"])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let editor = UserModelEditor(plugin: "test.models", model: nil)
        editor.model.name = "Test model"; editor.model.model = "example-model"; editor.model.url = "https://example.com/v1/chat/completions"
        let view = UserModelEditorView(editor: editor, english: false, store: UserModelStore(plugin: "test.models", root: root), allowed: { true }, rerender: {}, save: {}, cancel: {})
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 540, height: 1400), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.appearance = NSAppearance(named: .aqua)
        let canvas = Surface(Style.canvas); window.contentView = canvas; canvas.addSubview(view)
        NSLayoutConstraint.activate([view.leadingAnchor.constraint(equalTo: canvas.leadingAnchor, constant: 20), view.trailingAnchor.constraint(equalTo: canvas.trailingAnchor, constant: -20), view.topAnchor.constraint(equalTo: canvas.topAnchor, constant: 20)])
        defer { editor.cancel(); window.close(); applyContext(["skin":"classic", "theme":"system"]) }
        let button = try control("model.test", in: window, as: ActionButton.self)
        let details = try control("model.test.error", in: window, as: NSTextField.self)
        canvas.layoutSubtreeIfNeeded(); let buttonWidth = button.frame.width
        XCTAssertTrue(details.isHidden)
        XCTAssertFalse(descendants(view).compactMap { $0 as? NSTextField }.contains { $0.stringValue == UserModelEndpoint.sample })
        editor.finishTest(.success(UserModelReply(status: 200, text: #"{"choices":[{"message":{"content":"你好"}}]}"#)))
        XCTAssertEqual(button.title, "连接成功"); XCTAssertTrue(details.isHidden)
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertEqual(button.title, "连接成功")
        try await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertEqual(button.title, "测试连接")

        editor.resetTest()
        editor.finishTest(.success(UserModelReply(status: 401, text: #"{"error":{"code":"invalid_api_key","message":"must not be displayed"}}"#)))
        XCTAssertEqual(button.title, "连接失败"); XCTAssertFalse(details.isHidden)
        XCTAssertTrue(details.stringValue.contains("密钥无效")); XCTAssertTrue(details.stringValue.contains("HTTP 401")); XCTAssertTrue(details.stringValue.contains("invalid_api_key"))
        XCTAssertFalse(details.stringValue.contains("must not be displayed"))
        canvas.layoutSubtreeIfNeeded(); window.setContentSize(CGSize(width: 540, height: view.frame.height + 40)); canvas.layoutSubtreeIfNeeded()
        XCTAssertEqual(button.frame.width, buttonWidth, accuracy: 0.5)
        XCTAssertLessThanOrEqual(details.superview!.convert(details.frame, to: view).maxX, button.superview!.convert(button.frame, to: view).minX)
        try snapshot(canvas, name: "connection-feedback-failure-zh")
        let failure = details.stringValue
        try await Task.sleep(nanoseconds: 2_200_000_000)
        XCTAssertEqual(button.title, "测试连接"); XCTAssertEqual(details.stringValue, failure); XCTAssertFalse(details.isHidden)

        // Local validation failures use the same result button and visible explanation.
        editor.model.name = ""; button.performClick(nil)
        XCTAssertEqual(button.title, "连接失败"); XCTAssertTrue(details.stringValue.contains("显示名称"))
        // A retry/cancel must invalidate the previous two-second reset.
        editor.resetTest(); editor.task = UserModelRequest(); view.refresh()
        try await Task.sleep(nanoseconds: 2_200_000_000)
        XCTAssertEqual(button.title, "取消测试"); XCTAssertTrue(details.isHidden)
        button.performClick(nil); XCTAssertEqual(button.title, "测试连接"); XCTAssertTrue(details.isHidden)
        editor.changed(); XCTAssertTrue(details.isHidden)
    }
}
