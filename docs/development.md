# zbox macOS 开发指南

## 从源码构建

1. 安装与本机系统兼容的 Xcode 16 或更新版本，首次打开时完成组件安装。用 `xcodebuild -version`、`swift --version` 和 `python3 --version` 确认 Xcode、Swift 6 工具链和 Python 3.9 或更新版本。运行 Web 测试时另需支持 `node --test` 的 Node.js。[Xcode 系统要求](https://developer.apple.com/xcode/system-requirements)
2. 在完整源码根目录运行构建脚本。SwiftPM 会在首次构建时下载依赖。

   ```sh
   cd /path/to/zbox-mac
   python3 scripts/build.py --configuration debug
   ```

3. 打开 `zBox.xcodeproj`，选择 `zBox` scheme 后按 `⌘ R`。调试启动使用仓库下独立的 `.scratch/zbox-debug-data/`，首次运行会显示欢迎页，重新构建时保留调试数据。可在「发现」或首页搜索「JSON助手」，安装后打开。测试全局快捷键前先退出正在运行的正式版，避免按键被占用。[构建脚本](../scripts/build.py) · [Xcode scheme](../zBox.xcodeproj/xcshareddata/xcschemes/zBox.xcscheme)

   直接打开 `build-debug/zBox.app` 仍使用正式数据目录。命令行启动时可用以下命令指定临时数据目录。

   ```sh
   ZBOX_DEV_DATA="$(mktemp -d)"
   TOOLBOX_DATA_ROOT="$ZBOX_DEV_DATA" "$PWD/build-debug/zBox.app/Contents/MacOS/zbox-host"
   ```

## 第三方 Web 轻应用开发预览

本分支的调试宿主支持离线 v3 Web 包，沿用源码版本 2.0.5。已发行的同版本宿主不支持 v3。调试前先按上节构建并显式传入新宿主路径。以下命令在仓库根目录运行，使用新建的空目录存放示例。

```sh
work="$(mktemp -d)"
./scripts/zbox create "$work/my-tool" --web
./scripts/zbox validate "$work/my-tool" --target macos --json
./scripts/zbox pack "$work/my-tool" --output "$work/my-tool.zbox"
./scripts/zbox validate "$work/my-tool.zbox" --target windows-x86_64 --json
./scripts/zbox dev "$work/my-tool.zbox" --host "$PWD/build-debug/zBox.app"
```

`dev` 用临时数据启动宿主，进入导入预览，不注册全局快捷键。退出该宿主后清除本次数据。需要测试更新和恢复时，请在同一次预览中保存草稿，再从「我的 → 本地导入」选择同 ID、较高版本的新包。新增权限默认关闭，可在「系统权限」开启。恢复上一版保留业务数据，不会重新授予已撤销的权限。测试复制和导出请使用样例内容，系统剪贴板和用户导出的文件不随预览清除。

默认模板同时面向 macOS 和 Windows x64。Windows 使用含 v3 支持的 app_plugin 构建及 WebView2，版本区间独立。两端导入同一份文件，分别用 `shasum -a 256` 与 `Get-FileHash` 核对摘要。详见[双端清单](../SDK/README.md#一个文件分发到两端)。

独立作者运行 `./scripts/build_web_sdk.sh` 可生成适用于本机架构的开发包，默认输出到 `.scratch/zbox-web-sdk`，开发工具不会随宿主预装。详见[开发包说明](../SDK/README.md)与[阶段方案](third-party-light-apps.md)。v1/v2 与旧后缀 `.zhplugin` 保留导入兼容，普通包不能占用 `official.*` 或 `dev.*`。

本地包的安装记录、授权和恢复点保存在数据根的 `local-packages/<id>/<事务 UUID>/`，由注册表中的事务标识确定生效记录。业务数据仍在 `business/<id>/`。卸载默认保留数据，重新安装需要确认归属。没有安装记录的旧包需要用户确认接管。存在损坏或归属不一致时按界面提示修复，勿单独改写注册表。

### 验证导入与官方兼容

先构建调试宿主，再运行以下命令。使用单独的 SwiftPM 测试目录可避免覆盖通用架构的调试产物。

```sh
export ZBOX_TEST_APP="$PWD/build-debug/zBox.app"
swift test --disable-automatic-resolution --scratch-path .build/source-tests
python3 -B scripts/test_web_sdk.py
python3 -B scripts/verify_local_web.py --images .scratch/local-web-images
python3 -B scripts/verify_offline_container.py
python3 -B scripts/verify_plugin_packages.py
python3 -B scripts/verify_market_flow.py
python3 -B scripts/verify_app_catalog.py
```

使用下列命令生成两份双端样包，并用上文的调试宿主直接验收文件、安装摘要、窗口复用、文本整理和草稿写入。把两份原始文件复制到 Windows，运行 Windows 仓库的 `zbox-web-session-tests.exe text-cleaner.zbox drafts.zbox`，核对输出的摘要。

```sh
samples="$(mktemp -d)"
for name in text-cleaner drafts; do
  ./scripts/zbox pack "SDK/Examples/$name" --output "$samples/$name.zbox"
  ./scripts/zbox validate "$samples/$name.zbox" --target windows-x86_64
done
python3 -B scripts/verify_cross_platform_web.py "$samples"
```

旧发行包单独保存。用 `python3 -B scripts/verify_app_catalog.py --previous-market /path/to/2.0.5/build/apps/macos` 对照[冻结清单及摘要](../Tests/IntegrationSupport/official-2.0.5.json)验证旧安装。用 `python3 -B scripts/verify_web_container_update.py --stale-container /path/to/old/zBox.app/Contents/Resources/Components/WebContainer.app` 验证缓存替换。离线脚本使用回环监听器检查指定请求。发布前仍需独立网络观测、其他系统与架构真机、原生系统权限和外部作者验收。

## 宿主数据目录

正式版首次启动使用 `~/Library/Application Support/ZBox/`。升级时，宿主先在同一位置将旧目录 `zBox` 原地改名为 `ZBox`，再读取安装记录、业务数据、偏好和使用统计。若这两个目录都不存在，仍会尝试迁移更早的 `ZhidaToolsPrototype`。在区分大小写的磁盘上，如果 `ZBox` 和 `zBox` 同时存在，宿主使用 `ZBox`，保留另一份目录，不自动合并。

Beta 和指定了 `TOOLBOX_DATA_ROOT` 的实例使用各自的目录，跳过正式版迁移。

轻应用默认将用户文件保存在 `~/ZBox/` 下。视频使用 `video`，截图、GIF 和处理后的图片使用 `image`，录音使用 `audio`，其他导出和备份使用 `file`。手动选择的保存位置优先。正式版仅在新旧路径指向同一个已有输出目录时修正 `zBox` 的大小写。在区分大小写的磁盘上，已有文稿库和截图背景仍可从旧位置读取，两个目录不会自动合并。

## 打包 macOS 安装包

先用 [$zbox-package](../.codex/skills/zbox-package/SKILL.md) 核对版本与签名。宿主和每款轻应用独立定版，官方版本以 [PLUGIN_VERSIONS](../scripts/build.py) 为准。共享资源或依赖变更时，逐项递增所有受影响轻应用的版本。公开过的同一 ID、版本和平台必须保持包内容不变。

官方轻应用使用一对 120 px 的常态和悬停图标，分别写入 `icon.png` 和 `icon-hover.png`。浅色、深色及跟随系统共用这组图标。宿主继续校验旧包的 `appearanceIcons` 路径，并在 IPC 的 `skin` 字段传入 `classic`，让旧包沿用基础蓝色。

宿主和轻应用按 [build.py](../scripts/build.py) 中的 `HOST_GLYPHS`、`LIGHT_APP_GLYPHS` 分别复制 SVG。新增图标时同步更新使用方的列表，尤其要检查动态拼接的名称和设置分组。原生轻应用已有与当前设计一致的 1024 px 原稿时，可将对应名称加入 `ICON_MASTERS`，仅用于系统图标的 512 pt @2x 档。

Release 在签名前使用 [optimize_artwork.py](../scripts/optimize_artwork.py) 无损压缩 PNG 和 `iconutil` 生成的 ICNS 内嵌 PNG，保留所有尺寸。压缩后文件更大时保留原件。[像素校验](../scripts/verify_market_icons.swift) 逐一比较各尺寸的渲染结果，发现差异即停止构建。运行 `python3 -B scripts/test_plugin_icons.py` 可复核打包资源和图标尺寸。

在仓库根目录运行以下命令生成本地验收包。两个输出目录都应为空或尚未创建，保留上次发行的完整目录以供复用和对照。

```sh
env -u ZBOX_SIGNING_IDENTITY -u ZBOX_CATALOG_KEY \
  python3 scripts/build.py --configuration release --allow-ad-hoc --dmg \
  --build-dir .scratch/new-build --dist-dir .scratch/new-dist
(cd .scratch/new-dist && shasum -a 256 -c SHA256SUMS.txt)
```

- **宿主**生成在构建目录的 `zBox.app`，内置基础目录、验签公钥和展示资源。开发用载荷在同级 `Development/Bundled`。ZIP 和 DMG 中均无轻应用包。省略路径参数时沿用 `build/`、`build-debug/` 和 `dist/`。
- **发行目录**包含 Universal ZIP、DMG、`zbox-update.json`、`SHA256SUMS.txt`、发行说明、构建元数据和独立的 `apps/`。标签默认等于宿主版本，带 `v` 时传入 `--release-tag`。使用 [compare_market.py](../scripts/compare_market.py) 的 `--before 旧发行目录 --after 新发行目录` 比较同版本、架构、签名及压缩方式的归档。旧轻应用按相同 ZIP 压缩设置重新计量。
- **本地调试**使用 ad-hoc 签名及临时目录密钥。直接打开构建目录的 `zBox.app`，保留旁边的 `apps/` 供离线安装。单独复制应用或挂载 DMG 不会携带本地市场。此模式仅用于开发验收。
- **正式分发**将 `--allow-ad-hoc` 替换为 `--signing-identity` 和对应的 Developer ID Application 证书名称，另提供目录密钥和序号。宿主与原生轻应用须保持同一开发团队。完成 [Apple 公证](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) 和 Gatekeeper 核验，确保签名、资源、包内容定稿后才计算摘要。若公证流程更改了归档字节，须重新生成签名目录或宿主更新清单及校验文件。

### 用 ad-hoc 宿主连接现有 COS 市场

选用 `--allow-ad-hoc --cos-market` 时，宿主沿用 `zBox.app` 和 Gitee 更新入口，使用正式版[宿主数据目录](#宿主数据目录)。轻应用从 COS 的 `apps/macos/` 下载，旁边的本地 `apps/` 不参与运行。宿主未获 Apple 公证，macOS 可能阻止打开或要求重新授权。Developer ID 构建沿用上面的正式分发流程。

将 `PREVIOUS` 指向已发布的完整发行目录，`PUBLIC_KEY` 指向先前可信宿主的 `Contents/Resources/Market/public.key` 或由对应的目录签名密钥导出的公钥。构建过程只需公钥。脚本核对签名、有效期、全部轻应用版本及包摘要，原样沿用线上目录及序号，避免客户端拒绝较早的线上目录。

```sh
OUT="$(mktemp -d "$PWD/.scratch/cos-XXXXXX")"
env -u ZBOX_SIGNING_IDENTITY python3 scripts/build.py --configuration release \
  --allow-ad-hoc --cos-market --dmg --catalog-public-key "$PUBLIC_KEY" \
  --base-catalog "$PREVIOUS/apps/macos/catalog.json" \
  --build-dir "$OUT/build" --dist-dir "$OUT/dist"
python3 scripts/verify_market.py --host "$OUT/build/zBox.app" --apps "$OUT/dist/apps" --remote all
```

后续单独更新轻应用或续签目录时，用下文的 `--market-only` 命令，将 `--signing-identity "$ZBOX_SIGNING_IDENTITY"` 换为 `--allow-ad-hoc` 并取消环境变量 `ZBOX_SIGNING_IDENTITY`。沿用原目录私钥和上一份完整发行目录，递增发布序号。保持已发布版本的文件不变。仅重打宿主时无需重新上传 COS 对象。

### 用 Release Beta 验收 COS 市场

`--beta-market` 仅适用于显式选择 ad-hoc 的 Release 构建。测试宿主为 `ZBox Beta.app`，使用独立的 `~/Library/Application Support/zBox-Beta/`，保留原 Bundle ID，不迁移旧数据，不检查正式宿主更新，也不生成 `zbox-update.json`。避免与日常版同时运行，以免快捷键冲突。测试包未公证，仅供本机验收。

首次构建时创建独立的测试目录签名密钥，后续更新沿用此密钥。私钥留在本机，不能放进仓库、宿主或 COS。

```sh
KEY="$HOME/.config/zbox/market-beta.key"
mkdir -p "$(dirname "$KEY")" .scratch
test -f "$KEY" || swift scripts/catalog_sign.swift generate "$KEY"
OUT="$(mktemp -d "$PWD/.scratch/beta-XXXXXX")"
env -u ZBOX_SIGNING_IDENTITY python3 scripts/build.py --configuration release \
  --allow-ad-hoc --beta-market --catalog-key "$KEY" --dmg \
  --build-dir "$OUT/build" --dist-dir "$OUT/dist"
HOST="$OUT/build/ZBox Beta.app"
MARKET="$OUT/dist/apps/beta"
```

再次构建时追加 `--base-catalog` 指向上次已发布的测试目录，复用未改版的包和截图。仅更新轻应用可使用 `--market-only`，去掉 `--dmg` 和 `--dist-dir`，改用新构建目录下的 `apps/beta/` 和原测试宿主。

1. 先上传 `$MARKET/macos/packages/` 和 `$MARKET/assets/screenshots/` 到同名的 `apps/beta/` 子路径，安装包和截图的缓存策略不限。运行 `python3 scripts/verify_market.py --host "$HOST" --apps "$MARKET" --remote packages` 回读核对。
2. 再上传 `$MARKET/macos/catalog.json` 到 `apps/beta/macos/catalog.json`，使用 `Cache-Control: max-age=60`。将核验命令改为 `--remote all`，检查包含目录在内的全部文件。
3. 在图形会话运行 `ZBOX_TEST_APP="$HOST" python3 scripts/verify_market_flow.py --beta-catalog "$MARKET/macos/catalog.json"`。可追加 `--legacy-app /path/to/1.1.2/zBox.app` 验证旧版升级。验收使用临时数据目录，不复制本地市场。线上修订版高于内置版本时，还会核对宿主实际缓存的目录。

## 发布与撤回轻应用

1. **管理密钥**。首次配置时在受控环境运行 `swift scripts/catalog_sign.swift generate /安全目录/catalog.key`。妥善备份原始 32 字节 Ed25519 私钥。构建时通过 `--catalog-key` 或 `ZBOX_CATALOG_KEY` 指向同一文件，将私钥保存在仓库和产物目录之外。客户端只包含公钥。签名目录默认有效 90 天，到期前需用更高的 `--catalog-serial` 续签。省略序号时采用当前 Unix 秒数。
2. **生成候选目录**。首次宿主构建产出全部 25 个包。后续发行添加 `--base-catalog 上次发行目录/apps/macos/catalog.json`，校验旧目录签名并复用未改版的原包和截图。只发轻应用时，在已配置签名环境的终端运行下例。输出在 `.scratch/market-next/apps/`。

   ```sh
   python3 scripts/build.py --configuration release --market-only \
     --build-dir .scratch/market-next --base-catalog "$PREVIOUS/apps/macos/catalog.json" \
     --signing-identity "$ZBOX_SIGNING_IDENTITY" --catalog-key "$ZBOX_CATALOG_KEY" \
     --catalog-serial "$NEXT_SERIAL"
   python3 scripts/verify_market.py --apps .scratch/market-next/apps --host "$ZBOX_APP"
   ```

3. **先发布版本化对象**。取得发布授权后，仅上传新增的 `apps/macos/packages/<id>/<version>.zbox` 和 `apps/assets/screenshots/<id>/<version>.jpeg` 到 [方案约定的 COS 路径](../zbox轻应用市场升级.md#腾讯云-cos-目录与权限)。保留旧对象，禁止覆盖同一版本。仅开放匿名读取，限制列举、写入和删除权限。安装包和截图可使用任意缓存策略，也可省略 `Cache-Control`。上一步的核验命令加 `--remote packages`，通过 HTTPS 匿名读取，检查内容、签名和 Gatekeeper。
4. **最后发布签名目录**。确认候选包可安装后上传 `apps/macos/catalog.json`，设置 `Cache-Control: max-age=60`。核验命令改用 `--remote all`，确认线上目录和本地签名文件一致。在「发现」和「我的」核对版本、大小和兼容性。以上脚本均不会上传对象。
5. **撤回异常版本**。用 [reissue_market.py](../scripts/reissue_market.py) 选择已验证的旧版，保持其他条目不变。生成更高序号的目录后，重复核验和发布步骤。需要撤回多款时重复 `--replace`。已安装用户保留当前版本，后续通过更高版本的修复包更新。

   ```sh
   python3 scripts/reissue_market.py --base-catalog "$CURRENT/apps/macos/catalog.json" \
     --fallback-catalog "$PREVIOUS/apps/macos/catalog.json" --replace official.screenshot \
     --catalog-key "$ZBOX_CATALOG_KEY" --catalog-serial "$NEXT_SERIAL" \
     --build-dir .scratch/market-restored
   ```

## 目录与常用脚本

| 位置 | 作用 |
| --- | --- |
| [Package.swift](../Package.swift) · [Package.resolved](../Package.resolved) · [zBox.xcodeproj](../zBox.xcodeproj) | SwiftPM 目标、锁定依赖与 Xcode 构建入口。 |
| [Sources/ZboxHost](../Sources/ZboxHost) | `Entry.swift` 启动宿主，`HostWindow.swift` 实现界面，`HostTools.swift` 登记轻应用，`Runtime.swift` 管理生命周期。 |
| [Sources](../Sources) | 原生轻应用及共享模块。`ToolboxCore` 定义协议，`ToolboxUI` 提供界面组件，`PluginPackages` 校验轻应用包，`AppUpdates` 和 `ZBoxUpdater` 处理宿主更新。 |
| [WebTools](../WebTools) · [Sources/WebContainer](../Sources/WebContainer) | 八款 Web 轻应用、共享外观和 WKWebView 桥接。 |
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

- **改动后重建或打包**。`build.py` 组装宿主，`package_plugin.py` 为普通轻应用生成 `.zbox`，旧 `.zhplugin` 仅兼容本地导入。仅在双架构二进制已用当前源码编译时用 `build.py --skip-build`。
- **验收 ZIP 和 DMG**。`verify_package_contents.py` 接受 `--app`、`--zip` 和 `--dmg`，核对零预装、目录签名、包摘要、原生签名和图标像素。
- **验收轻应用市场**。在图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_market_flow.py`，可加 `--images .scratch/market-views` 保存界面。传入 `--legacy-app /path/to/1.1.2/zBox.app` 可额外验证完整旧版 24 款的离线升级、排序、快捷键和数据保留。脚本复制 ad-hoc 宿主及同级 `apps/` 到临时目录，使用隔离数据检查首启、跳过、空首页搜索、卸载重装、局部下载失败、保留停用状态、批量和独立更新、25 款安装及离线重启。不会写入线上目录。体积对比见[本地验收记录](market-validation.md)。正式发布前另按[真机验收清单](../zbox轻应用市场升级.md#6-实施顺序与验收)复核系统授权。
- **验收运行行为**。`verify_native_architecture.py` 检查原生运行，`verify_plugin_packages.py` 检查轻应用包生命周期，`verify_web_container_update.py` 检查容器更新，`verify_wechat_renderer.py` 检查排版。登录图形会话后运行，可用 `ZBOX_TEST_APP` 指定应用，默认读取 `build/zBox.app`。
- **回归全部轻应用入口**。在图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_app_catalog.py`。脚本在临时目录安装 25 款轻应用，检查中英文设置分组、停用后的入口和快捷键，以及 8 款 Web 轻应用的鼠标与回车启动、窗口复用和业务操作。追加 `--live-translation` 可向翻译服务发送示例文本 `Hello world`。
- **测量轻应用性能**。运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/benchmark_light_apps.py --rounds 3 --web`，在临时配置中测量设置页、首次与重复调用、进程空闲占用和 WebKit 交互。参见[各轻应用实测结果与复测方法](light-app-performance.md)。
- **回归原生工具**。运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_native_tools.py`，检查录音、录屏选区、习惯提醒、输入法、快捷回复、备忘录导出和剪贴板。脚本使用独立剪贴板和合成备忘录，不开启音视频采集。传入 `--only recording` 可单测录屏。传入 `--notes-fixture 新目录` 只生成示例库，供 Swift 测试使用。区分大小写的数据目录迁移测试可用 `ZBOX_CASE_SENSITIVE_TMP` 指向区分大小写卷中的可写目录。
- **回归 Unix时间戳**。在图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_timestamp.py`。脚本使用临时配置，检查首页入口、窗口复用、时区和单位设置、夏令时回拨、批量换向、停用升级和独立包导入。单独验证时间转换可运行 `node --test Tests/timestamp.test.cjs`。
- **回归电脑信息**。在图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_computer_info.py`。脚本使用临时数据、合成配置和独立剪贴板，检查首页点击和回车、窗口复用、敏感字段隐藏、摘要脱敏、断网和读取失败重试、语言与外观切换、停用、升级、重装和独立包导入。追加 `--screenshots 目录` 可导出示例界面。真机核对可在「关于本机」和系统设置的「网络」中对照芯片、内存和本机 IP。
- **回归网络助手**。在图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_network_assistant.py`。脚本使用临时配置和合成响应，检查首页和快捷键、取消、本机 IP 与断网显示、IPv4 和 IPv6 分流、报告脱敏、外观切换与停用升级。可加 `--screenshots 目录` 导出界面。实测时，对照 macOS 的 Wi-Fi 或以太网详情核对本机地址、子网掩码和网关。这些信息只在本机读取。目标网站可见出口 IP，公网归属地由 IP.SB 查询。仅返回 HTTPS 耗时的网站不参与出口分组。
- **回归提示词库**。运行 `swift test --scratch-path .build/source-tests --filter PromptLibrary`。在图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_prompt_library.py`，可加 `--screenshots 目录` 导出界面。脚本使用临时配置、示例提示词和独立剪贴板，检查首页入口、窗口复用、组合筛选、变量复制、市场收藏表单、未保存提醒、语言和深浅外观切换、停用、升级与重装。提示词保存在 `business/official.prompt-library/library.json`，可在设置中导出 JSON。临时填写的变量值只留在内存中。市场页使用本地图标，点击访问才会打开默认浏览器，收藏时手动粘贴正文。
- **回归热点新闻**。离线用例运行 `swift test --scratch-path .build/source-tests --filter HotNews`。联网验收在图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_hot_news.py`，使用临时配置访问[全部 11 个渠道](../THIRD_PARTY_NOTICES.md#trending-news)，其中新浪新闻和 Hacker News 默认关闭。检查首页、窗口复用、每个渠道前 10 条、GitHub 简介、X 热议帖的语言、时效、回复数排序、作者搜索和原帖链接、拖动排序及重置、搜索、缓存清除、停用升级和重装。外部接口不可用时会报告对应渠道。榜单存放在 `business/official.hot-news/boards`，X 仅在窗口中显示。
- **回归应用快切**。在已授予辅助功能权限的图形会话运行 `ZBOX_TEST_APP="$PWD/build-debug/zBox.app" python3 scripts/verify_app_switch.py`。脚本使用临时配置和测试窗口，逐次触发全局快捷键，检查窗口置前、恢复、原屏位置和切走后停止重试。接入多台显示器时，还会测试跨屏恢复，以及按一次快捷键后同一应用的两个窗口能否在各自屏幕置前并保留最近窗口的键盘焦点。
- **回归截图与性能**。`verify.py` 使用 Release 构建元数据。`--ui-only` 导出宿主首页截图，完整模式还验证轻应用、截图流程和空闲性能。长截图 Swift 测试会自动生成合成图片。
