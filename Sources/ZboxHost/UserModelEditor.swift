import AppKit
import ToolboxCore
import ToolboxUI

final class UserModelEditor {
    let plugin: String
    let original: UserModelEndpoint?
    var model: UserModelEndpoint
    var key = "", removeKey = false, advanced = false
    var preset: String
    var error = "", feedback = ""
    var testFailed = false
    var testStatus: Int?
    var testServiceCode = ""
    private var feedbackReset: DispatchWorkItem?
    var task: UserModelRequest?
    var generation = 0
    var updated: (() -> Void)?
    init(plugin: String, model: UserModelEndpoint?) {
        self.plugin = plugin; original = model; self.model = model ?? UserModelEndpoint()
        preset = UserModelPreset.all.first { !$0.url.isEmpty && $0.url == model?.url }?.id ?? "custom"
    }
    var dirty: Bool { model != (original ?? baseline(model.id)) || !key.isEmpty || removeKey }
    private func baseline(_ id: String) -> UserModelEndpoint { var value = UserModelEndpoint(); value.id = id; return value }
    func resetTest() {
        generation += 1; task?.cancel(); task = nil; error = ""; feedback = ""
        feedbackReset?.cancel(); feedbackReset = nil
        testFailed = false; testStatus = nil; testServiceCode = ""
    }
    func changed() {
        resetTest()
        model.lastTest = nil; model.testedAt = nil; updated?()
    }
    func cancel() { resetTest(); key = ""; updated = nil }
    func finishTest(_ result: Result<UserModelReply, Error>) {
        let requested = task != nil; task = nil
        do {
            let reply = try result.get()
            testStatus = reply.status
            let json = (try? JSONSerialization.jsonObject(with: Data(reply.text.utf8))) as? [String: Any]
            let code = (json?["error"] as? [String: Any])?["code"] as? String ?? ""
            testServiceCode = code.range(of: "^[a-zA-Z0-9_.-]{1,64}$", options: .regularExpression) == nil ? "" : code
            _ = try reply.translation(); feedback = "success"; error = ""; testFailed = false
        } catch {
            feedback = "failure"; testFailed = true
            self.error = (error as? UserModelError)?.code ?? "network_error"
        }
        if requested { model.lastTest = testFailed ? "error" : "success"; model.testedAt = Date() }
        let generation = self.generation
        feedbackReset?.cancel()
        let reset = DispatchWorkItem { [weak self] in
            guard let self, self.generation == generation else { return }
            self.feedback = ""; self.feedbackReset = nil; self.updated?()
        }
        feedbackReset = reset; DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: reset)
        updated?()
    }
}

