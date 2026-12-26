import AppKit
import ImageIO
import ToolboxCore
import ToolboxUI

// The downloaded pixel dimensions must never change the user's window size.
private final class LightAppPreview: NSImageView {
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 260) }
}

extension HostWindow {
    func pluginDetails(_ body: NSStackView, id: String) {
        let origin = marketView.detailsOrigin
        let backTitle = origin == "home" ? t("返回首页", "Back to Home") :
            origin == "my" ? t("返回我的", "Back to My") : t("返回发现", "Back to Discover")
        let back = marketButton(backTitle, key: "back", symbol: "back") { [weak self] in self?.navigate(origin) }
        body.addArrangedSubview(back)

        let installed = host.runtime.states[id]?.installed == true
        let current = host.runtime.manifests[id]
        let info = host.market.info(id)
        let name = marketName(id, installed: current?.name)
        let summary = HostTools.byID[id].map(discoverySummary) ?? current?.summary ?? ""
        add(stack([marketIcon(id, size: 54), heading(name, summary)], vertical: false, spacing: 14), to: body)
        let actions = stack([], vertical: false, spacing: 10)
        if installed {
            let enabled = host.runtime.states[id]?.enabled == true
            let toggle = marketButton(enabled ? t("停用轻应用", "Disable light app") : t("启用轻应用", "Enable light app"),
                                      key: "toggle." + id, tone: .standard) { [weak self] in
                self?.changeAvailability(id, enabled: !enabled)
            }
            toggle.isEnabled = host.market.progress[id] == nil && !host.runtime.changingPackages.contains(id)
            actions.addArrangedSubview(pluginStatusBadge(id))
            actions.addArrangedSubview(NSView())
            actions.addArrangedSubview(toggle)
            if enabled || host.market.hasUpdate(id) || host.market.progress[id] != nil {
                actions.addArrangedSubview(marketAction(id))
            }
        } else {
            actions.addArrangedSubview(hostLabel(t("未安装", "Not installed"), .detail))
            actions.addArrangedSubview(NSView())
            actions.addArrangedSubview(marketAction(id))
        }
        add(actions, to: body)
        if let error = host.market.failures[id] ?? host.runtime.failures[id] { add(notice(error), to: body) }
        if let issue = info?.issue ?? (installed ? nil : host.market.catalogError) { add(notice(issue), to: body) }
        guard let manifest = info?.manifest ?? current else {
            add(hostLabel(pluginIntroduction(id, summary: summary)), to: body)
            body.addArrangedSubview(refreshMarketButton())
            return
        }
        let compatibility = PluginCompatibility.issue(manifest, hostVersion: host.runtime.hostVersion)
        var rows = [
            (t("轻应用版本", "App version"), manifest.version ?? t("未声明（旧版包）", "Not declared (legacy package)")),
            (t("兼容 ZBox 版本", "Compatible ZBox versions"), compatibilityRange(manifest)),
            (t("当前 ZBox", "Current ZBox"), host.runtime.hostVersion + " · " + (compatibility ?? t("兼容", "Compatible"))),
            (t("支持平台", "Supported platforms"), manifest.platforms?.joined(separator: "、") ?? t("未声明（沿用旧包平台校验）", "Not declared (legacy platform validation)")),
            (t("运行方式", "Runtime"), manifest.runtime == "web" ? t("Web 轻应用 · 本地离线界面", "Web app · Local offline interface") : t("原生轻应用 · 独立进程", "Native app · Separate process")),
            (t("首页入口", "Home entry"), homeEntryDescription(id))
        ]
        if let info {
            rows.insert((t("下载大小", "Download size"), downloadSize(info.bytes)), at: 1)
            if let date = info.publishedAt {
                rows.insert((t("发布时间", "Release date"), DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none)), at: 2)
            }
            if let version = current?.version, version != manifest.version {
                rows.insert((t("已安装版本", "Installed version"), version), at: 0)
            }
        }
        func sectionTitle(_ title: String) {
            let heading = hostLabel(title, .sectionTitle)
            body.addArrangedSubview(heading)
            body.setCustomSpacing(12, after: heading)
        }
        sectionTitle(t("基本信息", "Basic information"))
        let information = stack([], spacing: 12)
        for (title, value) in rows {
            let key = hostLabel(title, .detail); key.widthAnchor.constraint(equalToConstant: 150).isActive = true
            let detail = hostLabel(value); detail.isSelectable = true
            let row = stack([key, detail], vertical: false, spacing: 16); row.alignment = .top
            add(row, to: information)
        }
        let card = Surface(Style.canvas, border: Style.line, radius: 10); fill(information, in: card, inset: 18); add(card, to: body)
        if let info {
            if !info.permissions.isEmpty {
                sectionTitle(t("权限用途", "Permissions and data use"))
                add(hostLabel(info.permissions.map(localizedPermission).joined(separator: "\n")), to: body)
            }
            if !info.notes.isEmpty {
                sectionTitle(t("更新说明", "Release notes"))
                let notes = info.notes == "精简轻应用图标和资源，支持按需安装与独立更新。" ?
                    t(info.notes, "Smaller icons and resources, on-demand installation and independent updates.") : info.notes
                add(hostLabel(notes), to: body)
            }
            for url in info.screenshots { addScreenshot(url, title: name, to: body) }
        }
        sectionTitle(t("详细介绍", "About this app"))
        add(hostLabel(pluginIntroduction(id, summary: summary)), to: body)
        sectionTitle(t("支持的操作", "Available actions"))
        for action in manifest.declaredActions {
            let actionTitle = id == "official.input-source" ? (["input-source.start": t("启动自动切换", "Start automatic switching"), "input-source.status": t("查看运行状态", "View status"), "open": t("打开设置", "Open settings")][action.id] ?? action.title) : action.title
            let displayTitle = ["official.sql", "official.timestamp", "official.network-assistant", "official.computer-info", "official.hot-news", "official.prompt-library"].contains(id) && action.id == "open" ? t(actionTitle, "Open " + name) : actionTitle
            add(hostLabel(displayTitle + " · " + (action.requiresUI ? t("需要操作界面", "Requires an interface") : t("无需操作界面", "Runs without an interface"))), to: body)
        }
        add(notice(t("安装后不会自动运行。更新会保留启停状态、设置和个人数据。", "Installation will not launch the app. Updates preserve its enabled state, settings and personal data.")), to: body)
    }

    private func addScreenshot(_ url: URL, title: String, to body: NSStackView) {
        let preview = LightAppPreview()
        preview.setAccessibilityLabel(t("轻应用截图", "Light app screenshot") + " · " + title)
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.isHidden = true
        add(preview, to: body)
        host.market.loadScreenshot(url) { [weak preview] data in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1400
            ]
            guard let preview, let data, let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return }
            preview.image = NSImage(cgImage: image, size: .zero)
            preview.isHidden = false
        }
    }

    // Preserve the signed text for new or changed permission declarations.
    private func localizedPermission(_ text: String) -> String {
        guard host.context["language"] == "en" else { return text }
        switch text {
        case "截屏需要屏幕录制权限，自动滚动需要辅助功能权限，翻译时访问网络。": return "Capture requires Screen Recording, and automatic scrolling requires Accessibility. Translation uses the network."
        case "截屏时需要屏幕录制权限。": return "Capture requires Screen Recording."
        case "按操作读取剪贴板图片或所选文件。": return "Reads the clipboard image or a selected file on request."
        case "按录制范围和音视频来源申请屏幕录制、麦克风或摄像头权限。显示按键时分别检查辅助功能和输入监控权限。": return "Recording may require Screen Recording, Microphone or Camera depending on the selected sources. Showing keystrokes checks Accessibility and Input Monitoring separately."
        case "按音源申请麦克风或系统音频录制权限。": return "Requests Microphone or System Audio Recording for the selected source."
        case "读取屏幕颜色需要屏幕录制权限。": return "Sampling colors requires Screen Recording."
        case "恢复最小化窗口需要辅助功能权限。": return "Restoring minimized windows requires Accessibility."
        case "调整窗口位置和大小需要辅助功能权限。": return "Moving or resizing windows requires Accessibility."
        case "开启采集后才记录剪贴板历史，回填需要辅助功能权限。": return "Clipboard history is opt-in. Pasting requires Accessibility."
        case "回填快捷语需要辅助功能权限。": return "Pasting phrases requires Accessibility."
        case "复制提示词时写入剪贴板。": return "Writes copied prompts to the clipboard."
        case "开启后台提醒后由轻应用弹出提醒窗口。": return "The light app shows a reminder window when background alerts are enabled."
        case "启用自动切换后在本机读取前台应用和输入源。": return "Automatic switching checks the foreground app and input source locally."
        case "导出时通过自动化访问备忘录并写入所选目录。": return "Export uses Automation to read Notes and writes to your selected folder."
        case "在本机处理文本，可复制或导出结果。": return "Processes text locally. Results can be copied or exported."
        case "在本机转换，复制结果时写入剪贴板。": return "Converts locally and writes copied results to the clipboard."
        case "在本机读取系统、硬件和网络配置，仅在复制时写入剪贴板。": return "Reads system, hardware and network settings locally. Writes to the clipboard only when you copy."
        case "检查公网 IP 和连通性时访问远程站点。": return "Contacts remote sites for public IP and connectivity checks."
        case "在本机比对，复制结果时写入剪贴板。": return "Compares locally and writes copied results to the clipboard."
        case "节假日数据更新时需要联网。": return "Uses the network to update holidays."
        case "查看热点时联网获取所选渠道的热榜。": return "Retrieves trending topics from the selected sources online."
        case "翻译时向所选服务发送原文，可在设置中启用读取剪贴板。": return "Sends source text to selected translation services. Reading the clipboard is opt-in."
        case "保存文章时写入所选目录，并按需下载外链图片。": return "Saves to the selected folder and downloads linked images as needed."
        case "在本机读取所选图片并保存处理结果。": return "Reads selected images and saves results locally."
        default: return text
        }
    }

    func compatibilityRange(_ manifest: Manifest) -> String {
        switch (manifest.minimumHostVersion, manifest.maximumHostVersion) {
        case let (minimum?, maximum?): return "\(minimum) – \(maximum)" + t("（含边界）", " (inclusive)")
        case let (minimum?, nil): return "≥ \(minimum)"
        case let (nil, maximum?): return "≤ \(maximum)" + t("（未声明下限）", " (no lower bound declared)")
        case (nil, nil): return t("未声明版本范围，按通信协议兼容规则检查", "No version range declared; compatibility follows the host protocol")
        }
    }

    func homeEntryDescription(_ id: String) -> String {
        if HostTools.entry(id) == .settings {
            return t("设置页型 · 点击进入设置", "Settings · Opens app settings")
        }
        if HostTools.entry(id) == .direct {
            return t("直接执行型 · 点击开始核心功能", "Direct action · Starts the core function")
        }
        return t("窗口型 · 点击打开或唤起主窗口", "Window · Opens or focuses the app window")
    }

    func pluginIntroduction(_ id: String, summary: String) -> String {
        switch id {
        case "official.prompt-library": return t("在本机按分组和标签管理提示词，搜索标题或正文，给常用模板加星标。用 {{变量名}} 标记要替换的内容，填好后复制成稿。点击市场或来源链接时才会在默认浏览器中打开网站。可在设置里导出 JSON 备份。", "Organize prompts locally with groups, tags and stars. Search by title or text and use {{variables}} to customize a template before copying. Only clicking a marketplace or source link opens a website in your default browser. Export a JSON backup from settings.")
        case "official.wechat-editor": return t("编辑 Markdown、预览文章样式并复制到公众号。原稿、排版结果和图片保存在你选择的目录；保存时尝试下载外链图片，失败可重试或替换。", "Edit Markdown, preview styles and copy for WeChat. Originals, formatted output and images are stored in your chosen folder. External images are fetched on save; failures can be retried or replaced.")
        case "official.input-source": return t("为不同应用指定输入法。明确开启后，切换应用时自动匹配；没有规则时保持当前或使用默认输入法。不监听键盘，无需辅助功能权限。", "Assign input sources to apps. Enable automatic switching to apply rules when apps become active. Unmatched apps keep the current source or use your default. No keyboard monitoring or Accessibility access.")
        case "official.hot-news": return t("按渠道查看国内外热榜，搜索已加载的标题、X 帖子或作者。点击条目后，用默认浏览器打开原文、话题或搜索结果。打开窗口或刷新时会访问已开启渠道的公开数据源，部分榜单由第三方提供。除 X 热议帖外，各渠道最近一次成功加载的榜单保存在本机。关闭窗口后停止请求。", "Browse trends by source and search headlines, X posts or authors. Select an item to open the original article, topic or search results in your default browser. Opening or refreshing the window fetches enabled feeds from public sources, including third-party services. The last successful results are cached on this Mac except for X posts. Closing the window stops requests.")
        case "official.daily-reminder": return t("为喝水、起立、锻炼、冥想、阅读和背单词等习惯安排重复提醒。周/月日历、定量打卡、手动日志、按日期和习惯统计，支持暂停与归档、CSV 和完整备份恢复。数据仅保存在本机 SQLite。明确开启后台后关闭窗口继续提醒，退出 ZBox 后停止。", "Schedule repeating reminders for water, standing, exercise, meditation, reading and vocabulary. Week/month calendars, quantitative check-ins, notes, date/habit statistics, pause/archive, CSV and full backup/restore. Data stays in local SQLite. Background reminders require explicit consent and stop when ZBox quits.")
        case "official.recorder": return t("录制麦克风、电脑内部声音或两者混录。支持开始、暂停/继续、停止并保存，三个动作可分别设置全局快捷键。可选 M4A/AAC 或 WAV/PCM，录音持续写入本机暂存，保存失败时可选择其他目录重试。首页只打开窗口，不自动录音。麦克风和系统音频权限按需申请；仅保存音频，不保存画面。混录建议使用耳机。", "Record microphone, system audio, or both. Start, pause/resume and stop/save have separate global shortcuts. Choose M4A/AAC or WAV/PCM. Temporary audio stays on your Mac; failed saves can be retried in another folder. Home only opens the window. Permissions are requested as needed. Only audio is saved. Headphones are recommended for mixing.")
        case "official.screenshot": return t("支持区域、窗口和整屏截图，可添加形状、箭头、文字、步骤、高亮及马赛克，支持撤销与重做。长截图可手动滚动或自动滚动拼接，右侧实时预览；支持本地 OCR、截图翻译（有道或 Bing）、复制、保存与交接贴图展示。保存和复制可添加圆角及本地背景，四边间距可调整；翻译仅将识别文字发送给选定服务。\n使用时需要屏幕录制权限，自动滚动需要辅助功能权限。长截图应避开固定栏、动图与视频，不设固定图片高度上限，实际长度取决于可用内存。", "Capture a region, window or display. Annotate with shapes, arrows, text, steps, highlights and mosaic, with undo and redo. Stitch scrolling screenshots manually or automatically, preview the result, recognize text locally, translate with Youdao or Bing, copy, save or pin. Add rounded corners and a local background with adjustable padding when saving or copying. Translation sends only recognized text to the selected service.\nScreen Recording permission is required; automatic scrolling also needs Accessibility. Avoid fixed headers, animation and video when stitching. No fixed height limit; available memory determines the practical length.")
        case "official.pin": return t("将剪贴板或本地图片置顶显示，适合对照资料、临时参考和跨窗口工作。支持拖动、缩放、透明度调整及统一隐藏或显示；没有可用图片时可选择本地文件。窗口位置与大小会记忆，图片内容不随会话保存。", "Keep clipboard or local images above other windows for reference. Drag, zoom, adjust opacity, or hide and show pins together. Choose a local file when the clipboard has no image. Window placement is remembered; image content is not saved between sessions.")
        case "official.switch": return t("为常用应用分别绑定快捷键，应用未运行时启动，已运行时激活并尝试恢复最近窗口。可在设置中添加应用、调整或清除独立快捷键；应用移动后可重新关联路径。恢复最小化窗口需要辅助功能权限。", "Assign a separate shortcut to each app. Launch an app when closed, or activate it and try to restore its recent window when running. Add apps, change or clear shortcuts, and relink moved applications in settings. Restoring minimized windows needs Accessibility permission.")
        case "official.layout": return t("通过快捷键或悬停菜单排列当前窗口，支持居中、最大化、上下左右半屏、四分屏、恢复布局和跨显示器移动。以屏幕可用区域为边界，保留连续排列前的窗口位置。需要辅助功能权限；目标应用的最小尺寸、全屏状态等可能限制排列。", "Arrange the active window with shortcuts or the hover menu: center, maximize, halves, quarters, restore, or move between displays. Uses the available display area and retains the original placement across consecutive arrangements. Requires Accessibility; target app size limits and full-screen state can restrict placement.")
        case "official.clipboard": return t("明确启用后记录文本、图片和文件引用，可搜索、按类型筛选、预览、复制或回填原窗口。支持键盘选择和 1–9 快速粘贴；粘贴项移至历史第一位。可设置保留时间、数量、图片缓存上限与应用黑名单，默认保留 30 天、1000 条、512 MB 图片。\n回填需要辅助功能权限。文件历史保存引用，清理历史不会删除原文件；暂停或停用后停止采集。", "After you enable collection, retain text, images and file references. Search, filter, preview, copy or paste into the original window. Supports keyboard navigation and 1–9 quick paste; pasted items move to the top. Configure retention, item count, image cache and excluded apps. Defaults: 30 days, 1,000 items and 512 MB of images.\nPasting needs Accessibility. File history stores references; clearing history does not delete source files. Pausing or disabling stops collection.")
        case "official.reply": return t("在设置页集中管理常用快捷语，支持搜索、分组、新建、编辑、删除及复制。快捷键打开调用面板，与设置页共用同一份短语库，修改即时同步。可复制或尝试回填原输入框，回填需要辅助功能权限，不会代替你发送消息。", "Manage reusable phrases in settings with search, groups, creation, editing, deletion and copying. The shortcut panel uses the same library and reflects changes. Copy phrases or paste into the original input with Accessibility permission; messages are never sent automatically.")
        case "official.translator": return t("中文与英语、日语、韩语等在线互译。默认直连有道与 Bing 网页翻译，可在设置中选择一个或多个渠道；GLM 等免费模型需填写个人密钥，密钥只保存在系统钥匙串。可选打开时读取剪贴板并自动翻译，默认关闭；不持续监听、不保存原文或译文。网页服务可能限流或调整。", "Translate between Chinese, English, Japanese, Korean and more. Connects directly to Youdao and Bing by default. Choose one or more services in Settings; free AI models require a personal API key stored in Keychain. Optional clipboard translation on explicit open is off by default. No background monitoring or saved translation history. Web services may change or rate-limit requests.")
        case "official.calendar": return t("离线查看 1901–2099 年公历、农历与二十四节气，展示中国传统节日和精选国外节日。中国放假与补班使用独立年度数据，内置 2024–2026 年，打开后每日联网检查当年与次年安排并缓存；未收录年份不推算调休。支持按节日或中国假期倒计时、年月跳转与回到今天，日期统一按北京时间。首页直接打开或唤起中华日历窗口，无需系统日历或其他隐私权限。", "An offline calendar for 1901–2099 with Gregorian and Chinese lunar dates, solar terms, Chinese festivals and selected international observances. Includes 2024–2026 Chinese holiday schedules, with daily online checks for current and next-year schedules while open and an offline cache. Unavailable schedules are never inferred. Switch between festival and Chinese holiday countdowns, navigate months and return to today. Dates use China Standard Time. Home opens or focuses the calendar; no Calendar or other privacy permissions are required.")
        case "official.diff": return t("本地双栏文本比对，输入后自动计算差异，支持行号、Unicode 行内高亮、差异连接线及双向合并。可交换两侧、导入 UTF-8 或带 BOM 的 UTF-16 文件、自动换行、同步滚动、忽略空白和复制结果。每侧最多 2000 行，合计最多 20 万字符。输入仅保留在当前会话。关闭前提醒默认关闭，可在设置中开启。", "Compare two texts locally with automatic updates, line numbers, Unicode inline highlighting, connectors and merging in either direction. Swap sides, import UTF-8 or BOM-marked UTF-16 files, wrap lines, sync scrolling, ignore whitespace and copy results. Limits: 2,000 lines per side and 200,000 characters total. Input stays in memory. Enable close confirmation in Settings to be prompted about drafts.")
        case "official.sql": return t("在本机美化、压缩、净化标准 SQL 并定位语法错误。⌘ Enter 美化原文，可复制结果或保存为 .sql 文件。窗口记住关键字和缩进偏好，SQL 文本只保留在当前会话。", "Format, minify and clean standard SQL locally and locate syntax errors. Press ⌘ Enter to format. Copy the result or save a .sql file. Formatting preferences persist between sessions.")
        case "official.computer-info": return t("查看计算机名、macOS 版本、处理器、内存、显卡、显示器、磁盘和本机 IP。可单独复制参数，也可复制省略计算机名、序列号、卷名和网络地址的配置摘要。仅在打开窗口和刷新时读取，关闭窗口后清除结果。", "View your computer name, macOS version, CPU, memory, GPU, displays, storage and local IP addresses. Copy a single value or a summary that omits names, serial numbers and network addresses. Details are read locally when you open or refresh the window and discarded on close.")
        case "official.network-assistant": return t("查看本机 IP、子网掩码、网关和公网 IPv4，测试网站连通性，比较各网站看到的 IPv4 和 IPv6 出口。检测时会访问第三方服务，对方可见出口 IP。默认手动检测，可在设置中开启新窗口自动检测网络概览。网站分流始终手动启动。关闭窗口后清除结果。", "View your local IP, subnet mask, gateway and public IPv4. Test connectivity and compare the IPv4 and IPv6 exits reported by websites. Third-party services can see your outbound IP during checks. Checks are manual by default. You can run an overview check when opening a new window. Split tunneling checks always start manually. Closing the window clears the results.")
        case "official.timestamp": return t("查看并复制当前时间戳，按秒或毫秒在时间戳和日期时间之间转换。可选择时区、批量转换并定位出错的行。所有转换均在本机完成，关闭窗口后不会保留输入和结果。", "View or copy the current timestamp and convert between dates and Unix seconds or milliseconds. Choose a time zone, convert multiple lines and locate invalid entries. Conversion is offline. Inputs and results are discarded when the window closes.")
        case "official.json": return t("本地校验、格式化与压缩标准 JSON，支持语法高亮、折叠展开、缩进选择、错误行列定位与完整结果复制。按原始 token 处理，保留数字精度、键顺序和重复键，并提示重复键。\n最多 200 万输入字符、256 层嵌套、5 万个值和 400 万输出字符；语法错误或超限保留原文。输入仅保留在当前会话。", "Validate, format and compact standard JSON locally. Includes highlighting, folding, indentation settings, error locations and full-result copying. Preserves numeric precision, key order and duplicate keys, with duplicate-key warnings.\nLimits: 2 million input characters, 256 nesting levels, 50,000 values and 4 million output characters. Invalid or oversized input is retained. Input stays in memory for the current session.")
        case "official.recording": return t("圈选屏幕任意区域，倒计时后录制画面，可按需选择系统声音、麦克风和摄像头。支持录制控制及本地保存，相关画质、声音、外观与快捷键在设置页管理。开始录制需要屏幕录制权限，使用麦克风或摄像头时分别请求对应权限。", "Select a screen region and record after a countdown, with optional system audio, microphone and camera. Control recording and save locally; manage quality, sound, appearance and shortcuts in settings. Screen Recording permission is required. Microphone and Camera permissions are requested when those inputs are used.")
        case "official.colorpicker": return t("在屏幕上放大查看像素并拾取颜色，一键复制 HEX、RGB 或 HSL，适合界面设计和颜色核对。可在设置中调整使用方式及快捷键。取色时需要屏幕录制权限，颜色在本机处理。", "Inspect magnified screen pixels and copy colors as HEX, RGB or HSL for design and color matching. Configure behavior and shortcuts in settings. Picking requires Screen Recording permission; colors are processed locally.")
        case "official.capture-pin": return t("框选屏幕后立即生成悬浮贴图，可拖动位置进行对照，按 Esc 退出。首页点击进入设置，快捷键直接发起截屏贴图；可配置权限、窗口属性和快捷键。截取屏幕时需要屏幕录制权限。", "Select a screen region to create a floating pin immediately. Drag it for reference and press Esc to close. Home opens settings; the assigned shortcut starts capture directly. Configure permissions, window properties and shortcuts. Screen Recording permission is required.")
        default: return summary.isEmpty ? t("此轻应用未提供详细介绍。可参考上方清单信息及支持的操作。", "This app has no detailed description. Refer to its manifest information and available actions above.") : summary
        }
    }
}
