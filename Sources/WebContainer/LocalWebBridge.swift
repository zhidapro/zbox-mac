import AppKit
import ToolboxCore
import WebKit

extension WebApp {
    func receivePolicy(_ request: Message) {
        do {
            let policy = try LocalWebPolicy(values: request.values)
            if let local {
                if try local.update(policy) {
                    resetLocalOperations()
                    publishLocalPermissions()
                }
            } else {
                guard web == nil, manifest == nil else { throw WireError.invalid }
                local = try LocalWebSession(policy)
            }
            expiration?.invalidate()
            let timer = Timer(fire: policy.expires, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let local = self.local, !local.active else { return }
                    self.resetLocalOperations()
                    self.publishLocalPermissions()
                }
            }
            expiration = timer
            RunLoop.main.add(timer, forMode: .common)
            connection.reply(request, "web.policy.accepted")
        } catch {
            local?.revoke()
            resetLocalOperations()
            publishLocalPermissions()
            connection.reply(request, "error", ["code": "package_changed"])
        }
    }

    func resetLocalOperations() {
        guard let local else { return }
        local.clearGesture()
        let pending = actionRequests
        actionRequests.removeAll()
        for request in pending.values {
            connection.reply(request, "cancelled", ["code": "permission_revoked"])
        }
        transfers.clear()
        localSavePanel?.cancel(nil)
        localSavePanel = nil
        if !local.grants.contains("settings.read") { settings = [:] }
    }

    private func publishLocalPermissions() {
        guard let local, let web, let data = try? JSONEncoder().encode(local.grants.sorted()),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.__toolboxLifecycle?.('capabilities', \(json))", completionHandler: nil)
        publishSettings()
    }

    func encodedSettings() throws -> Data {
        if let local { return try JSONSerialization.data(withJSONObject: local.publicSettings(settings)) }
        return try JSONEncoder().encode(settings)
    }

    func publishSettings() {
        guard let web, let data = try? encodedSettings(),
              let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.__toolboxSettings?.(\(json))", completionHandler: nil)
    }

    func loadLocalPage(in webView: WKWebView, resources: LocalWebResources) {
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "zbox-offline-v1", encodedContentRuleList: LocalWebResources.rules
        ) { [weak self, weak webView] list, error in
            guard let self, let webView, self.web === webView else { return }
            guard let list, error == nil, self.local?.active == true else {
                self.failLoad(code: "offline_policy_failed")
                return
            }
            webView.configuration.userContentController.add(list)
            if webView.load(URLRequest(url: resources.entry)) == nil { self.failLoad() }
        }
    }

    private var foreground: Bool {
        NSApp.isActive && window?.isKeyWindow == true && window?.attachedSheet == nil
    }

    func handleLocalMessage(_ message: WKScriptMessage, session: LocalWebSession) {
        guard message.webView === web, message.frameInfo.isMainFrame, let url = message.frameInfo.request.url,
              localResources?.isEntry(url) == true else { return }
        if message.name == "activation" {
            if foreground && message.world == LocalWebResources.gestures { session.recordGesture() }
            return
        }
        guard message.name == "toolbox", message.world == .page,
              let body = message.body as? [String: Any], let id = body["id"] as? String, !id.isEmpty, id.utf8.count <= 128,
              let method = body["method"] as? String else { return }
        do {
            try session.authorize(method, foreground: foreground)
            switch method {
            case "action.result": finishAction(id: id, body: body)
            case "capabilities.get": serviceReply(id, .success(session.grants.sorted()))
            case "lifecycle.ready":
                initialized = true
                serviceReply(id, .success(true))
            case "lifecycle.setDirty":
                guard let value = body["value"] as? Bool else { throw WebServiceError(code: "invalid_arguments") }
                dirty = session.manifest.web?.window?.readOnly == true ? false : value
                serviceReply(id, .success(true))
            case "clipboard.writeText":
                guard let text = body["value"] as? String else { throw WebServiceError(code: "invalid_arguments") }
                guard text.utf8.count <= 16_000_000 else { throw WebServiceError(code: "too_large") }
                NSPasteboard.general.clearContents()
                guard NSPasteboard.general.setString(text, forType: .string) else { throw WebServiceError(code: "clipboard_unavailable") }
                serviceReply(id, .success(true))
            case "settings.read": serviceReply(id, .success(session.publicSettings(settings)))
            case "settings.open":
                connection.channel.send(Message("settings.open"))
                serviceReply(id, .success(true))
            case "storage.readText", "storage.writeText":
                handleService(id: id, method: method, body: body)
            case "transfer.begin", "transfer.append", "transfer.discard", "file.save":
                handleArchiveService(id: id, method: method, body: body)
            default: throw WebServiceError(code: "unsupported_capability")
            }
        } catch { serviceReply(id, .failure(error)) }
    }

    func windowDidResignKey(_ notification: Notification) { local?.clearGesture() }
}