func modelErrorText(_ code: String, english: Bool) -> String {
    let messages: [String: (String, String)] = [
        "invalid_name": ("请输入显示名称，最多 40 个字符。", "Enter a display name of up to 40 characters."),
        "invalid_url": ("请输入完整 HTTPS 接口地址；HTTP 仅支持本机服务。", "Use a full HTTPS endpoint URL. HTTP is limited to local services."),
        "invalid_model": ("请输入准确的模型 ID，最多 128 字节。", "Enter the exact model ID, up to 128 bytes."),
        "invalid_parameters": ("请检查超时（15–180 秒）与输出上限（1–16,384）。", "Check the timeout (15–180 s) and output limit (1–16,384)."),
        "credential_missing": ("请填写该接口的 API Key，或选择无需密钥。", "Enter this endpoint’s API key, or select No API key."),
        "credential_cleanup_failed": ("配置已保存，但旧密钥未能移除。请允许钥匙串访问后重试清理。", "Configuration saved, but an old key could not be removed. Allow Keychain access and retry cleanup."),
        "configuration_changed": ("配置已更改，请返回列表后重新编辑。", "Configuration changed. Return to the list and edit again."),
        "invalid_configuration": ("模型配置无法读取。原数据已保留，请检查设置文件。", "Model configuration could not be read. Original data was preserved."),
        "model_limit": ("最多可保存 8 个自定义模型。", "You can save up to 8 custom models."),
        "unauthorized": ("密钥无效或已失效，请检查后重试。", "The key is invalid or expired. Check it and retry."),
        "request_forbidden": ("服务拒绝访问，请检查账户权限和网络限制。", "Access denied. Check account permissions and network restrictions."),
        "model_unavailable": ("接口路径或模型不存在，请检查地址和模型 ID。", "Endpoint or model not found. Check the URL and model ID."),
        "request_invalid": ("接口不接受当前参数，请检查模型兼容性与高级选项。", "The service rejected these parameters. Check model compatibility and advanced options."),
        "rate_limited": ("请求受限，请检查服务商限额后重试。", "Request limited. Check provider limits and retry."),
        "local_unavailable": ("本机模型服务未启动，或端口不正确。", "The local model server is offline or the port is incorrect."),
        "timeout": ("请求超时，请检查服务状态后手动重试。", "Request timed out. Check the service and retry manually."),
        "address_denied": ("该地址不在支持范围内。远程接口需使用公网 HTTPS，本机服务需使用回环地址。", "Use public HTTPS for remote services, or a loopback address for local services."),
        "tls_error": ("服务证书验证失败，请检查接口地址。", "Server certificate validation failed. Check the endpoint URL."),
        "redirect_denied": ("接口返回了重定向，请填写最终的模型接口地址。", "The service redirected the request. Enter its final model endpoint URL."),
        "invalid_response": ("未返回兼容的译文，请检查接口和模型。", "No compatible translation was returned. Check the endpoint and model."),
        "empty_response": ("模型未返回可用文本，请检查模型兼容性。", "The model returned no usable text. Check model compatibility."),
        "output_too_large": ("输出被截断或超过长度限制，请调整输出上限。", "Output was truncated or exceeded the limit. Adjust the output limit."),
        "cancelled": ("测试已取消。", "Test cancelled."),
        "network_error": ("无法连接服务，请检查地址与网络。", "Cannot connect. Check the endpoint and your network."),
        "service_unavailable": ("服务暂时不可用，请稍后重试。", "The service is temporarily unavailable. Retry later."),
        "unavailable": ("轻应用已停用，可以保存配置，启用后再测试。", "This light app is disabled. Save now; enable it before testing.")
    ]
    let value = messages[code] ?? ("操作未完成，请检查磁盘空间或钥匙串访问权限后重试。", "Could not complete the operation. Check disk space or Keychain access and retry.")
    return english ? value.1 : value.0
}

private final class ModelTextField: NSTextField, NSTextFieldDelegate {
    var edited: ((String) -> Void)?
    init(_ value: String) { super.init(frame: .zero); stringValue = value; delegate = self }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func controlTextDidChange(_ obj: Notification) { edited?(stringValue) }
}
private final class ModelKeyField: NSSecureTextField, NSTextFieldDelegate {
    var edited: ((String) -> Void)?
    init(_ value: String) { super.init(frame: .zero); stringValue = value; delegate = self }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func controlTextDidChange(_ obj: Notification) { edited?(stringValue) }
}

