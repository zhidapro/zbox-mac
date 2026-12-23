import Foundation
import ToolboxCore

extension PluginRuntime {
    /// Called after bundled upgrades and explicit preference changes; installation itself never invokes business actions.
    func restoreBackgroundApps() {
        for (id, manifest) in manifests {
            guard !changingPackages.contains(id), let declaration = manifest.background, states[id]?.installed == true, states[id]?.enabled == true,
                  runs[id] == nil, launchFailures[id] == nil, !deferredBackgroundStarts.contains(id), settingsValues(id)[declaration.enabledSetting] == "true" else { continue }
            invokeAction(PluginInvocation(pluginID: id, action: declaration.action), forAgent: false) { [weak self] result in
                if !result.ok, result.code != "updating" { self?.launchFailures[id] = result.message ?? "后台提醒启动失败 / Background startup failed" }
            }
        }
    }
    func patchNativeSettings(_ id: String, values: [String: String]) throws {
        let screenshotHint = id == "official.screenshot" && states[id]?.enabled == true
            && values.count == 1 && ["true", "false"].contains(values["showToolbarHint"] ?? "")
        guard manifests[id]?.runtime == "native", (manifests[id]?.background != nil || screenshotHint), states[id]?.installed == true,
              !values.isEmpty, values.count <= 32,
              values.allSatisfy({ $0.key.range(of: "^[a-z][A-Za-z0-9]{0,63}$", options: .regularExpression) != nil && $0.value.utf8.count <= 4096 }) else { throw WireError.invalid }
        try patchSettings(id, changes: values)
        changed?()
    }
}

extension PluginRuntime {
    func patchSettings(_ id: String, changes: [String: String]) throws {
        if let manifest = manifests[id], manifest.schemaVersion == 3 {
            guard states[id]?.installed == true, !changingPackages.contains(id), changes.allSatisfy({ key, value in
                if key == "confirmBeforeClosing" { return ["true", "false"].contains(value) }
                return manifest.webSettings.contains { $0.storageKey == key && $0.accepts(value) }
            }) else { throw WireError.invalid }
        }
        try PluginSettingsFile(root: businessRoot(id)).patch(changes)
        runs[id]?.send(Message("settings", settingsValues(id)))
    }
}
