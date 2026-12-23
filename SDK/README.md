# zbox 离线 Web 轻应用开发包

开发预览。开发工具运行于 macOS 15 及以上，生成的离线 Web 包可同时面向 macOS 和 Windows x64。两端均需要包含 v3 支持的 app_plugin 构建，Windows 需要 WebView2。早期发行的同版本宿主不具备此功能。开发工具与示例可离线使用，预览需要本机宿主。本文档也提供 [English quick start](#english-quick-start)。

## 快速开始

在独立开发包的目录中运行以下命令。源码仓库使用者可在仓库根目录将 `./zbox` 换为 `./scripts/zbox`。源码命令需要 Swift 和已解析的项目依赖，首次解析可能需要联网。运行 `./scripts/build_web_sdk.sh` 在 `.scratch/zbox-web-sdk` 创建适合当前 Mac 架构的独立开发包。可传入一个尚不存在的目录作为输出位置。独立包保留 `zbox`、`Examples/` 及许可文件，使用时无需源码、Swift 编译器、Python 或 npm。本地生成的开发工具未经发行公证。

```sh
./zbox create my-tool --web
./zbox validate my-tool --target macos --json
./zbox dev my-tool --host /Applications/zBox.app
./zbox pack my-tool --output my-tool.zbox
./zbox inspect my-tool.zbox
./zbox validate my-tool.zbox --target macos --json
./zbox validate my-tool.zbox --target windows-x86_64 --json
shasum -a 256 my-tool.zbox
```

1. 在 `my-tool/manifest.json` 填写自己的 `id`、`name` 和 `publisher.name`，同步修改 `integration.locales`。ID 使用自己控制的反向域名，不能使用 `official.*` 或 `dev.*`。
2. 编辑本地网页，保持 `manifest.json` 在根目录。构建框架项目时只把静态产物复制进目录，使用相对路径和单独的 JS 文件。勿打入源码映射、开发服务器、依赖目录、私钥或环境配置。
3. `validate` 也能检查 ZIP。用 `--host-version x.y.z` 模拟兼容范围，用 `--target macos-arm64` 或 `macos-x86_64` 检查旧版平台。当前仅支持 `--channel local`。校验通过代表归档可被解析，业务和用户交互仍须在宿主中验证。
4. `dev` 仅预览 v3 Web，独立启动指定宿主，进入正常导入确认。每次使用新的临时数据根，退出后清除。修改后退出预览宿主并再次运行命令。请使用合成内容，主动复制会改变系统剪贴板，用户主动导出的文件也会保留。
5. 输出包需在源码目录之外。让用户在「我的轻应用 → 本地导入」选择 `.zbox`，检查来源与权限后手动打开。普通包的作者名为自述，摘要用于核对文件是否一致。每次发布都要递增版本号。不要用同一个 ID 和版本分发不同的字节。

## 一个文件分发到两端

用上述命令打包一次，将生成的原始文件分别导入两台机器。Windows 用 PowerShell 的 `Get-FileHash .\my-tool.zbox -Algorithm SHA256` 对照 Mac 的摘要。无需切换清单、重压缩或注入平台脚本。已发布的单平台包仍按原声明限制导入。需要扩展平台时，作者应先适配 v3 并递增版本。

清单用根级 `minimumHostVersion` 和可选的 `maximumHostVersion` 提供默认范围。`platformVersions` 只允许已声明的平台，指定后替换该平台的完整区间，省略上限表示无上限。以下字段让 Mac 使用默认范围、Windows 使用独立版本号。

```json
{
  "minimumHostVersion": "2.0.5",
  "platforms": ["macos", "windows-x86_64"],
  "platformVersions": {
    "windows-x86_64": { "minimumHostVersion": "1.1.2" }
  }
}
```

资源名在两端均须有效，避免 Windows 保留设备名、尾随空格或句点，引用路径与文件名大小写一致。两端各自保存授权和业务数据。导出文件需先在系统权限中开启授权，再由用户选择保存位置。升级和回退均要求重新授权导出，改变存储目录集合后还需重新授权存储。

## 清单与资源

[文本整理](Examples/text-cleaner/manifest.json)展示纯 JavaScript、主题、语言和主动复制。[本地草稿](Examples/drafts/manifest.json)增加设置、未保存提醒、存储和单文件导出，两者包含 MIT 许可和自有图标。编辑器可在工作区配置中关联 [JSON Schema](manifest-v3.schema.json) 和 [类型声明](toolbox.d.ts)。不要在清单内增加 `$schema` 字段。编译后仅保留实际交付的资源。

- `schemaVersion` 为 3，`hostProtocol` 和 `web.bridgeVersion` 为 1，`runtime` 为 `web`，`platforms` 默认包含 `["macos", "windows-x86_64"]`，只面向一端时仅保留对应平台及其版本范围。版本号三段数字，兼容区间含边界。首次使用 `dataVersion` 取 1，更新保持数据可读，开发预览不执行迁移脚本。
- `capabilities` 可以为空。每项能力均需在 `purposes` 中说明用途，单项最多 200 字符。未知字段、重复键和未开放能力会被拒绝。默认使用窗口入口，省略 `actions` 即有无参 `open`。自定义动作全部要求 UI，禁止开放给外部 Agent。
- `integration.settings` 最多 32 项，支持 `boolean`、`integer`、`text` 和 `enum`。整数要指定 32 位上下限，字符串限 1024 UTF-8 字节，枚举选项为 1–20 个不重复字符串。分组可用 `basic`、`reminders`、`appearance`。值由宿主保存，页面只能读取。中文和英文标题见 `integration.locales.zh-CN` 与 `en`。
- ZIP 最多 128 MiB，展开后 256 MiB，最多 4096 项，清单最多 64 KiB。目录内不允许符号链接、大小写或 Unicode 归一化冲突。图标是两张单帧 PNG，每张 ≤1 MiB、边长 ≤1024 px，推荐 120 × 120。
- 允许 UTF-8 的 HTML、HTM、CSS、JS、MJS、JSON 和 TXT，图片 PNG、JPEG、JPG、GIF、WebP，以及 WOFF、WOFF2 字体。资源按扩展名确定 MIME，图片需与实际类型匹配，最大边长 8192 px、总像素不超过 16,777,216。字体检查文件头和声明长度。脚本使用包内相对路径加载。禁直接联网、远程页面或依赖、内联脚本、Worker、任意文件访问和后台任务。开发期静态检查只能发现部分引用错误，以容器运行时限制为准。

## 页面接口

宿主在打开前注入 `window.toolbox`。不要自行下载 SDK。以下方法返回 Promise，监听方法返回取消订阅函数。授权有可能被撤销，写入失败要保留原稿，拒绝后避免循环重试。

| 接口 | 调用条件和结果 |
| --- | --- |
| `getContext()`、`onContextChanged(fn)` | 读取和监听语言、主题 |
| `capabilities.get()`、`capabilities.onChanged(fn)` | 获取当前允许的能力集合，菜单和按钮据此更新 |
| `lifecycle.onOpen(fn)`、`onResume(fn)`、`onClockChanged(fn)` | 区分新打开、恢复和时钟变化，恢复时不要覆盖现有输入 |
| `lifecycle.setDirty(bool)` | 未保存时传入 true，保存成功或明确放弃后清除。不要给编辑器设置 `web.window.readOnly` |
| `settings.get()`、`settings.onChanged(fn)`、`settings.open()` | 读取声明的键和值。打开设置须用户点击。分别声明 `settings.read` 和 `settings.open` |
| `storage.readText(key)`、`storage.writeText(key,text)` | 声明同名能力和 `web.storageDirectories`。例如 `drafts/current.txt`，缺失返回 null。单项 ≤128 KiB，总量 ≤32 MiB，最多 4096 项 |
| `clipboard.writeText(text)` | 声明同名能力，用户在前台主动点击时调用。不可主动读取剪贴板 |
| `files.saveExport(name,id)` | 声明 `file.export`，用户每次通过系统面板确认。参考 [文本导出封装](Examples/drafts/export-text.js) 分块传输，单次 ≤20 MiB，每块 ≤24 KiB。允许 txt、md、csv、json、tsv、log、png、jpg、jpeg、webp |
| `actions.register(id, handler)` | 注册清单声明的额外动作。参数与结果均为字符串字典，保留默认打开语义 |

## 错误处理和迁移

CLI 失败退出码为 1，`--json` 输出 `error.code`、`field`、`suggestion` 及可用时的 `actual`。页面调用失败时检查异常的 `code`，无法识别时保留输入并提示用户。

| 错误码 | 处理 |
| --- | --- |
| `invalid_manifest`、`unknown_field`、`duplicate_key`、`invalid_setting`、`invalid_action` | 按字段检查类型和默认值，移除重复键或空动作数组 |
| `invalid_resource`、`missing_file`、`invalid_package` | 检查实际归档内相对路径、文件类型及内容 |
| `incompatible_host`、`unsupported_capability` | 对照目标宿主版本，移除阶段 A 未开放的声明 |
| `permission_denied`、`permission_revoked` | 停止相应操作，保留离线编辑，提供手动设置入口 |
| `too_large`、`quota_exceeded` | 缩小数据或提示导出，原草稿仍应可读 |
| `busy`、`timeout`、`cancelled` | 结束等待，允许手动重试，不自动重放写入或导出 |
| `invalid_arguments`、`invalid_filename`、`transfer_failed` | 检查调用参数、文件后缀和分块偏移，丢弃未完成传输 |

从 v2 升级时保存旧包和摘要，保持稳定 ID、入口和存储子目录。补充 v3 字段，移除外部依赖和未开放能力，将内联脚本移到包内 JS，递增应用版本。在隔离环境先验证旧数据、拒绝权限和未保存关闭，再让用户手动导入。普通 v2 打包命令仍可用。旧 `.zhplugin` 只用于导入。

## English quick start

Run the CLI on macOS 15 or newer. The default v3 project targets macOS and Windows x64 with WebView2. Both hosts must be built with offline Web support. The sample uses 2.0.5 as the macOS minimum and overrides the entire version range for windows-x86_64 with a minimum of 1.1.2. Older releases with these numbers lack v3 support.

1. Run `./zbox create my-tool --web` beside the `Examples` folder. Set your own stable reverse-domain ID, display name, translations and self-reported publisher in `manifest.json`. Source checkout users can substitute `./scripts/zbox` from the repository root.
2. Ship static HTML, local CSS and external JS files using relative paths. Keep all dependencies local. Network access, inline scripts, workers and native payloads are unavailable. Use the [manifest schema](manifest-v3.schema.json) in your editor and the [TypeScript declarations](toolbox.d.ts) in your development project.
3. Run `./zbox validate my-tool --json` for diagnostics. Preview with `./zbox dev my-tool --host /Applications/zBox.app`. Confirm the import and open the app manually. The profile is temporary. Quit and run the command again to reload. Use synthetic data since copies and exported files affect the real desktop.
4. Run `./zbox pack my-tool --output my-tool.zbox` and `./zbox inspect my-tool.zbox`. Validate the resulting file with `./zbox validate my-tool.zbox --target windows-x86_64` and `--target macos`. Share that same archive with users who choose **My light apps → Import**. Increment the version for every changed package.
5. The [text cleaner](Examples/text-cleaner/) shows localization and copying. The [draft editor](Examples/drafts/) covers typed settings, private storage, unsaved edits and text export. Each capability needs a matching purpose. Handle denied access without discarding edits. Refer to the examples for the injected `window.toolbox` API.

### Preview release notes

The standalone CLI supports create, validate, dev, pack and inspect for local packages. No registry account or online SDK is needed. V2 authors should preserve the ID and data folders, add the required v3 fields, remove remote dependencies, check compatibility and increase the version. The authoring kit targets the architecture of the build machine. It is a local development build without distribution notarization.
