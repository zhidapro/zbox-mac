import ToolboxCore

// The bundled catalog belongs to the host; adding an app does not change other plugin binaries.
enum HostTools {
    enum Entry { case settings, window, direct }
    struct App {
        let id: String, icon: String, name: String, summary: String, english: String
        let entry: Entry
    }
    static let catalog = [
        App(id: "official.screenshot", icon: "capture", name: "屏幕截图", summary: "区域、窗口与整屏截图，支持四种基础标注。", english: "Screenshot", entry: .direct),
        App(id: "official.pin", icon: "pin-display", name: "贴图展示", summary: "图片置顶在桌面，边工作边参考。", english: "Pin Image", entry: .window),
        App(id: "official.switch", icon: "switch", name: "应用快切", summary: "为常用应用绑定独立快捷键，快速唤起窗口。", english: "App Switch", entry: .settings),
        App(id: "official.layout", icon: "layout", name: "桌面排列", summary: "半屏、四分屏与跨显示器移动，整理工作空间。", english: "Window Layout", entry: .settings),
        App(id: "official.clipboard", icon: "clipboard", name: "多剪切板", summary: "查找文本、图片与文件历史，返回原窗口粘贴。", english: "Clipboard History", entry: .settings),
        App(id: "official.reply", icon: "reply", name: "快捷回复", summary: "分组管理常用短语，复制或填入输入框。", english: "Quick Reply", entry: .settings),
        App(id: "official.prompt-library", icon: "prompt-library", name: "提示词库", summary: "按分组和标签整理提示词，填入变量后复制，也可浏览提示词市场。", english: "Prompt Library", entry: .window),
        App(id: "official.diff", icon: "diff", name: "文本比对", summary: "双栏对照文本，准确定位每一处行内差异。", english: "Text Diff", entry: .window),
        App(id: "official.json", icon: "json", name: "JSON助手", summary: "格式化、压缩与校验 JSON，保留数字精度。", english: "JSON Assistant", entry: .window),
        App(id: "official.sql", icon: "sql", name: "SQL助手", summary: "美化、压缩与净化标准 SQL，定位语法错误。", english: "SQL Assistant", entry: .window),
        App(id: "official.timestamp", icon: "timestamp", name: "Unix时间戳", summary: "时间戳与日期时间双向转换，支持批量处理和时区切换。", english: "Unix Timestamp", entry: .window),
        App(id: "official.network-assistant", icon: "network-assistant", name: "网络助手", summary: "查看本机 IP 和公网 IPv4，检测网站连通性和分流结果。", english: "Network Assistant", entry: .window),
        App(id: "official.computer-info", icon: "computer-info", name: "电脑信息", summary: "查看系统、硬件、存储和本机 IP，复制配置摘要。", english: "Computer Info", entry: .window),
        App(id: "official.recording", icon: "recording", name: "任意录屏", summary: "圈选任意范围，倒计时录制画面与声音。", english: "Screen Recorder", entry: .direct),
        App(id: "official.colorpicker", icon: "colorpicker", name: "屏幕取色", summary: "放大查看屏幕像素，一键复制 HEX、RGB 或 HSL。", english: "Color Picker", entry: .direct),
        App(id: "official.capture-pin", icon: "pin", name: "截屏贴图", summary: "框选屏幕后立即悬浮，拖动参考，Esc 退出贴图。", english: "Capture and Pin", entry: .settings),
        App(id: "official.calendar", icon: "calendar", name: "中华日历", summary: "农历阳历、节气、放假调休与节日倒计时。", english: "Chinese Calendar", entry: .window),
        App(id: "official.recorder", icon: "recorder", name: "录音机", summary: "录制麦克风与电脑内部声音，暂停续录，自动保存。", english: "Voice Recorder", entry: .window),
        App(id: "official.translator", icon: "translator", name: "外语翻译", summary: "中文与英语、日语、韩语互译，多渠道对照。", english: "Translator", entry: .window),
        App(id: "official.hot-news", icon: "hot-news", name: "热点新闻", summary: "按渠道浏览和搜索国内外热榜，点击标题查看原文或话题。", english: "Trending News", entry: .window),
        App(id: "official.daily-reminder", icon: "daily-reminder", name: "习惯提醒", summary: "喝水、起立、锻炼与学习提醒，打卡并回顾日常积累。", english: "Habit Reminders", entry: .window),
        App(id: "official.input-source", icon: "input-source", name: "输入法切换", summary: "按应用自动选择输入法，保留临时手动选择。", english: "Input Switch", entry: .settings),
        App(id: "official.notes-export", icon: "notes-export", name: "导出备忘录", summary: "导出备忘录和附件，支持 Markdown 与 HTML。", english: "Export Notes", entry: .window),
        App(id: "official.wechat-editor", icon: "wechat-editor", name: "公众号排版", summary: "编辑文章、保存原稿与图片，复制到公众号。", english: "WeChat Formatter", entry: .window),
        App(id: "official.image-workbench", icon: "image-workbench", name: "图像处理", summary: "本地压缩、裁剪、拼图与批量处理图片。", english: "Image Studio", entry: .window)
    ]
    static let ids = catalog.map(\.id)
    static let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })
    static let icons = byID.mapValues(\.icon).merging(["dev.native": "box", "dev.web": "json"]) { existing, _ in existing }
    static func entry(_ id: String) -> Entry { byID[id]?.entry ?? .window }
    static let defaultOrder = [
        "official.calendar", "official.hot-news", "official.daily-reminder", "official.input-source", "official.notes-export", "official.wechat-editor", "official.image-workbench", "official.translator", "official.recorder", "official.screenshot", "official.capture-pin", "official.recording", "official.pin", "official.colorpicker",
        "official.clipboard", "official.switch", "official.layout", "official.diff", "official.json", "official.sql", "official.timestamp", "official.network-assistant", "official.computer-info", "official.reply", "official.prompt-library"
    ]
    static let names = byID.mapValues(\.name)
    static func category(_ id: String) -> Int {
        switch id {
        case "official.diff", "official.json", "official.sql", "official.timestamp", "official.network-assistant", "official.computer-info", "official.colorpicker", "official.image-workbench": return 2
        case "official.wechat-editor": return 3
        case "official.calendar", "official.daily-reminder", "official.hot-news": return 4
        default: return 1
        }
    }
}
