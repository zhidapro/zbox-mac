# macOS 工程

从仓库根目录按 [构建入口](../README.md#构建) 操作。系统和架构要求、签名以及更新流程见 [构建签名与更新](../docs/构建签名与更新.md)，脚本和人工验收见 [测试与回归](../docs/测试与回归.md)。

## 源码导航

| 目录 | 职责 |
| --- | --- |
| [Sources/ZboxHost](Sources/ZboxHost) | 首页、设置、快捷键、轻应用安装、IPC 与进程监督 |
| [Sources/ToolboxCore](Sources/ToolboxCore)、[Sources/ToolboxUI](Sources/ToolboxUI) | 共享清单、协议、偏好、主题与界面组件 |
| [Sources/PluginPackages](Sources/PluginPackages) | 本地包的解包、验证和暂存 |
| [Sources/WebContainer](Sources/WebContainer)、[WebTools](WebTools) | 共享 WKWebView 容器、桥接和 Web 轻应用 |
| [Sources/AppUpdates](Sources/AppUpdates)、[Sources/ZBoxUpdater](Sources/ZBoxUpdater) | 更新检查、校验和独立替换助手 |
| [Package.swift](Package.swift)、[scripts/build.py](scripts/build.py) | SwiftPM 目标、应用包组装和内置清单生成 |
| [Tests](Tests)、[Fixtures](Fixtures) | 测试和可公开的合成夹具 |

## 内置轻应用

| 轻应用与稳定 ID | 载荷 | 首页入口 |
| --- | --- | --- |
| 屏幕截图 `official.screenshot` | ScreenshotPlugin | 直接执行 |
| 截屏贴图 `official.capture-pin` | ScreenshotPlugin | 设置页 |
| 贴图展示 `official.pin` | PinPlugin | 窗口 |
| 任意录屏 `official.recording` | RecordingPlugin | 直接执行 |
| 屏幕取色 `official.colorpicker` | ColorPickerPlugin | 直接执行 |
| 应用快切 `official.switch` | UtilityPlugin | 设置页 |
| 桌面排列 `official.layout` | UtilityPlugin | 设置页 |
| 多剪切板 `official.clipboard` | UtilityPlugin | 设置页 |
| 快捷回复 `official.reply` | UtilityPlugin | 设置页 |
| 录音机 `official.recorder` | AudioRecorderPlugin | 窗口 |
| 习惯提醒 `official.daily-reminder` | HabitReminderPlugin | 窗口 |
| 输入法切换 `official.input-source` | InputSourcePlugin | 设置页 |
| 导出备忘录 `official.notes-export` | NotesExportPlugin | 窗口 |
| JSON助手 `official.json` | WebTools/json | 窗口 |
| 文本比对 `official.diff` | WebTools/diff | 窗口 |
| 中华日历 `official.calendar` | WebTools/calendar | 窗口 |
| 外语翻译 `official.translator` | WebTools/translator | 窗口 |
| 公众号排版 `official.wechat-editor` | WebTools/wechat-editor | 窗口 |
| 图像处理 `official.image-workbench` | WebTools/image-workbench | 窗口 |

入口分类来自 [HostTools.swift](Sources/ZboxHost/HostTools.swift)，运行路由见 [QuickAccess.swift](Sources/ZboxHost/QuickAccess.swift)。交付时以生成的清单为准。`CalendarPlugin` 仍参与编译和测试，当前随包的中华日历使用 Web 实现。

设置入口与快捷键按各自用途执行。多剪切板首页进入设置，快捷键打开历史；截屏贴图首页进入设置，快捷键直接框选。默认绑定和启用状态以 [Entry.swift](Sources/ZboxHost/Entry.swift) 及宿主运行逻辑为准，已保存的用户设置优先。数据、系统权限与输出目录见 [使用与权限](../docs/使用与权限.md)。
