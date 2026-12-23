import Foundation
import PluginPackages
import ToolboxCore

extension PluginRun {
    func releaseQueue() {
        ready = true
        let waiting = queued
        queued.removeAll()
        for message in waiting { channel.send(message) }
    }

    /// No open, context or settings may reach an older container before negotiation.
    func handlePolicyMessage(_ message: Message) -> Bool {
        if message.action == "ready" {
            guard !ready, policyRequest == nil, message.values["localWebPolicy"] == "1",
                  message.values["bridgeVersion"] == "1" else {
                policyFailed("incompatible_host")
                return true
            }
            sendPolicy()
            return true
        }
        guard message.id == policyRequest else { return false }
        policyRequest = nil
        guard message.action == "web.policy.accepted" else {
            policyFailed(message.values["code"] ?? "permission_denied")
            return true
        }
        if !ready { releaseQueue() }
        if policyRenewal == nil {
            let timer = Timer(timeInterval: 1200, repeats: true) { [weak self] _ in
                guard let self, !stopping, process.isRunning else { return }
                localPolicy?.expires = Date().addingTimeInterval(3600)
                sendPolicy()
            }
            policyRenewal = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        return true
    }

    func sendPolicy() {
        guard !stopping, let policy = localPolicy, let values = try? policy.values() else { return }
        let message = Message("web.policy", values)
        policyRequest = message.id
        channel.send(message)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, process.isRunning, !stopping, policyRequest == message.id else { return }
            policyFailed("timeout")
        }
    }

    func invalidateAuthorization() {
        policyRenewal?.invalidate()
        policyRenewal = nil
        if let url = localPolicy?.authorizationFile { try? FileManager.default.removeItem(at: url) }
    }

    private func policyFailed(_ code: String) {
        invalidateAuthorization()
        let reason = "无法确认离线权限，请重新打开轻应用或更新 ZBox。 / Offline policy unavailable. Reopen the app or update ZBox."
        if !ready {
            let waiting = replies
            replies.removeAll()
            queued.removeAll()
            for (id, callback) in waiting { callback(Message("error", id: id, ["code": code, "message": reason])) }
            if process.isRunning { process.terminate() }
        } else {
            // Keep unsaved text accessible. No privileged calls can pass the lease check.
            onEvent?(Message("web.policy.failed", ["code": code, "message": reason]))
        }
    }
}

extension PluginRuntime {
    func verifiedPolicy(for manifest: Manifest) throws -> LocalWebPolicy? {
        let id = manifest.id
        guard Self.isLocal(id), let state = states[id] else { return nil }
        guard let record = try localStore(id).read(state) else {
            guard manifest.runtime == "native" else { throw LocalInstallStore.damaged }
            return nil   // Previously installed native v1/v2, before receipts existed.
        }
        guard localRecords[id] == record, manifest.runtime == record.package.runtime,
              manifest.entry == record.package.entry, manifest.version == record.package.version else {
            throw LocalInstallStore.damaged
        }
        do { try localStore(id).verify(record, payload: package(id)) }
        catch { throw LocalInstallStore.damaged }
        guard manifest.runtime == "web" else { return nil }
        return LocalWebPolicy(pluginID: id, root: package(id), businessRoot: businessRoot(id), generation: record.generation,
                              indexDigest: record.package.indexDigest, granted: localPermissions(id))
    }

    func markLocalOpened(_ id: String, run: PluginRun) {
        guard var record = localRecords[id], record.generation == run.localPolicy?.generation, !record.opened,
              !run.stopping, states[id]?.enabled == true else { return }
        do {
            record.opened = true
            try localStore(id).save(record)
            localRecords[id] = record
        } catch { launchFailures[id] = error.localizedDescription }
    }

    func contextForRun(_ run: PluginRun) -> [String: String] {
        guard let policy = run.localPolicy, manifests[policy.pluginID]?.schemaVersion == 3 else { return context }
        return context.filter { $0.key == "theme" || $0.key == "language" }
    }

    func localPermissions(_ id: String) -> Set<String> {
        guard states[id]?.installed == true, let record = localRecords[id], record.generation == states[id]?.transaction,
              let manifest = manifests[id], manifest.runtime == "web", record.package.runtime == "web" else { return [] }
        return record.granted.intersection(manifest.capabilities).intersection(WebResource.capabilities)
    }

    func setLocalPermission(_ id: String, capability: String, allowed: Bool) throws {
        try setLocalPermissions(id, capabilities: [capability], allowed: allowed)
    }

