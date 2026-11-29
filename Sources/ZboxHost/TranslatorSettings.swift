import AppKit
import ToolboxCore
import ToolboxUI

extension HostWindow {
    func translatorSettings(to base: NSStackView) {
        let id = "official.translator"
        if modelEditor?.plugin == id { userModelSettings(id, to: base); return }
        let store = UserModelStore(plugin: id, root: host.runtime.businessRoot(id))
        do { try store.migrateTranslator() }
        catch { add(notice(modelErrorText("invalid_configuration", english: host.context["language"] == "en")), to: base); return }
        let settings = readToolSettings(id), selected = Set((settings["channels"] ?? "youdao").split(separator: ",").map(String.init))
        pluginRows(t("使用方式", "Usage"), [(t("打开外语翻译", "Open Translator"), t("默认仅开启有道翻译。每次只发送给选中的渠道。", "Only Youdao is selected initially. Text is sent only to selected services."), ActionButton(t("打开", "Open"), primary: true) { [weak self] in self?.host.openTool(id) })], to: base)
        let clipboard = Toggle(settings["readClipboardOnOpen"] == "true") { [weak self] in self?.saveToolSetting(id, key: "readClipboardOnOpen", value: String($0)) }
        clipboard.identifier = NSUserInterfaceItemIdentifier("translator.clipboard")
        clipboard.setAccessibilityLabel(t("打开时读取剪贴板并自动翻译", "Translate clipboard on open"))
        pluginRows(t("剪贴板", "Clipboard"), [(t("打开时读取剪贴板并自动翻译", "Translate clipboard on open"), t("默认关闭。主动打开时读取一次，不持续监听。", "Off by default. Reads once on explicit open, without background monitoring."), clipboard)], to: base)
        let languages = [(t("智能互译", "Smart direction"), "smart"), (t("中文", "Chinese"), "zh"), (t("英语", "English"), "en"), (t("日语", "Japanese"), "ja"), (t("韩语", "Korean"), "ko"), (t("法语", "French"), "fr"), (t("德语", "German"), "de"), (t("西班牙语", "Spanish"), "es"), (t("俄语", "Russian"), "ru")]
        pluginRows(t("翻译语言", "Translation language"), [(t("默认目标语言", "Default target language"), t("智能互译：中文译为英语，其他语言译为中文。下次翻译生效。", "Smart direction: Chinese to English, other languages to Chinese. Applies to the next translation."), Popup(languages, selected: settings["defaultTarget"] ?? "smart") { [weak self] in self?.saveToolSetting(id, key: "defaultTarget", value: $0) })], to: base)
        let providers = [("youdao", t("有道翻译", "Youdao")), ("bing", t("Bing 翻译", "Bing Translator"))]
        pluginRows(t("翻译渠道", "Translation services"), providers.map { channel, title in
            let toggle = Toggle(selected.contains(channel)) { [weak self] enabled in self?.selectModelChannel(id, channel: channel, enabled: enabled) }
            toggle.identifier = NSUserInterfaceItemIdentifier("translator.channel." + channel); toggle.setAccessibilityLabel(title)
            return (title, t("网页服务 · 无需密钥", "Web service · No API key"), toggle)
        }, to: base)
        userModelSettings(id, to: base)
    }
    func selectModelChannel(_ id: String, channel: String, enabled: Bool) {
        var values = Set((readToolSettings(id)["channels"] ?? (id == "official.translator" ? "youdao" : "")).split(separator: ",").map(String.init))
        if enabled { values.insert(channel) } else { values.remove(channel) }
        saveToolSetting(id, key: "channels", value: values.sorted().joined(separator: ","))
    }
    func editUserModel(_ id: String, model: UserModelEndpoint? = nil) {
        modelEditor = UserModelEditor(plugin: id, model: model); render()
        settingsScroll?.contentView.scroll(to: .zero)
    }
    @discardableResult func leaveUserModelEditor() -> Bool {
        guard let editor = modelEditor else { return true }
        if editor.dirty && !presentReminder(title: t("放弃未保存的修改？", "Discard unsaved changes?"), message: t("这次编辑的模型配置还没有保存。", "Changes to this model have not been saved."), primary: t("继续编辑", "Keep editing"), secondary: t("放弃修改", "Discard changes")) { return false }
        editor.cancel(); modelEditor = nil; return true
    }
    func userModelSettings(_ id: String, to base: NSStackView) {
        guard host.runtime.manifests[id]?.web?.userConfiguredModels == true else { return }
        let store = UserModelStore(plugin: id, root: host.runtime.businessRoot(id)), english = host.context["language"] == "en"
        if let editor = modelEditor, editor.plugin == id {
            if host.runtime.states[id]?.enabled != true && editor.task != nil { editor.changed() }
            let view = UserModelEditorView(editor: editor, english: english, store: store, allowed: { [weak self] in
                self?.host.runtime.states[id]?.installed == true && self?.host.runtime.states[id]?.enabled == true
            }, rerender: { [weak self] in self?.render() }, save: { [weak self] in self?.saveUserModel(editor, store: store) }, cancel: { [weak self] in
                guard let self, self.leaveUserModelEditor() else { return }; self.render()
            })
            modelEditorView = view; add(view, to: base); return
        }
        do {
            let models = try store.models(), settings = try store.settings()
            let addButton = ActionButton(t("添加模型", "Add model"), symbol: "plus") { [weak self] in self?.editUserModel(id) }
            addButton.identifier = NSUserInterfaceItemIdentifier("model.add"); addButton.isEnabled = models.count < 8
            pluginRows(t("自定义模型", "Custom models"), [(t("大模型翻译", "Model translation"), t("添加自己的接口与模型。已保存 \(models.count) / 8 个。", "Add your own endpoint and model. \(models.count) / 8 saved."), addButton)], to: base)
            if models.isEmpty { add(label(t("还没有自定义模型。准备好接口地址、模型 ID 和 API Key 后添加。", "No custom models yet. Add an endpoint URL, model ID and API key to get started."), size: 12, secondary: true), to: base) }
            let selected = Set((settings["channels"] ?? "").split(separator: ",").map(String.init))
            for model in models {
                let ready = model.authentication == "none" || model.credential.map { PluginCredentials.contains(id, $0) } == true
                let toggle = Toggle(selected.contains(model.id)) { [weak self] enabled in self?.selectModelChannel(id, channel: model.id, enabled: enabled) }
                toggle.isEnabled = ready; toggle.setAccessibilityLabel(t("参与翻译：", "Use for translation: ") + model.name)
                toggle.identifier = NSUserInterfaceItemIdentifier("translator.channel." + model.id)
                let edit = ActionButton(t("编辑", "Edit")) { [weak self] in self?.editUserModel(id, model: model) }
                edit.identifier = NSUserInterfaceItemIdentifier("model.edit." + model.id)
                let remove = ActionButton(t("删除", "Delete")) { [weak self] in
                    guard let self, presentReminder(title: self.t("删除这个模型？", "Delete this model?"), message: self.t("“\(model.name)”的配置和对应密钥将移除，当前原文会保留。", "Remove the configuration and key for “\(model.name)”. Your source text will be kept."), primary: self.t("保留", "Keep"), secondary: self.t("删除模型", "Delete model")) else { return }
                    do { try store.delete(model.id); self.publishUserModels(id, store: store) }
                    catch { self.modelNotice(error) }
                }
                remove.identifier = NSUserInterfaceItemIdentifier("model.delete." + model.id)
                let status = !ready ? t("待补充密钥", "API key required") : model.lastTest == "success" ? t("上次测试成功", "Last test passed") : model.lastTest == "error" ? t("上次测试失败", "Last test failed") : t("未测试", "Not tested")
                let host = URL(string: model.url)?.host ?? "", destination = UserModelEndpoint.isLocalHost(host) ? t("本机服务 · ", "Local service · ") + host : host
                add(rowGroup([(model.name, model.model + "\n" + destination + " · " + status, stack([toggle, edit, remove], vertical: false, spacing: 8))]), to: base)
            }
            add(label(t("新增模型默认不参与翻译。测试和保存不会发送当前原文。", "New models are not selected automatically. Testing and saving do not send your current text."), size: 11, secondary: true), to: base)
            if !(settings["retiredModelCredentials"] ?? "").isEmpty {
                add(ActionButton(t("重试清理旧密钥", "Retry old key cleanup")) { [weak self] in
                    do { try store.cleanupCredentials(); self?.render() } catch { self?.modelNotice(error) }
                }, to: base)
            }
        } catch { add(notice(modelErrorText("invalid_configuration", english: english)), to: base) }
    }
    func saveUserModel(_ editor: UserModelEditor, store: UserModelStore) {
        do {
            guard host.runtime.states[editor.plugin]?.installed == true else { throw UserModelError("unavailable") }
            editor.model.name = editor.model.name.trimmingCharacters(in: .whitespacesAndNewlines)
            editor.model.url = editor.model.url.trimmingCharacters(in: .whitespacesAndNewlines)
            editor.model.model = editor.model.model.trimmingCharacters(in: .whitespacesAndNewlines)
            try store.save(editor.model, secret: editor.key, removeKey: editor.removeKey)
            editor.cancel(); modelEditor = nil; publishUserModels(editor.plugin, store: store)
        } catch { modelEditorView?.showError(error) }
    }
    private func publishUserModels(_ id: String, store: UserModelStore) {
        host.runtime.runs[id]?.send(Message("settings", host.runtime.settingsValues(id))); render()
        do { try store.cleanupCredentials() } catch { modelNotice(error) }
    }
    private func modelNotice(_ error: Error) {
        _ = presentReminder(title: t("模型设置", "Model settings"), message: modelErrorText((error as? UserModelError)?.code ?? "io_error", english: host.context["language"] == "en"), primary: t("返回", "Back"))
    }
}