final class UserModelEditorView: NSView {
    let editor: UserModelEditor
    private let english: Bool
    private let store: UserModelStore
    private let allowed: () -> Bool
    private let rerender: () -> Void
    private let errorLabel = label("", size: 12)
    private var testButton: ActionButton!
    private var fields: [String: NSControl] = [:]
    private var fieldErrors: [String: NSTextField] = [:]
    private func t(_ zh: String, _ en: String) -> String { english ? en : zh }
    init(editor: UserModelEditor, english: Bool, store: UserModelStore, allowed: @escaping () -> Bool,
         rerender: @escaping () -> Void, save: @escaping () -> Void, cancel: @escaping () -> Void) {
        self.editor = editor; self.english = english; self.store = store; self.allowed = allowed; self.rerender = rerender
        super.init(frame: .zero); translatesAutoresizingMaskIntoConstraints = false
        let content = stack([], spacing: 14); content.translatesAutoresizingMaskIntoConstraints = false; addSubview(content)
        NSLayoutConstraint.activate([content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor), content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor)])
        func add(_ view: NSView, to stack: NSStackView = content) { stack.addArrangedSubview(view); view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        add(stack([ActionButton(t("返回翻译渠道", "Back to services")) { cancel() }, NSView()], vertical: false, spacing: 10))
        add(label(editor.original == nil ? t("添加自定义模型", "Add custom model") : t("编辑模型", "Edit model"), size: 19, weight: .semibold))
        add(label(t("填入连接信息，保存后再选择是否参与翻译。", "Add connection details, then choose whether to use this model."), size: 12, secondary: true))
        if !allowed() { add(label(modelErrorText("unavailable", english: english), size: 12, secondary: true)) }
        let surface = Surface(Style.surface, border: Style.line, radius: 9), form = stack([], spacing: 17)
        fill(form, in: surface, inset: 20); add(surface)
        func field(_ key: String, _ title: String, _ control: NSView, hint: String = "", to group: NSStackView = form) {
            let error = label("", size: 11); error.textColor = .systemRed; error.isHidden = true; fieldErrors[key] = error
            let parts = stack([label(title, size: 12, weight: .medium), control] + (hint.isEmpty ? [] : [label(hint, size: 11, secondary: true)]) + [error], spacing: 7)
            for item in parts.arrangedSubviews { item.widthAnchor.constraint(equalTo: parts.widthAnchor).isActive = true }
            add(parts, to: group)
            if let control = control as? NSControl { control.setAccessibilityLabel(title); control.identifier = NSUserInterfaceItemIdentifier("model." + key); fields[key] = control }
        }
        func inputBox(_ input: NSTextField, key: String, title: String) -> NSView {
            input.isBezeled = false; input.isBordered = false; input.drawsBackground = false; input.focusRingType = .none
            input.textColor = Style.ink; input.font = .systemFont(ofSize: 13)
            input.identifier = NSUserInterfaceItemIdentifier("model." + key); input.setAccessibilityLabel(title); fields[key] = input
            let box = Surface(Style.canvas, border: Style.line, radius: 7)
            input.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(input)
            NSLayoutConstraint.activate([box.heightAnchor.constraint(equalToConstant: 36), input.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 10), input.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -10), input.centerYAnchor.constraint(equalTo: box.centerYAnchor), input.heightAnchor.constraint(equalToConstant: 20)])
            return box
        }
        func text(_ key: String, _ title: String, _ value: String, hint: String = "", to group: NSStackView = form, changed: @escaping (String) -> Void) {
            let input = ModelTextField(value)
            input.edited = { [weak editor] value in changed(value); editor?.changed() }
            field(key, title, inputBox(input, key: key, title: title), hint: hint, to: group)
        }
        func popup(_ key: String, _ title: String, _ options: [(String, String)], _ value: String, hint: String = "", to group: NSStackView = form, changed: @escaping (String) -> Void) {
            let control = Popup(options, selected: value, action: changed)
            control.constraints.filter { $0.firstAttribute == .width }.forEach { $0.isActive = false }
            field(key, title, control, hint: hint, to: group)
        }
        popup("preset", t("快速填写", "Quick setup"), UserModelPreset.all.map { (english ? $0.englishTitle : $0.title, $0.id) }, editor.preset,
              hint: t("仅填写连接参数；模型 ID 与密钥由你填写。", "Fills connection settings only. Enter your own model ID and key.")) { [weak self] id in
            guard let self, let preset = UserModelPreset.all.first(where: { $0.id == id }) else { return }
            editor.preset = id
            if !preset.url.isEmpty {
                if editor.model.url != preset.url { editor.model.credential = nil; editor.key = ""; editor.removeKey = false }
                editor.model.url = preset.url; editor.model.authentication = preset.authentication; editor.model.tokenParameter = preset.tokenParameter
            }
            editor.changed(); self.rerender()
        }
        text("name", t("显示名称", "Display name"), editor.model.name) { editor.model.name = $0 }
        field("format", t("接口格式", "API format"), label("OpenAI compatible · Chat Completions", size: 12, secondary: true))
        text("url", t("接口地址", "Endpoint URL"), editor.model.url,
             hint: editor.preset == "bailian" ? t("默认北京地址；其他地域或业务空间请使用控制台地址及对应地域密钥。", "Defaults to Beijing. For other regions or workspaces, use the console endpoint and a key from that region.") : t("完整请求地址，包括 /chat/completions 等路径。", "Use the full request URL, including the /chat/completions path.")) { [weak self] value in
            if editor.model.url != value {
                editor.model.credential = nil; editor.key = ""; editor.removeKey = false; editor.preset = "custom"
                (self?.fields["key"] as? NSTextField)?.stringValue = ""
                (self?.fields["key"] as? NSTextField)?.placeholderString = self?.t("接口已更改，请填写新密钥", "Endpoint changed; enter its key")
                (self?.fields["preset"] as? NSPopUpButton)?.selectItem(at: 0)
            }
            editor.model.url = value
        }
        text("model", t("模型 ID", "Model ID"), editor.model.model) { editor.model.model = $0 }
        popup("authentication", t("鉴权方式", "Authentication"), [("API Key", "apiKey"), (t("无需密钥", "No API key"), "none")], editor.model.authentication) { [weak self] value in
            editor.model.authentication = value; editor.changed(); self?.rerender()
        }
        let key = ModelKeyField(editor.key)
        key.isEnabled = editor.model.authentication == "apiKey"
        key.placeholderString = editor.model.credential == nil ? t("填写 API Key", "Enter API key") : t("已保存；留空保留，输入可替换", "Saved; leave blank to keep or enter a replacement")
        key.edited = { value in editor.key = value; editor.removeKey = false; editor.changed() }
        field("key", "API Key", inputBox(key, key: "key", title: "API Key"), hint: t("仅保存在系统钥匙串，直连所填服务。", "Stored only in Keychain; connects directly to this service."))
        if editor.model.credential != nil {
            add(ActionButton(t("移除已保存的密钥", "Remove saved key")) { [weak self] in
                editor.model.credential = nil; editor.key = ""; editor.removeKey = true; editor.changed(); self?.rerender()
            }, to: form)
        }
        add(ActionButton((editor.advanced ? "▾ " : "▸ ") + t("高级选项", "Advanced options")) { [weak self] in editor.advanced.toggle(); self?.rerender() })
        if editor.advanced {
            let options = stack([], spacing: 17), panel = Surface(Style.surface, border: Style.line, radius: 9); fill(options, in: panel, inset: 20); add(panel)
            text("timeout", t("请求超时（秒）", "Request timeout (seconds)"), String(editor.model.timeout), to: options) { editor.model.timeout = Int($0) ?? 0 }
            text("tokens", t("输出 token 上限", "Output token limit"), String(editor.model.maxTokens), to: options) { editor.model.maxTokens = Int($0) ?? 0 }
            popup("tokenParameter", t("输出上限参数", "Output limit parameter"), [("max_tokens", "max_tokens"), ("max_completion_tokens", "max_completion_tokens")], editor.model.tokenParameter, to: options) { editor.model.tokenParameter = $0; editor.changed() }
            popup("messageMode", t("指令消息格式", "Instruction format"), [(t("指令与原文分开（默认）", "Separate instructions and source"), "separate"), (t("单条用户消息（兼容）", "Single user message"), "single")], editor.model.messageMode, to: options) { editor.model.messageMode = $0; editor.changed() }
        }
        testButton = ActionButton(t("测试连接", "Test connection")) { [weak self] in self?.test() }
        testButton.identifier = NSUserInterfaceItemIdentifier("model.test")
        let buttonTitles = [t("测试连接", "Test connection"), t("取消测试", "Cancel test"), t("连接成功", "Connection successful"), t("连接失败", "Connection failed")]
        let buttonWidth = ceil(buttonTitles.map { ($0 as NSString).size(withAttributes: [.font: testButton.font!]).width + 28 }.max()!)
        testButton.widthAnchor.constraint(equalToConstant: buttonWidth).isActive = true
        errorLabel.identifier = NSUserInterfaceItemIdentifier("model.test.error")
        errorLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        let feedbackArea = stack([errorLabel]), testRow = stack([feedbackArea, testButton], vertical: false, spacing: 14)
        testRow.alignment = .top
        errorLabel.widthAnchor.constraint(equalTo: feedbackArea.widthAnchor).isActive = true
        feedbackArea.widthAnchor.constraint(equalTo: testRow.widthAnchor, constant: -buttonWidth - 14).isActive = true
        add(testRow)
        let saveButton = ActionButton(t("保存", "Save"), primary: true) { save() }; saveButton.identifier = NSUserInterfaceItemIdentifier("model.save")
        add(stack([NSView(), ActionButton(t("取消", "Cancel")) { cancel() }, saveButton], vertical: false, spacing: 10))
        editor.updated = { [weak self] in self?.refresh() }; refresh()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func refresh() {
        let field = editor.testFailed ? nil : ["invalid_name": "name", "invalid_url": "url", "invalid_model": "model", "credential_missing": "key"][editor.error]
        var message = editor.error.isEmpty ? "" : modelErrorText(editor.error, english: english)
        if editor.testFailed {
            let details = (editor.testStatus.map { ["HTTP \($0)"] } ?? []) + [editor.testServiceCode.isEmpty ? editor.error : t("服务错误码：", "Service code: ") + editor.testServiceCode]
            message += "\n" + details.joined(separator: " · ")
        }
        for (key, label) in fieldErrors { label.stringValue = key == field ? message : ""; label.isHidden = key != field }
        errorLabel.stringValue = message; errorLabel.textColor = .systemRed; errorLabel.isHidden = editor.error.isEmpty || field != nil
        testButton.title = editor.task != nil ? t("取消测试", "Cancel test") : editor.feedback == "success" ? t("连接成功", "Connection successful") : editor.feedback == "failure" ? t("连接失败", "Connection failed") : t("测试连接", "Test connection")
        testButton.setAccessibilityLabel(testButton.title)
        testButton.isEnabled = allowed() || editor.task != nil
    }
    func showError(_ error: Error) {
        editor.testFailed = false
        editor.error = (error as? UserModelError)?.code ?? "io_error"; refresh()
        let key = ["invalid_name": "name", "invalid_url": "url", "invalid_model": "model", "credential_missing": "key"][editor.error]
        if let key, let field = fields[key] { field.scrollToVisible(field.bounds); window?.makeFirstResponder(field) }
        else { errorLabel.scrollToVisible(errorLabel.bounds) }
    }
    private func test() {
        if editor.task != nil { editor.resetTest(); refresh(); return }
        editor.resetTest()
        guard allowed() else { editor.finishTest(.failure(UserModelError("unavailable"))); return }
        do {
            let body = try editor.model.sampleBody()
            let secret = editor.key.isEmpty ? try store.secret(for: editor.model) : editor.key
            if editor.model.authentication == "apiKey" && (secret?.isEmpty != false) { throw UserModelError("credential_missing") }
            let generation = editor.generation, task = UserModelRequest(); editor.task = task; editor.feedback = "loading"; editor.error = ""; refresh()
            task.start(model: editor.model, body: body, secret: secret) { [weak editor] result in
                guard let editor, editor.generation == generation else { return }
                editor.finishTest(result)
            }
        } catch { editor.finishTest(.failure(error)) }
    }
}