    func setLocalPermissions(_ id: String, capabilities: Set<String>, allowed: Bool) throws {
        guard !changingPackages.contains(id), !stoppingForExit, let state = states[id], state.installed,
              var record = localRecords[id], record.package.runtime == "web", try localStore(id).read(state) == record,
              let manifest = manifests[id], !capabilities.isEmpty, capabilities.isSubset(of: manifest.capabilities),
              capabilities.isSubset(of: WebResource.capabilities) else { throw WireError.invalid }
        if allowed { record.granted.formUnion(capabilities) }
        else { record.granted.subtract(capabilities) }
        guard record != localRecords[id] else { return }
        let run = runs[id]
        var pending = run?.localPolicy
        if var policy = pending, let url = policy.authorizationFile {
            guard policy.generation == record.generation else { throw WireError.invalid }
            policy.revision += 1
            policy.granted = record.granted
            policy.expires = Date().addingTimeInterval(3600)
            try policy.authorizationStamp.write(to: url, options: .atomic)
            pending = policy
        }
        do { try localStore(id).save(record) }
        catch {
            if let prior = run?.localPolicy, let url = prior.authorizationFile { try? prior.authorizationStamp.write(to: url, options: .atomic) }
            throw error
        }
        localRecords[id] = record
        if let run, !run.stopping {
            run.localPolicy = pending
            if run.ready || run.policyRequest != nil { run.sendPolicy() }
            run.send(Message("settings", settingsValues(id)))
        }
    }

    func localSettings(_ manifest: Manifest) -> [String: String] {
        let id = manifest.id
        let values = (try? PluginSettingsFile(root: businessRoot(id)).values) ?? [:]
        var filtered: [String: String] = [:]
        filtered["confirmBeforeClosing"] = values["confirmBeforeClosing"] ?? (manifest.schemaVersion == 3 ? "true" : nil)
        guard localPermissions(id).contains("settings.read") else { return filtered }
        if manifest.schemaVersion == 3 {
            for field in manifest.webSettings {
                filtered[field.key] = values[field.storageKey].flatMap { field.accepts($0) ? $0 : nil } ?? field.defaultValue
            }
        } else {
            filtered = values.filter { key, _ in
                ![UserModelStore.settingsKey, "retiredModelCredentials", "readClipboardOnOpen"].contains(key)
                    && !key.hasPrefix("credential.") && !key.hasPrefix("web.")
            }
        }
        return filtered
    }

    func monitorLocalClose(_ id: String, run: PluginRun, request: Message) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self, weak run] in
            guard let self, let run, runs[id] === run, !run.stopping, run.replies[request.id] != nil else { return }
            if !run.closePromptVisible, forceLocalClose?(id) == true {
                guard run.replies[request.id] != nil else { return }
                let callback = run.replies.removeValue(forKey: request.id)
                run.stop(forUpdate: true) { callback?(Message("close.prepared", id: request.id, ["allowed": "true"])) }
            } else { monitorLocalClose(id, run: run, request: request) }
        }
    }

    func exportLocalData(_ id: String, to destination: URL) throws {
        guard Self.isLocal(id), states[id]?.installed == true, !changingPackages.contains(id),
              manifests[id]?.runtime == "web", destination.isFileURL else { throw WireError.invalid }
        let data = businessRoot(id)
        guard !destination.resolvingSymlinksInPath().path.hasPrefix(data.resolvingSymlinksInPath().path + "/") else { throw WireError.invalid }
        try FileManager.default.copyItem(at: data, to: destination)
    }

    func deleteLocalData(_ id: String) throws {
        guard Self.isLocal(id), let state = states[id], state.installed, !state.enabled, !changingPackages.contains(id),
              runs[id] == nil, manifests[id]?.runtime == "web" else { throw WireError.invalid }
        let tx = PackageTransaction(root: dataRoot, id: id)
        try tx.begin(lastCommit: state.transaction)
        defer { tx.discardUnjournaled() }
        let store = localStore(id)
        let record = try store.read(state)
        let index = try record.map { prior -> LocalWebIndex in
            let index = try LocalWebIndex(root: package(id))
            guard index.digest == prior.package.indexDigest else { throw LocalInstallStore.damaged }
            return index
        }
        var next = states
        try tx.apply(.settings, path: state.packagePath ?? "plugins/\(id)/current", settings: nil, changes: [:], removeBusiness: true) { token in
            next[id]?.transaction = token
            if let record {
                let cleared = LocalInstallRecord(id: id, generation: token, package: record.package, old: record.owner,
                                                   previous: nil, granted: [], opened: record.opened)
                try store.publish(cleared, index: index, checkpoint: nil) { try writeRegistry(next) }
                localRecords[id] = cleared
            } else { try writeRegistry(next) }
        }
        states = next
        changed?()
    }
}
