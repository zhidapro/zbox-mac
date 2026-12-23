import AppKit
import ToolboxCore
import ToolboxUI

/// All review, recovery and permission controls are native host views. No package code runs here.
extension HostWindow {
    var localNativeWarning: String {
        t("此轻应用将在 Mac 上运行独立程序。清单无法完整列出程序可以访问的资源。请确认来源可信。",
          "This app runs an independent program on your Mac. Its manifest cannot list all accessible resources. Check that you trust the source.")
    }

    func renderLocalPage(in root: NSView, below header: NSView) -> Bool {
        guard page.hasPrefix("local:") || page.hasPrefix("details:") else { return false }
        let body = stack([], spacing: 14)
        let top: NSView, bottom: NSView
        if page == "local:import", let review = localInspection {
            (top, bottom) = inspectionView(review, body: body)
        } else if page.hasPrefix("local:restore:") {
            let id = String(page.dropFirst("local:restore:".count))
            guard isLocalApp(id) else { return false }
            (top, bottom) = restoreView(id, body: body)
        } else if page.hasPrefix("details:") {
            let id = String(page.dropFirst("details:".count))
            guard isLocalApp(id) else { return false }
            if let app = host.runtime.manifests[id] { (top, bottom) = localAppDetails(app, body: body) }
            else { (top, bottom) = repairView(id, body: body) }
        } else { return false }
        let viewport = NSScrollView()
        viewport.drawsBackground = false
        viewport.hasVerticalScroller = true
        viewport.autohidesScrollers = true
        viewport.scrollerStyle = .overlay
        let document = PageView()
        viewport.documentView = document
        scroll = viewport
        for view in [top, viewport, bottom] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
            view.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 32).isActive = true
            view.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -32).isActive = true
        }
        document.translatesAutoresizingMaskIntoConstraints = false
        body.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(body)
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 24),
            viewport.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 18),
            viewport.bottomAnchor.constraint(equalTo: bottom.topAnchor),
            bottom.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            bottom.heightAnchor.constraint(equalToConstant: 68),
            document.widthAnchor.constraint(equalTo: viewport.contentView.widthAnchor),
            body.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            body.topAnchor.constraint(equalTo: document.topAnchor),
            body.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -18)
        ])
        return true
    }

    private func localTitle(_ title: String, back: String, extra: NSView? = nil) -> NSView {
        let button = marketButton(t("返回", "Back"), key: "local.back", symbol: "back", tone: .ghost) { [weak self] in
            self?.navigate(back)
        }
        button.iconOnly = true
        button.setAccessibilityLabel(button.title)
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.isEnabled = localInspection?.committing != true
        let bar = stack([button, label(title, size: 24, weight: .semibold), NSView()], vertical: false, spacing: 12)
        if let extra { bar.addArrangedSubview(extra) }
        bar.heightAnchor.constraint(equalToConstant: 36).isActive = true
        return bar
    }

    private func localFooter(_ text: String, icon: String = "info", buttons: [ActionButton]) -> NSView {
        let foot = NSView(), line = Surface(Style.line)
        let note = label(text, size: 12, secondary: true)
        note.maximumNumberOfLines = 2
        note.cell?.truncatesLastVisibleLine = true
        note.toolTip = text
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = stack([IconView(icon, size: 15), note, NSView()] + buttons, vertical: false, spacing: 12)
        fill(bar, in: foot)
        line.translatesAutoresizingMaskIntoConstraints = false
        foot.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: foot.leadingAnchor), line.trailingAnchor.constraint(equalTo: foot.trailingAnchor),
            line.topAnchor.constraint(equalTo: foot.topAnchor), line.heightAnchor.constraint(equalToConstant: 1)
        ])
        return foot
    }

    private func identityHeader(_ app: Manifest, iconURL: URL? = nil, preview: Bool = false, actions: [NSView] = [], versions: Bool = false) -> NSView {
        let image: NSView
        if preview {
            if let iconURL, let icon = Self.readHomeIcon(iconURL) {
                let picture = NSImageView()
                picture.image = icon
                picture.imageScaling = .scaleProportionallyUpOrDown
                picture.widthAnchor.constraint(equalToConstant: 60).isActive = true
                picture.heightAnchor.constraint(equalToConstant: 60).isActive = true
                image = picture
            } else { image = toolIcon("box", size: 60) }
        } else { image = marketIcon(app.id, size: 60) }
        let name = label(app.localizedName(localLanguage), size: 21, weight: .semibold)
        name.maximumNumberOfLines = 1
        name.lineBreakMode = .byTruncatingTail
        name.toolTip = name.stringValue
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let headline = stack([name], vertical: false, spacing: 9)
        if !versions, let version = app.version { headline.addArrangedSubview(badge(version, neutral: true)) }
        headline.addArrangedSubview(badge(t("本地导入", "Local import")))
        if !preview && !versions { headline.addArrangedSubview(pluginStatusBadge(app.id)) }
        headline.addArrangedSubview(NSView())
        let words = stack([], spacing: 6)
        add(headline, to: words)
        let summary = label(app.localizedSummary(localLanguage) ?? app.id, size: 13, secondary: true)
        summary.maximumNumberOfLines = 2
        summary.cell?.truncatesLastVisibleLine = true
        summary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        add(summary, to: words)
        return stack([image, words, NSView()] + actions, vertical: false, spacing: 16)
    }

    private func versionPair(_ current: String, _ next: String, restoring: Bool = false) -> NSView {
        func block(_ title: String, _ value: String, _ color: NSColor) -> NSView {
            let version = label(value, size: 18, weight: .medium)
            version.textColor = color
            version.maximumNumberOfLines = 1
            version.lineBreakMode = .byTruncatingTail
            version.toolTip = value
            version.widthAnchor.constraint(lessThanOrEqualToConstant: 150).isActive = true
            return stack([label(title, size: 12, secondary: true), version], spacing: 5)
        }
        return stack([block(t("当前版本", "Current"), current, Style.secondary), label("→", size: 21, secondary: true),
                      block(restoring ? t("恢复到", "Restore") : t("更新到", "Update"), next, Style.link)], vertical: false, spacing: 18)
    }

    private func identityPanel(_ app: Manifest, size: Int64? = nil) -> NSView {
        func field(_ title: String, _ text: String, warning: Bool = false) -> NSView {
            let key = label(title, size: 12.5, secondary: true)
            key.widthAnchor.constraint(equalToConstant: localLanguage == "en" ? 97 : 78).isActive = true
            let value = label(text, size: 13, weight: .medium)
            value.isSelectable = true
            value.lineBreakMode = .byCharWrapping
            value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let row = stack([key, value], vertical: false, spacing: 8)
            if warning {
                let status = label(t("身份未验证", "Unverified"), size: 12, weight: .medium)
                let color = Style.adaptive(0x95510B, 0xFFCD83)
                status.textColor = color
                status.setContentCompressionResistancePriority(.required, for: .horizontal)
                row.addArrangedSubview(IconView("info", size: 15, color: color))
                row.addArrangedSubview(status)
            }
            row.addArrangedSubview(NSView())
            return row
        }
        let mode = app.runtime == "web" ? t("Web 轻应用 · 独立窗口", "Web · Separate window") : t("原生轻应用 · 独立进程", "Native · Independent process")
        let left = stack([], spacing: 12), right = stack([], spacing: 12)
        add(field(t("轻应用 ID", "App ID"), app.id), to: left)
        add(field(t("运行方式", "Runtime"), mode), to: left)
        add(field(t("开发者", "Developer"), app.publisher?.name ?? t("未提供", "Not provided"), warning: true), to: right)
        if app.schemaVersion == 3 {
            let names = (app.platforms ?? []).map { $0 == "macos" ? "macOS" : "Windows x64" }
            add(field(t("支持平台", "Platforms"), names.joined(separator: localLanguage == "en" ? ", " : "、")), to: right)
        } else if let size {
            add(field(t("文件大小", "File size"), ByteCountFormatter.string(fromByteCount: size, countStyle: .file)), to: right)
        } else {
            let range = "ZBox ≥ " + (app.minimumHostVersion ?? "0.1.0") + (app.maximumHostVersion.map { " · ≤ " + $0 } ?? "")
            add(field(t("兼容版本", "Compatibility"), range), to: right)
        }
        let columns = stack([left, right], vertical: false, spacing: 24)
        columns.distribution = .fillEqually
        let panel = Surface(Style.canvas, radius: 9)
        fill(columns, in: panel, inset: 18)
        return panel
    }

    func localBanner(_ text: String, warning: Bool = true) -> NSView {
        let color = warning ? Style.adaptive(0x95510B, 0xFFCD83) : Style.success
        let panel = Surface(warning ? Style.adaptive(0xFFF7E8, 0x423524) : Style.successSoft, radius: 8)
        let field = label(text, size: 13)
        field.textColor = color
        fill(stack([IconView(warning ? "info" : "check", size: 16, color: color), field], vertical: false, spacing: 10), in: panel, inset: 12)
        return panel
    }

    private func localHeading(_ text: String, control: NSView? = nil) -> NSView {
        let row = stack([label(text, size: 16, weight: .semibold), NSView()], vertical: false)
        if let control { row.addArrangedSubview(control) }
        row.edgeInsets.top = 5
        return row
    }

    func localRows(_ rows: [(String, String, NSView, String)]) -> NSView {
        let panel = Surface(Style.surface, border: Style.line, radius: 9)
        let contents = stack([], spacing: 0)
        fill(contents, in: panel)
        for (i, item) in rows.enumerated() {
            if i > 0 {
                let rule = Surface(Style.line)
                rule.heightAnchor.constraint(equalToConstant: 1).isActive = true
                add(rule, to: contents)
            }
            let leading = Surface(Style.soft, radius: 8)
            fill(IconView(item.3, size: 17, color: Style.link), in: leading, inset: 9)
            let text = stack([], spacing: 4)
            add(label(item.0, size: 14, weight: .semibold), to: text)
            if !item.1.isEmpty { add(label(item.1, size: 12, secondary: true), to: text) }
            for line in text.arrangedSubviews {
                line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                line.setContentCompressionResistancePriority(.required, for: .vertical)
            }
            let row = NSView(), control = item.2
            for view in [leading, text, control] {
                view.translatesAutoresizingMaskIntoConstraints = false
                row.addSubview(view)
                view.centerYAnchor.constraint(equalTo: row.centerYAnchor).isActive = true
            }
            NSLayoutConstraint.activate([
                row.heightAnchor.constraint(greaterThanOrEqualToConstant: 65),
                leading.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 19),
                text.leadingAnchor.constraint(equalTo: leading.trailingAnchor, constant: 13),
                text.trailingAnchor.constraint(equalTo: control.leadingAnchor, constant: -13),
                text.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 12),
                control.widthAnchor.constraint(equalToConstant: min(230, ceil(control.fittingSize.width))),
                control.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -19),
                control.topAnchor.constraint(greaterThanOrEqualTo: row.topAnchor, constant: 8)
            ])
            add(row, to: contents)
        }
        return panel
    }

    private func inspectionView(_ review: LocalInspection, body: NSStackView) -> (NSView, NSView) {
        let choose = marketButton(t("重新选择", "Choose again"), key: "local.choose", symbol: "folder") { [weak self, weak review] in
            self?.host.chooseLightAppPackage(updating: review?.expectedID)
        }
        let cancel = marketButton(t("取消", "Cancel"), key: "local.cancel", tone: .standard, height: 36) { [weak self] in self?.navigate("my") }
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        let remaining = host.pendingPackageImports.count
        let file = review.file.lastPathComponent + (remaining > 0 ? t(" · 另有 \(remaining) 个文件", " · \(remaining) more") : "")
        let check = t("检查轻应用包", "Check light app")
        if let issue = review.issue, !review.committing {
            let title = t("未能导入轻应用", "Couldn’t import light app")
            let unchanged = t("未替换现有轻应用，已保存的数据不受影响。", "No apps were replaced. Your saved data remains unchanged.")
            add(inspectionResult(title, text: issue + "\n" + unchanged), to: body)
            cancel.title = remaining > 0 ? t("检查下一个", "Check next") : t("返回我的", "Back to My")
            choose.tone = .primary
            var buttons = [cancel, choose]
            if let id = review.expectedID, isLocalApp(id) {
                buttons.insert(marketButton(t("查看当前版本", "App details"), key: "local.current") { [weak self] in
                    self?.navigate("details:" + id)
                }, at: 0)
            }
            return (localTitle(check, back: "my"), localFooter(file, icon: "box", buttons: buttons))
        }
        guard let preview = review.preview, !review.committing else {
            let status = review.committing ? t("正在安装轻应用…", "Installing light app…") : t("正在检查轻应用…", "Checking light app…")
            let indicator = NSProgressIndicator()
            indicator.style = .spinning
            indicator.startAnimation(nil)
            body.edgeInsets.top = 80
            body.alignment = .centerX
            body.addArrangedSubview(indicator)
            body.addArrangedSubview(label(status, size: 16, weight: .medium))
            return (localTitle(check, back: "my"), localFooter(file, icon: "box", buttons: review.committing ? [] : [cancel]))
        }
        let app = preview.manifest, id = app.id
        if preview.kind == .current {
            add(inspectionResult(t("已安装此版本", "Already installed"),
                                 text: t("文件内容相同，无需重复安装。当前窗口、数据和权限保持不变。", "The files match. Your window, data and permissions are unchanged."),
                                 success: true), to: body)
            let details = marketButton(t("查看当前版本", "App details"), key: "local.current", tone: .primary, height: 36) { [weak self] in self?.navigate("details:" + id) }
            return (localTitle(check, back: "my"), localFooter(file, icon: "box", buttons: [cancel, details]))
        }
        let updating = preview.kind == .update || preview.kind == .repair
        let repair = preview.kind == .repair
        let heading = repair ? t("修复轻应用", "Repair light app") : updating ? t("更新轻应用", "Update light app") : t("导入轻应用", "Import light app")
        let version = versionPair(host.runtime.states[id]?.version ?? "—", app.version ?? "—")
        add(identityHeader(app, iconURL: preview.iconURL, preview: true, actions: updating ? [version] : [], versions: updating), to: body)
        if app.runtime == "native" { add(localBanner(localNativeWarning), to: body) }
        let granted = host.runtime.localPermissions(id)
        if updating {
            add(localBanner(t("无法确认此文件是否来自原作者。更新前请核对文件来源。", "The original developer cannot be verified. Check the file’s source before updating.")), to: body)
            if let old = host.runtime.manifests[id] {
                let current = old.runtime == "web" ? marketButton(t("查看当前权限", "Current permissions"), key: "local.grants") { [weak self] in
                    self?.showLocalGrants(old, granted: granted)
                } : nil
                add(localHeading(t("权限变化", "Permission changes"), control: current), to: body)
                add(permissionChanges(old, app), to: body)
            }
            let status = host.runtime.states[id]?.enabled == true ? t("保留当前启用状态。", "The app will remain enabled.") : t("保留当前停用状态。", "The app will stay disabled.")
            let revoked = granted.subtracting(preview.permissions).sorted().map { capabilityTitles[$0] ?? $0 }.joined(separator: " · ")
            let info = status + (revoked.isEmpty ? "" : t("更新后关闭", " Access revoked") + " · " + revoked)
            let restore = preview.rollbackVersion.map { t("可恢复至 " + $0, "Can restore " + $0) } ?? t("暂无备份", "No backup")
            add(localHeading(t("更新后保留的内容", "What you keep")), to: body)
            add(localRows([(t("草稿、设置与快捷键", "Drafts, settings and shortcuts"), info, label(restore, size: 12, secondary: true), "refresh")]), to: body)
        } else if preview.inheritsData {
            add(localBanner(t("检测到上次卸载时保留的数据。请先确认来源，再决定是否沿用。", "Local data from a previous installation was found. Check the source before reusing it.")), to: body)
        }
        add(identityPanel(app, size: preview.size), to: body)
        let offline = app.runtime == "web" ? badge(t("仅在本机运行", "Offline only")) : nil
        add(localHeading(t("权限与用途", "Permissions and purposes"), control: offline), to: body)
        let permissions = localCapabilities(app, grants: preview.permissions)
        if !permissions.isEmpty {
            add(localRows(permissions.map { item in
                let state: String
                if !item.toggleable { state = item.scope }
                else if item.keys.isSubset(of: preview.permissions) { state = t("允许", "Allowed") + " · " + item.scope }
                else { state = updating ? t("更新后关闭", "Off after update") : t("默认关闭", "Off by default") }
                return (item.title, item.reason, label(state, size: 12, secondary: true), item.icon)
            }), to: body)
        } else {
            add(label(t("未声明额外权限。", "No extra permissions declared."), secondary: true), to: body)
        }
        if app.runtime == "web" {
            add(stack([IconView("shield", size: 15), label(t("无法联网、读取剪贴板或在后台运行。导入后可在设置中管理权限。", "Network, clipboard reading and background execution are unavailable. Manage access in Settings."), size: 12, secondary: true)], vertical: false, spacing: 8), to: body)
        }
        let next = repair ? t("继续修复", "Continue repair") : updating ? t("继续更新", "Continue update") : t("继续导入", "Continue import")
        let proceed = marketButton(next, key: "local.continue", symbol: updating ? "refresh" : "download", tone: .primary, height: 36) { [weak self, weak review] in
            if let review { self?.confirmLocalImport(review) }
        }
        return (localTitle(heading, back: "my", extra: choose), localFooter(file, icon: "box", buttons: [cancel, proceed]))
    }

    private func showLocalGrants(_ app: Manifest, granted: Set<String>) {
        let items = localCapabilities(app, grants: granted).filter(\.toggleable)
        let text = items.map {
            let status = $0.keys.isSubset(of: granted) ? t("允许", "Allowed") : t("已关闭", "Off")
            return $0.title + " · " + status
        }
        _ = presentReminder(title: t("当前权限", "Current permissions"),
                            message: text.isEmpty ? t("没有生效的权限。", "No active permissions.") : text.joined(separator: "\n"),
                            primary: t("返回", "Back"), accessory: localHelp(app.id))
    }

    private func inspectionResult(_ title: String, text: String, success: Bool = false) -> NSView {
        let heading = label(title, size: 21, weight: .semibold)
        let detail = label(text, size: 13, secondary: true)
        detail.alignment = .center
        detail.preferredMaxLayoutWidth = 580
        detail.widthAnchor.constraint(lessThanOrEqualToConstant: 580).isActive = true
        let group = stack([IconView(success ? "check" : "info", size: 42, color: success ? Style.success : Style.amber), heading, detail], spacing: 16)
        group.alignment = .centerX
        group.edgeInsets.top = 90
        return group
    }

    private func permissionChanges(_ old: Manifest, _ next: Manifest) -> NSView {
        func declarations(_ app: Manifest) -> Set<String> {
            var fields = Set(app.capabilities)
            for directory in app.web?.storageDirectories ?? [] { fields.insert(t("数据目录 ", "Data folder ") + directory) }
            for endpoint in app.web?.requestEndpoints ?? [] { fields.insert(endpoint.method + " " + endpoint.url) }
            fields.formUnion(app.web?.networkResources ?? [])
            return fields
        }
        let before = declarations(old), after = declarations(next)
        let names = capabilityTitles
        let group = stack([], spacing: 0)
        for (title, values) in [(t("新增", "Added"), after.subtracting(before)),
                                (t("保留", "Kept"), after.intersection(before)),
                                (t("移除", "Removed"), before.subtracting(after))] {
            let text = values.sorted().map { names[$0] ?? $0 }.joined(separator: " · ")
            let description = label(text.isEmpty ? t("无", "None") : text, size: 13, weight: .medium)
            description.lineBreakMode = .byCharWrapping
            let line = stack([badge(title, neutral: title != t("新增", "Added")), description, NSView()], vertical: false, spacing: 12)
            line.edgeInsets = NSEdgeInsets(top: 10, left: 18, bottom: 10, right: 18)
            if !group.arrangedSubviews.isEmpty {
                let border = Surface(Style.line)
                border.heightAnchor.constraint(equalToConstant: 1).isActive = true
                add(border, to: group)
            }
            add(line, to: group)
        }
        let panel = Surface(Style.surface, border: Style.line, radius: 9)
        fill(group, in: panel)
        return panel
    }

    func localPermissionsPage(_ id: String) {
        navigate(id)
        if page == id { selectCategory(t("系统权限", "System permissions")) }
    }

    private func localAppDetails(_ app: Manifest, body: NSStackView) -> (NSView, NSView) {
        let id = app.id
        let enabled = host.runtime.states[id]?.enabled == true
        let busy = host.runtime.changingPackages.contains(id)
        let origin = marketView.detailsOrigin
        let back = origin == "home" ? t("返回首页", "Back to Home") : origin == "discover" ? t("返回发现", "Back to Discover") : t("返回我的", "Back to My")
        let top = stack([marketButton(back, key: "back", symbol: "back") { [weak self] in self?.navigate(origin) }, NSView()], vertical: false)
        let settings = marketButton(t("设置", "Settings"), key: "settings." + id, symbol: "settings", tone: .standard, height: 36) { [weak self] in self?.navigate(id) }
        let failure = host.runtime.failures[id]
        let openTitle = failure != nil ? t("重试", "Retry") : host.runtime.runs[id] != nil ? t("返回窗口", "Show window") : t("打开", "Open")
        let open = marketButton(enabled ? openTitle : t("启用", "Enable"), key: "open." + id, symbol: "play", tone: .primary, height: 36) { [weak self] in
            if enabled { self?.host.launchHomeTool(id) }
            else { self?.changeAvailability(id, enabled: true) }
        }
        open.isEnabled = !busy
        add(identityHeader(app, actions: [settings, open]), to: body)
        if let failure {
            add(localBanner(t("轻应用未能打开，原有数据已保留。", "Couldn’t open the app. Your data is safe.") + " " + failure), to: body)
        } else if let report = localReport, report.id == id {
            add(localBanner(report.text, warning: false), to: body)
        }
        add(identityPanel(app), to: body)
        if let issue = PluginCompatibility.issue(app, hostVersion: host.runtime.hostVersion) { add(localBanner(issue), to: body) }
        if host.runtime.needsLocalAdoption(id) {
            let adopt = marketButton(t("确认沿用", "Review"), key: "local.adopt") { [weak self] in self?.confirmLocalAdoption(id, openAfter: false) }
            add(localRows([(t("旧版本地安装", "Legacy installation"), t("请先核对来源与权限。", "Review the source and permissions first."), adopt, "shield")]), to: body)
        }
        add(localHeading(t("版本管理", "Versions")), to: body)
        let update = marketButton(t("选择更新包", "Choose package"), key: "local.update", symbol: "folder", tone: .standard, height: 30) { [weak self] in
            self?.host.chooseLightAppPackage(updating: id)
        }
        update.isEnabled = !busy
        var versions: [(String, String, NSView, String)] = [
            (t("从本地更新", "Update from file"), t("选择同一轻应用的新版 .zbox 文件。", "Choose a new .zbox file for this light app."), update, "refresh")
        ]
        if app.runtime == "web" {
            let backup = host.runtime.previousVersion(id)
            let restore = marketButton(t("恢复上一版本", "Restore version"), key: "local.restore") { [weak self] in self?.navigate("local:restore:" + id) }
            restore.isEnabled = !busy && backup != nil
            let hint = backup.map { t("恢复到 \($0)，保留当前草稿和使用偏好。", "Restore \($0) and retain current drafts and preferences.") }
                ?? t("暂无可恢复版本。成功打开后，下次更新会保留此版本。", "Open this version successfully to keep it as a backup when updating.")
            let control: NSView = backup == nil ? label(t("暂无备份", "No backup"), size: 12, secondary: true) : restore
            versions.append((t("恢复上一版本", "Previous version"), hint, control, "refresh"))
        }
        add(localRows(versions), to: body)
        let manage = marketButton(t("管理权限", "Permissions"), key: "local.permissions", symbol: "shield") { [weak self] in self?.localPermissionsPage(id) }
        add(localHeading(t("权限与数据", "Permissions and data"), control: manage), to: body)
        if app.runtime == "web" {
            let granted = host.runtime.localPermissions(id)
            let count = localCapabilities(app, grants: granted).filter { $0.toggleable && $0.keys.isSubset(of: granted) }.count
            add(localRows([(t("仅在本机运行", "Offline only"), t("不支持联网、读取剪贴板或后台运行。", "No network access, clipboard reading or background execution."),
                            label(t("\(count) 项已允许", "\(count) allowed"), size: 12, secondary: true), "shield")]), to: body)
        } else { add(localBanner(localNativeWarning), to: body) }
        add(localHeading(t("支持的操作", "Available actions")), to: body)
        for action in app.declaredActions {
            let title = app.actions == nil ? t("打开", "Open") : app.localizedActionTitle(action, language: localLanguage)
            add(label(title + " · " + (action.requiresUI ? t("需要操作界面", "Requires a window") : t("无需操作界面", "No window required")), size: 13, secondary: true), to: body)
        }
        let remove = marketButton(t("卸载轻应用", "Uninstall"), key: "local.uninstall") { [weak self] in self?.confirmUninstall(id) }
        let toggle = marketButton(enabled ? t("停用", "Disable") : t("启用", "Enable"), key: "toggle." + id, tone: .standard, height: 36) { [weak self] in
            self?.changeAvailability(id, enabled: !enabled)
        }
        remove.isEnabled = !busy
        toggle.isEnabled = !busy
        return (top, localFooter(t("本地包需手动更新。", "Update local packages manually."), buttons: [remove, toggle]))
    }

    /// A missing or unreadable payload has no trusted app title, icon or settings.
    private func repairView(_ id: String, body: NSStackView) -> (NSView, NSView) {
        let top = localTitle(t("修复轻应用", "Repair light app"), back: "my")
        let version = host.runtime.states[id]?.version ?? "—"
        let busy = host.runtime.changingPackages.contains(id)
        add(localBanner(t("轻应用文件缺失或损坏，无法打开。你可以重新导入同版本原包或更新包，保留本机数据。",
                          "Some files are missing or damaged. Reimport the original package or a newer version to keep local data.")), to: body)
        let choose = marketButton(t("选择轻应用包", "Choose package"), key: "local.update", symbol: "folder", tone: .standard) { [weak self] in
            self?.host.chooseLightAppPackage(updating: id)
        }
        choose.isEnabled = !busy
        var rows = [(id, t("本地导入", "Local import") + " · " + version, choose as NSView, "box")]
        if let previous = host.runtime.previousVersion(id) {
            let restore = marketButton(t("恢复上一版本", "Restore version"), key: "local.restore") { [weak self] in
                self?.navigate("local:restore:" + id)
            }
            restore.isEnabled = !busy
            rows.append((t("恢复到 ", "Restore ") + previous, t("保留当前草稿和偏好。", "Keep drafts and preferences."), restore, "calendar"))
        }
        add(localRows(rows), to: body)
        let remove = marketButton(t("卸载轻应用", "Uninstall"), key: "local.uninstall") { [weak self] in self?.confirmUninstall(id) }
        remove.isEnabled = !busy
        return (top, localFooter(id, icon: "box", buttons: [remove]))
    }

    private func restoreView(_ id: String, body: NSStackView) -> (NSView, NSView) {
        let current = host.runtime.states[id]?.version ?? "—", destination = "details:" + id
        let top = localTitle(t("恢复上一版本", "Restore previous version"), back: destination)
        let cancel = marketButton(t("取消", "Cancel"), key: "local.cancel", tone: .standard, height: 36) { [weak self] in self?.navigate(destination) }
        cancel.keyEquivalent = "\u{1b}"
        cancel.keyEquivalentModifierMask = []
        guard let previous = host.runtime.previousVersion(id) else {
            add(localBanner(t("暂无可用的恢复点。", "No recovery point is available.")), to: body)
            return (top, localFooter(id, buttons: [cancel]))
        }
        let versions = versionPair(current, previous, restoring: true)
        if let app = host.runtime.manifests[id] {
            add(identityHeader(app, actions: [versions], versions: true), to: body)
        } else {
            add(localRows([(id, t("本地导入", "Local import"), versions, "box")]), to: body)
        }
        if let failure = host.runtime.failures[id] { add(localBanner(failure), to: body) }
        add(localHeading(t("恢复后的变化", "What changes")), to: body)
        func note(_ text: String) -> NSView { label(text, size: 12, secondary: true) }
        let enabled = host.runtime.states[id]?.enabled == true
        add(localRows([
            (t("轻应用版本", "App version"), t("将替换当前版本。恢复后请手动打开。", "Replaces the current version. Open it manually after restoring."), note(current + " → " + previous), "refresh"),
            (t("草稿和设置", "Drafts and settings"), t("保留当前草稿和最新偏好。", "Your current drafts and preferences are retained."), note(t("保持不变", "Unchanged")), "folder"),
            (t("系统权限", "System permissions"), t("移除旧版不支持的权限，已关闭的权限不会自动开启。", "Unsupported permissions are removed. Disabled permissions stay off."), note(t("不新增授权", "No new grants")), "shield"),
            (t("启停与快捷键", "App status and shortcuts"), t("保留当前启停状态及打开快捷键。", "Keep the app status and assigned shortcut."), note(enabled ? t("已启用", "Enabled") : t("已停用", "Disabled")), "keyboard")
        ]), to: body)
        add(label(t("已导出的文件不受影响。", "Exported files are unaffected."), size: 12, secondary: true), to: body)
        let restore = marketButton(t("继续恢复", "Continue restore"), key: "local.confirmRestore", symbol: "refresh", tone: .primary, height: 36) { [weak self] in
            self?.confirmLocalRestore(id, version: previous)
        }
        restore.isEnabled = !host.runtime.changingPackages.contains(id)
        return (top, localFooter(t("恢复点", "Recovery point") + " · " + id + " " + previous, icon: "calendar", buttons: [cancel, restore]))
    }
}
