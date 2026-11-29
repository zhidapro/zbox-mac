# zbox for macOS

zbox 是一款免费的 macOS 工具箱，内置 19 款轻应用。宿主统一管理入口、启停、设置和快捷键。原生轻应用按需启动独立进程，Web 轻应用通过 WKWebView 加载本地资源。

[项目官网](https://zbox.zhida.pro/) · [macOS 发行与下载](https://gitee.com/zhidapro/zbox-mac/releases)

## 安装与使用

支持 **macOS 15 或更新版本**。同一个 Universal 安装包适用于 Apple 芯片和 Intel Mac。

1. 在官网点击「免费下载 macOS 版」，或在 Gitee 发行列表下载 `zBox-<版本>-macos-universal.dmg` 或对应的 `.zip` 附件。
2. 打开 DMG，把 `zBox.app` 拖入「应用程序」，随后推出磁盘映像。使用 ZIP 时，先解压，再将应用移入「应用程序」。
3. 从「应用程序」打开 zbox。默认按 `⌥ Space` 唤起主窗口。「发现 → 查看详情」可启停轻应用，「我的」可打开轻应用设置。检查更新时，选择菜单栏的「检测更新」或「我的 → 关于我们 → 检查更新」。

截图、取色和录屏等功能按系统提示授予屏幕录制权限，窗口排列和快捷回填需要辅助功能权限。录音、摄像头和备忘录按所用功能申请权限。偏好和业务数据默认在 `~/Library/Application Support/zBox/`，截图、录屏和录音默认保存到 `~/zBox/` 下的 `image/`、`video/` 和 `audio/` 对应目录，GIF 也保存到 `image/`。

## 内置轻应用

当前源码在全新数据目录中安装并启用全部内置轻应用。剪贴板采集和输入法自动切换等后台功能可在各自设置中开启。下表的入口指点击首页卡片后的行为。[轻应用目录](Sources/ZboxHost/HostTools.swift) · [启动与启停](Sources/ZboxHost/Runtime.swift)

| 轻应用 | 首页入口 | 功能与用途 |
| --- | --- | --- |
| 屏幕截图 | 直接执行 | 区域、窗口或整屏截图，支持标注、长截图、本机 OCR 和截图翻译，适合截图反馈或保存网页。 |
| 截屏贴图 | 设置页 | 默认按 `⌥ P` 框选屏幕并生成悬浮贴图，适合随手固定一块内容作参考。 |
| 贴图展示 | 窗口 | 把剪贴板或本地图片置顶，可缩放和调整透明度，适合对照图片工作。 |
| 任意录屏 | 直接执行 | 选区录制，可选系统声音、麦克风和摄像头，导出 MP4、MOV 或无声 GIF。 |
| 录音机 | 窗口 | 录制麦克风、系统声音或混录，可暂停续录，适合保存旁白或音频片段。 |
| 屏幕取色 | 直接执行 | 放大拾取屏幕像素，复制 HEX、RGB 或 HSL，适合设计取色。 |
| 应用快切 | 设置页 | 给常用应用分配各自的快捷键，一键启动或切回。 |
| 桌面排列 | 设置页 | 半屏、四分屏或跨显示器移动窗口，适合并排办公和多屏布局。 |
| 多剪切板 | 设置页 | 搜索和回填文本、图片及文件引用，默认按 `⌥ X` 打开历史。 |
| 快捷回复 | 设置页 | 分组维护常用短语，快捷复制或回填，适合重复回复和填表。 |
| 习惯提醒 | 窗口 | 设置重复提醒、打卡和看统计，适合养成喝水、运动或阅读习惯。 |
| 输入法切换 | 设置页 | 按前台应用自动切换输入法，适合在编辑器与中文聊天工具之间切换。 |
| 导出备忘录 | 窗口 | 将 Apple 备忘录导出为 Markdown 或 HTML，尽力保留附件，适合备份迁移。 |
| JSON助手 | 窗口 | 本地校验、格式化和压缩 JSON，保留数字精度和键顺序，适合排查接口数据。 |
| 文本比对 | 窗口 | 双栏比较文本，支持行内标记和双向合并，适合核对配置、日志或文案。 |
| 中华日历 | 窗口 | 查看公历、农历、节气、放假调休和倒计时，适合查日期或规划假期。 |
| 外语翻译 | 窗口 | 多渠道在线翻译，默认选中有道，可启用 Bing 或配置个人模型。 |
| 公众号排版 | 窗口 | 编辑 Markdown、预览样式和管理文章素材，复制排版结果到公众号后台。 |
| 图像处理 | 窗口 | 本地压缩、裁剪、加水印、拼图和批量转换，适合准备配图或统一图片尺寸。 |

外语翻译发送输入文字，截图翻译发送本机 OCR 识别出的文字，两者都只发给选定渠道。个人密钥保存在系统钥匙串。[第三方服务说明](THIRD_PARTY_NOTICES.md#translation-services)

## 从源码构建

1. 安装与本机系统兼容的 Xcode 16 或更新版本，首次打开时完成组件安装。用 `xcodebuild -version`、`swift --version` 和 `python3 --version` 确认 Xcode、Swift 6 工具链和 Python 3.9 或更新版本。运行 Web 测试时另需支持 `node --test` 的 Node.js。[Xcode 系统要求](https://developer.apple.com/xcode/system-requirements)
2. 在完整源码根目录运行构建脚本。SwiftPM 会在首次构建时下载依赖。

   ```sh
   cd /path/to/zbox-mac
   python3 scripts/build.py --configuration debug
   ```

3. 用 `open build-debug/zBox.app` 打开产物，试用首页的 JSON助手。已有 zbox 数据时，先退出当前实例，再用以下命令隔离调试数据。也可打开 `zBox.xcodeproj`，选择 `zBox` scheme 后按 `⌘ R`。[构建脚本](scripts/build.py) · [Xcode scheme](zBox.xcodeproj/xcshareddata/xcschemes/zBox.xcscheme)

   ```sh
   ZBOX_DEV_DATA="$(mktemp -d)"
   TOOLBOX_DATA_ROOT="$ZBOX_DEV_DATA" "$PWD/build-debug/zBox.app/Contents/MacOS/zbox-host"
   ```

## 用 AI 开发和打包轻应用

1. 在 Codex 中打开源码目录，指定 `$zbox-light-app-dev`，说明使用场景、输入输出、首页入口、权限和数据位置。新增交互时先做可点击的 HTML 原型，确认后再实现。纯页面和本地数据处理可用 Web，系统 API 或后台任务可用原生实现。[开发约定](AGENTS.md) · [轻应用开发 Skill](.codex/skills/zbox-light-app-dev/SKILL.md)
2. 在载荷根目录写 `manifest.json`，声明独立 ID、`x.y.z` 版本、`schemaVersion: 2`、`hostProtocol: 1`、入口、适用平台、所需能力和普通及悬浮 PNG 图标。Web 参考 `window.toolbox` 桥接，原生参考 IPC 协议。随宿主发布的轻应用还需登记 `HostTools.swift` 和 `scripts/build.py`，新增原生目标时更新 `Package.swift`。[包校验](Sources/PluginPackages/PluginPackage.swift) · [Web 桥接](Sources/WebContainer/Entry.swift) · [原生协议](Sources/ToolboxCore/Protocol.swift)
3. 用 `package_plugin.py` 打包载荷，输出放在载荷目录之外。回归脚本用回声夹具验证导入、打开、更新和卸载，需要已构建的 Debug 应用和已登录的图形会话。验证自己的包时，参考脚本通过测试驱动的 `package.import` 传入包路径。[打包脚本](scripts/package_plugin.py) · [导入回归](scripts/verify_plugin_packages.py)

   ```sh
   python3 scripts/package_plugin.py /path/to/light-app --output "$(mktemp -d)/light-app.zhplugin"
   ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_plugin_packages.py
   ```

> 使用 $zbox-light-app-dev 为 zbox 做一个离线「按行去重」轻应用。先做可点击的 Web 原型，确认后使用独立 ID 和宿主剪贴板桥接，生成 `.zhplugin`，在隔离的 Debug 宿主里验证导入、打开和复制结果。

## 打包 macOS 安装包

用 `$zbox-package` 核对版本、签名和归档。先备份需要保留的旧产物，再在空的 `dist/` 下生成本地验收包。

```sh
env -u ZBOX_SIGNING_IDENTITY python3 scripts/build.py --configuration release --allow-ad-hoc --dmg
(cd dist && shasum -a 256 -c SHA256SUMS.txt)
```

应用生成在 `build/zBox.app`。`dist/` 包含 Universal ZIP、DMG、`zbox-update.json`、校验文件、发行说明和构建诊断信息。正式分发用 `--signing-identity` 指定 Developer ID Application 证书，完成 Apple 公证后，以最终 ZIP 和 DMG 更新校验文件，并确认清单里的 ZIP 地址、字节数和摘要。发行标签默认等于宿主版本，带 `v` 时传入 `--release-tag`。[打包 Skill](.codex/skills/zbox-package/SKILL.md) · [Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## 目录与常用脚本

| 位置 | 作用 |
| --- | --- |
| [Package.swift](Package.swift) · [Package.resolved](Package.resolved) · [zBox.xcodeproj](zBox.xcodeproj) | SwiftPM 目标、锁定依赖与 Xcode 构建入口。 |
| [Sources/ZboxHost](Sources/ZboxHost) | `Entry.swift` 启动宿主，`HostWindow.swift` 实现界面，`HostTools.swift` 登记轻应用，`Runtime.swift` 管理生命周期。 |
| [Sources](Sources) | 原生轻应用及共享模块。`ToolboxCore` 定义协议，`ToolboxUI` 提供界面组件，`PluginPackages` 校验轻应用包，`AppUpdates` 和 `ZBoxUpdater` 处理宿主更新。 |
| [WebTools](WebTools) · [Sources/WebContainer](Sources/WebContainer) | 六款 Web 轻应用、共享外观和 WKWebView 桥接。 |
| [assets](assets) · [licenses](licenses) | 品牌、轻应用图标及第三方许可。 |
| [Tests](Tests) | Swift 与 Web 测试及合成素材。原生测试探针随构建放入应用旁的 `Development/`，Web 探针由集成测试准备。 |
| [scripts](scripts) · [.codex/skills](.codex/skills) | 构建、打包、验收工具和项目 Skill。 |

在仓库根目录运行源码测试。

```sh
swift test
node --test Tests/*.test.cjs WebTools/translator/translator.test.cjs
node scripts/test_calendar_web.cjs
python3 -m unittest discover -s scripts -p 'test_*.py'
```

- **改动后重建或打包**。`build.py` 组装宿主，`package_plugin.py` 单独生成 `.zhplugin`。仅在双架构二进制已用当前源码编译时用 `build.py --skip-build`。
- **验收 ZIP 和 DMG**。`verify_package_contents.py` 接受 `--app`、`--zip` 和 `--dmg`，核对应用载荷和签名。
- **验收运行行为**。`verify_native_architecture.py` 检查原生运行，`verify_plugin_packages.py` 检查轻应用包生命周期，`verify_web_container_update.py` 检查容器更新，`verify_wechat_renderer.py` 检查排版。登录图形会话后运行，可用 `ZBOX_TEST_APP` 指定应用，默认读取 `build/zBox.app`。
- **回归截图与性能**。`verify.py` 使用 Release 构建元数据。`--ui-only` 导出宿主首页截图，完整模式还验证轻应用、截图流程和空闲性能。长截图 Swift 测试会自动生成合成图片。

zbox 的自有代码与文档采用 [MIT 许可证](LICENSE)。第三方组件沿用各自许可，见 [第三方声明](THIRD_PARTY_NOTICES.md)。

## 联系我们

- 微信公众号「AI造物说」
- 微信号 `zhidapro`
- 邮箱 `380558146@qq.com`

![AI造物说微信二维码](assets/img/weixin.jpg)
