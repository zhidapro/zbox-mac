# zbox macOS 开发指南

## 从源码构建

1. 安装与本机系统兼容的 Xcode 16 或更新版本，首次打开时完成组件安装。用 `xcodebuild -version`、`swift --version` 和 `python3 --version` 确认 Xcode、Swift 6 工具链和 Python 3.9 或更新版本。运行 Web 测试时另需支持 `node --test` 的 Node.js。[Xcode 系统要求](https://developer.apple.com/xcode/system-requirements)
2. 在完整源码根目录运行构建脚本。SwiftPM 会在首次构建时下载依赖。

   ```sh
   cd /path/to/zbox-mac
   python3 scripts/build.py --configuration debug
   ```

3. 用 `open build-debug/zBox.app` 打开产物，试用首页的 JSON助手。已有 zbox 数据时，先退出当前实例，再用以下命令隔离调试数据。也可打开 `zBox.xcodeproj`，选择 `zBox` scheme 后按 `⌘ R`。[构建脚本](../scripts/build.py) · [Xcode scheme](../zBox.xcodeproj/xcshareddata/xcschemes/zBox.xcscheme)

   ```sh
   ZBOX_DEV_DATA="$(mktemp -d)"
   TOOLBOX_DATA_ROOT="$ZBOX_DEV_DATA" "$PWD/build-debug/zBox.app/Contents/MacOS/zbox-host"
   ```

## 打包 macOS 安装包

用 `$zbox-package` 核对版本、签名和归档。先备份需要保留的旧产物，再在空的 `dist/` 下生成本地验收包。

```sh
env -u ZBOX_SIGNING_IDENTITY python3 scripts/build.py --configuration release --allow-ad-hoc --dmg
(cd dist && shasum -a 256 -c SHA256SUMS.txt)
```

应用生成在 `build/zBox.app`。`dist/` 包含 Universal ZIP、DMG、`zbox-update.json`、校验文件、发行说明和构建诊断信息。正式分发用 `--signing-identity` 指定 Developer ID Application 证书，完成 Apple 公证后，以最终 ZIP 和 DMG 更新校验文件，并确认清单里的 ZIP 地址、字节数和摘要。发行标签默认等于宿主版本，带 `v` 时传入 `--release-tag`。[打包 Skill](../.codex/skills/zbox-package/SKILL.md) · [Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)

## 目录与常用脚本

| 位置 | 作用 |
| --- | --- |
| [Package.swift](../Package.swift) · [Package.resolved](../Package.resolved) · [zBox.xcodeproj](../zBox.xcodeproj) | SwiftPM 目标、锁定依赖与 Xcode 构建入口。 |
| [Sources/ZboxHost](../Sources/ZboxHost) | `Entry.swift` 启动宿主，`HostWindow.swift` 实现界面，`HostTools.swift` 登记轻应用，`Runtime.swift` 管理生命周期。 |
| [Sources](../Sources) | 原生轻应用及共享模块。`ToolboxCore` 定义协议，`ToolboxUI` 提供界面组件，`PluginPackages` 校验轻应用包，`AppUpdates` 和 `ZBoxUpdater` 处理宿主更新。 |
| [WebTools](../WebTools) · [Sources/WebContainer](../Sources/WebContainer) | 七款 Web 轻应用、共享外观和 WKWebView 桥接。 |
| [assets](../assets) · [licenses](../licenses) | 品牌、轻应用图标及第三方许可。 |
| [Tests](../Tests) | Swift 与 Web 测试及合成素材。原生测试探针随构建放入应用旁的 `Development/`，Web 探针由集成测试准备。 |
| [scripts](../scripts) · [.codex/skills](../.codex/skills) | 构建、打包、验收工具和项目 Skill。 |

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
- **回归应用快切**。在已授予辅助功能权限的图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_app_switch.py`。脚本使用临时配置和测试窗口，逐次触发全局快捷键，检查窗口置前、恢复、原屏位置和切走后停止重试。接入多台显示器时，还会测试跨屏恢复，以及按一次快捷键后同一应用的两个窗口能否在各自屏幕置前并保留最近窗口的键盘焦点。
- **回归截图与性能**。`verify.py` 使用 Release 构建元数据。`--ui-only` 导出宿主首页截图，完整模式还验证轻应用、截图流程和空闲性能。长截图 Swift 测试会自动生成合成图片。
