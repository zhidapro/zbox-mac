# zbox

zbox 是一款免费开源的桌面工具箱。在 Mac 上按下 `⌥ Space`，就能从同一个首页打开 19 款轻应用：截一张图并标注、找回刚才复制的内容，或把一篇 Markdown 草稿排成公众号文章。zbox 也提供独立的 Windows 版。

[下载安装](https://zbox.zhida.pro/#download) · [使用手册](https://zbox.zhida.pro/help.html) · [反馈问题](https://github.com/zhidapro/zbox-mac/issues) · [Windows 版](https://github.com/zhidapro/zbox-win)

![zbox 的 macOS 首页，左侧是导航栏，右侧可以搜索轻应用或点击卡片打开](assets/screenshots/home.png)

## 下载安装

从[官网下载页](https://zbox.zhida.pro/#download)选择对应系统的安装包。

| 系统 | 系统要求 | 安装与启动 |
| --- | --- | --- |
| macOS | macOS 15 或更新版本，支持 Apple 芯片和 Intel Mac | 打开 DMG，将 zbox 拖入「应用程序」并启动。默认按 `⌥ Space` 唤出首页。 |
| Windows | Windows 10 22H2 或 Windows 11，x64 | 运行 MSI 安装包，从「开始」菜单启动并完成首次设置。默认按 `Ctrl + Alt + Space` 唤出首页。 |

## 第一次使用：整理一段 JSON

1. 在 Mac 上按 `⌥ Space`，在首页搜索「JSON助手」，点击轻应用卡片。
2. 把 `{"project":"zbox","tasks":["截图","排版"]}` 粘贴到左侧「输入标准 JSON」，点击「格式化」。
3. 右侧「结果」会按层级展示内容。展开 `tasks` 可看到两个条目，点击「复制结果」即可把整理后的 JSON 粘贴到编辑器。

![JSON助手在左侧保留单行输入，在右侧以可折叠的树展示格式化结果](assets/screenshots/json.png)

在「发现」里可以启用或停用轻应用，在「我的」里可以调整快捷键。首次截图或录屏时，按 macOS 提示授予屏幕录制权限。

## 用 zbox 处理日常工作

### 把屏幕上的问题说清楚

用「屏幕截图」框选出问题的位置，画框或圈出细节，再按回车复制给同事。遇到长页面可以滚动截图，遇到图片里的文字可以用本机 OCR 提取。需要让对方看到操作顺序时，用「任意录屏」录下过程。

![屏幕截图已框选一张配色卡，红框标出蓝色色块，红圈标出另一个色值，选区下方可见标注工具栏](assets/screenshots/screenshot.png)

### 找回之前复制的内容

复制了几段文字和一张图后，可以打开「多剪切板」，按文本、图片或文件筛选历史记录，选中需要的一项再粘贴回原窗口。经常使用的答复可以收进「快捷回复」，按组调用。

![多剪切板的历史记录，以横向卡片同时展示文字和图片，上方可以搜索和筛选](assets/screenshots/clipboard.png)

### 把 Markdown 草稿排成公众号文章

在「公众号排版」左侧写 Markdown，右侧直接看标题、引文和列表的排版效果。选好样式后，点击「复制到公众号」，再粘贴到公众号编辑器。

![公众号排版将同一篇文章的 Markdown 原稿和带蓝色标题的排版预览并排显示](assets/screenshots/wechat-editor.png)

### macOS 轻应用一览

| 想做什么 | 可以打开的轻应用 |
| --- | --- |
| 截图、标注、取色，把参考图悬浮在桌面上 | 屏幕截图、截屏贴图、贴图展示、屏幕取色 |
| 录制一段操作演示或旁白 | 任意录屏、录音机 |
| 切换应用、排列窗口、按应用选择输入法 | 应用快切、桌面排列、输入法切换 |
| 找回复制记录、复用短语、对照译文 | 多剪切板、快捷回复、外语翻译 |
| 核对配置差异、整理接口返回值 | 文本比对、JSON助手 |
| 排版文章、处理配图、导出 Apple 备忘录 | 公众号排版、图像处理、导出备忘录 |
| 查农历和假期、为日常习惯设提醒 | 中华日历、习惯提醒 |

[Windows 版轻应用一览](https://gitee.com/zhidapro/zbox-win/blob/master/docs/light-apps.md)

## 从源码构建

准备 Xcode 16 或更新版本、Swift 6 工具链和 Python 3.9 或更新版本，在终端运行：

```sh
git clone https://github.com/zhidapro/zbox-mac.git
cd zbox-mac
python3 scripts/build.py --configuration debug
open build-debug/zBox.app
```

如果本机已经在用 zbox，希望调试时使用独立的数据目录，可以按开发指南启动调试实例。[构建、测试与验收](docs/development.md)

### 开发自己的轻应用

在 Codex 中打开本仓库，描述一个你想简化的操作。例如：

> 使用 `$zbox-light-app-dev` 开发一个离线「字数统计」轻应用。粘贴文本后显示字符数、段落数，并提供复制统计结果的按钮。

功能验证后，可以用 `$zbox-package` 将轻应用打包为 `.zhplugin`。[轻应用开发指南](.codex/skills/zbox-light-app-dev/SKILL.md) · [独立轻应用打包](.codex/skills/zbox-package/SKILL.md#打包独立轻应用)

## 反馈与联系

反馈问题时，请附上系统版本、zbox 版本和复现步骤。如果涉及某款轻应用，也请写上它的名称。[提交 macOS 问题](https://github.com/zhidapro/zbox-mac/issues)

- 微信 `zhidapro` · [联系邮箱](mailto:380558146@qq.com)
- 关注微信公众号「AI造物说」获取更新和使用技巧，也可以给项目点一个 Star。
- Gitee 仓库：[macOS 版](https://gitee.com/zhidapro/zbox-mac) · [Windows 版](https://gitee.com/zhidapro/zbox-win)

## 许可证

zbox 使用 MIT 许可证。第三方组件的许可信息收录在仓库的第三方声明中。[MIT 许可证](LICENSE) · [第三方声明](THIRD_PARTY_NOTICES.md)
