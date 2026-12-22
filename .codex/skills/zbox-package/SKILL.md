---
name: zbox-package
description: 在 zbox-mac 仓库打包独立轻应用 .zbox，或生成并核对 macOS 宿主 Universal ZIP、DMG、更新清单和校验文件。正式在线市场打包时自动检查并同步腾讯云 COS 上的官方轻应用包、截图和签名目录。
---

# zbox macOS 打包

## 默认签名与在线市场

- 宿主打包、重打包和重试默认沿用 1.1.2 的 ad-hoc 签名和 Hardened Runtime，使用 `--allow-ad-hoc --cos-market`。保留原 Bundle ID、数据目录和 Gitee 宿主更新入口。此签名未经 Apple 公证，升级后可能需要重新授权。
- 官方轻应用从[腾讯云 COS 签名目录](https://zbox-1311786908.cos.ap-guangzhou.myqcloud.com/apps/macos/catalog.json)在线安装和更新。用户安装宿主后无需在应用旁放置 `apps/`。保留 `dist/apps/` 供核验和后续发行，不将它加入宿主 ZIP、DMG 或 Gitee 附件。
- 迁移到新桶时沿用了序号 `1797919908` 的签名目录。宿主和发布脚本在验签后将该序号及更早目录中的旧桶地址映射到新桶。复用目录时保留签名原文，下一次签发目录时使用新桶地址和更高序号。所有对象均从新桶核验。
- 打包、重打或重试正式在线宿主，以及单独发行官方轻应用到正式市场时，按用户要求自动执行「读取 COS 基线」和「同步正式 COS 市场」，无需逐次询问。即使只改宿主也核查全部对象。一致时不写入。同步范围限于本次发行的新版或缺失包、对应截图和签名目录，不包括发布宿主附件、修改桶权限、删除旧文件或撤回版本。
- 普通本地导入包、Debug、本地市场、Beta 和仅核对产物不触发正式市场写入。用户明确要求只打本地包或不上传时遵从本次要求，说明未同步的影响。不要把未通过线上核验的产物标为可在线交付。
- 仅在用户明确指定时切换到本地市场、Beta 或 Developer ID 签名。缺少本地发行目录时，用独立取得的可信公钥验证 COS 目录，再按目录从 COS 补齐包和截图，核对包摘要。无法验签时说明缺少的输入，禁止静默改用临时密钥或本地市场。[COS 构建说明](../../../docs/development.md#用-ad-hoc-宿主连接现有-cos-市场)

## 打包时跳过测试

独立轻应用和宿主安装包在打包、重打包及重试时一律跳过源码测试、导入与运行验收、升级测试和其他回归测试。仅在用户明确请求测试时单独执行。打包流程仍须核对产物的清单、版本、归档内容、签名和校验和，按下文对应步骤执行。

## 打包前核对轻应用版本

- 宿主和变更的轻应用用当前源码构建，已发布的同版本官方包原样复用。打包前按轻应用 ID 逐项核对版本，对照同 ID 最新已交付包的 `manifest.json`。独立包以载荷根目录的 `manifest.json` 为版本来源，官方轻应用以 `scripts/build.py` 的 `PLUGIN_VERSIONS` 为准。[构建脚本](../../../scripts/build.py)
- 打包时直接落实版本更新。按 `x.y.z` 数值比较版本，源码落后于已交付包时先同步最新版源码。业务代码、界面、资源、依赖或清单行为有改动时，产物版本必须高于同 ID 最新已交付版本。检查共享组件的所有使用方，沿用已经为本轮改动递增的版本，重试沿用同一版本。[开发约定](../../../AGENTS.md)
- 宿主零预装。官方轻应用在独立目录中发布，用户明确选择后才安装或更新。升级宿主时保留原有安装、启停状态和业务数据。[宿主升级逻辑](../../../Sources/ZboxHost/Runtime.swift)

## 打包前清空 dist

1. 每次打包、重打包和重试前，确认当前目录是包含 `Package.swift` 和 `scripts/build.py` 的仓库根目录，并核对工作区改动。只清理该仓库的 `dist/`，不得跟随符号链接清理其他目录。
2. 先核对上一实际交付包。若 `dist/` 非空，将整个目录移到 `dist/` 外的独立备份位置，保留旧归档、清单、`apps/` 和验签公钥。需要复用的载荷、`--base-catalog` 和公钥路径随之调整。重试沿用原交付基准和已定版本，不能把失败产物当作上一版。
3. 若 `dist/` 不存在则创建。确认目录为空，包括隐藏文件和旧子目录，才开始构建。同一批产物只在整批开始前清理一次。构建中间文件和日志放在 `dist/` 外。
4. 最终产物直接放在仓库根目录的 `dist/` 下，不按版本、渠道或时间再建一层目录。保留官方轻应用的 `dist/apps/` 内部结构。核验和交付均以 `dist/` 中的实际文件为准。

## 打包普通轻应用

1. 普通导入保留旧 `.zhplugin` 兼容性，禁止使用 `official.*` 和 `dev.*`。找到目标轻应用的载荷目录。包的根目录需要包含 `manifest.json` 及其中声明的入口和图标文件。
2. 在仓库根目录运行 `python3 scripts/package_plugin.py <载荷目录> --output dist/<轻应用名>.zbox`。将输出放在载荷目录之外，由脚本校验清单和载荷。
3. 确认打包脚本输出的 ID 和版本与本次选定的版本一致，再给出 `.zbox` 文件路径和版本。[轻应用打包脚本](../../../scripts/package_plugin.py)

## 读取 COS 基线

每次正式打包在选择 `--base-catalog` 前执行。用可信旧宿主或外部目录签名密钥导出的公钥设置 `PUBLIC_KEY`。将 `LAST_CATALOG` 指向上次实际交付的签名目录文件，若宿主和独立发行各有一份，取验签后序号更高者。只有此前从未交付过签名目录时才省略 `--previous`。在仓库根目录运行[市场检查脚本](scripts/cos_market.py)，保留本次工作目录直到交付。脚本匿名读取 COS 并暂存文件，由执行技能的代理负责上传。

```sh
COS_TOOL="$PWD/.codex/skills/zbox-package/scripts/cos_market.py"
mkdir -p "$PWD/.scratch" &&
  COS_WORK="$(mktemp -d "$PWD/.scratch/cos-market.XXXXXXXX")" &&
  python3 "$COS_TOOL" snapshot --work "$COS_WORK" --public-key "$PUBLIC_KEY" --previous "$LAST_CATALOG"
```

若终端的本机代理拒绝连接且允许直连，给本次读取和核验命令临时加上 `NO_PROXY="${NO_PROXY:+$NO_PROXY,}zbox-1311786908.cos.ap-guangzhou.myqcloud.com"` 再试。保持 HTTPS 证书校验，不改系统代理。

1. 对照 `$COS_WORK/baseline.json`、上一实际交付宿主内置目录、发行备份和 `PLUGIN_VERSIONS`。核对签名、序号、有效期和逐项版本。线上比本地新时先同步本地基线。禁止覆盖较新目录或同序号不同内容，禁止用更低版本重新签发。宿主会拒绝序号回退，即使两份目录都能通过验签。
2. 已交付或同轮中断的有效候选目录领先线上且符合本次发行时，优先复用其原始签名和文件，继续同步，即使仅续签且所有轻应用版本相同。否则，线上目录未落后、有效且符合本轮时，复用与线上逐字节一致的完整发行目录。缺少本地文件时仅按已验签的正式 COS 路径补齐并核对包摘要。修复线上缺失对象时使用经核验的原文件。
3. 轻应用、目录内容有变化或需要续签时，按下节生成新目录，序号须高于所有可信基线。过期目录仅供比对或复用原包。目录读取失败、验签失败、发布时间异常或找不到可信来源时，停止发布并报告原因。

## 打包官方轻应用

- 通过 [官方构建流程](../../../docs/development.md#发布与撤回轻应用) 生成 `dist/apps/macos/packages/<id>/<version>.zbox`、截图和签名目录。只更新轻应用时用 `--market-only --build-dir <dist 外的空目录>`，构建成功后将构建目录中的 `apps/` 整体复制到 `dist/apps/`。后续发行通过 `--base-catalog <已核验的完整发行目录>/apps/macos/catalog.json` 复用同版本的包，禁止覆盖已发布的版本化对象。
- 新增、更新轻应用或续签目录时，取消 `ZBOX_SIGNING_IDENTITY`，使用 `--configuration release --allow-ad-hoc --market-only`。原生轻应用与宿主保持相同签名方式。用 `--catalog-key` 指向现有 COS 目录对应的外部 Ed25519 私钥，递增 `--catalog-serial`。此流程不传 `--cos-market` 或 `--dmg`。私钥不得放入仓库、产物或 COS。
- 单独发行时先读取 COS 基线，用与正式市场同签名方式的可信宿主设置 `ZBOX_APP`，在 `dist/apps/` 就绪后执行「同步正式 COS 市场」。此时给检查脚本的 `plan` 和 `ready` 都追加 `--market-only`，允许参考宿主的内置目录较旧。与宿主一起打包时只生成一次候选目录，等宿主归档核验通过后一起同步，检查脚本不加该参数。用户另行要求撤回时，按[撤回流程](../../../docs/development.md#发布与撤回轻应用)处理。

## 打包宿主安装包

1. 从包含 `Package.swift` 和 `scripts/build.py` 的源码根目录执行。使用 Git 检出时先核对工作区改动。[开发约定](../../../AGENTS.md) · [构建环境](../../../docs/development.md#从源码构建) · [打包与正式签名](../../../docs/development.md#打包-macos-安装包)
2. 比较上一实际交付包、当前构建脚本及本轮改动，再确定宿主版本，并按上节核对全部官方轻应用版本。保留之前的完整发行目录与验签公钥。本地验证沿用当前宿主版本，新包交付按项目版本约定执行。一次打包内的重试沿用已定版本。
3. 宿主安装包的文件名统一为 `zbox-<版本>-macos-universal.zip` 和 `zbox-<版本>-macos-universal.dmg`，前缀固定为全小写 `zbox`。`zbox-update.json` 的下载地址和 `SHA256SUMS.txt` 的归档条目须使用完全一致的文件名。记录宿主版本和精确发行标签，默认使用无前缀标签，也接受 `v` 前缀。需要指定标签时用 `--release-tag`。
4. 按「打包前清空 dist」准备发行目录。每次构建使用新的空构建目录，所有宿主打包命令均显式指定 `--build-dir "$ZBOX_BUILD" --dist-dir "$PWD/dist"`。ZIP、DMG、`zbox-update.json`、`SHA256SUMS.txt`、`release-notes.md`、`build-metadata.json` 和 `apps/` 直接位于 `dist/` 下。记录 `ZBOX_BUILD` 的实际路径供后续核验。
5. 正式在线宿主先执行「读取 COS 基线」，准备以下两个输入，再按默认配置运行[构建脚本](../../../scripts/build.py)。

   - `PREVIOUS` 指向 `dist/` 外选定的完整发行目录，包含 `apps/macos/catalog.json`、`apps/macos/packages/` 和 `apps/assets/screenshots/`。若本轮有候选目录，将 `PREVIOUS` 指向候选目录并保持 `dist/` 为空。核对目录签名、有效期和所有 ID、版本与 `PLUGIN_VERSIONS` 的一致性。
   - `PUBLIC_KEY` 指向可信 COS 宿主的 `Contents/Resources/Market/public.key`，也可从对应的目录私钥导出公钥。宿主打包只读公钥，原样复用签名目录和序号，不传 `--catalog-key` 或 `--catalog-serial`。

   ```sh
   test -s "$PREVIOUS/apps/macos/catalog.json" && test -s "$PUBLIC_KEY" &&
     mkdir -p "$PWD/.scratch" &&
     ZBOX_BUILD="$(mktemp -d "$PWD/.scratch/zbox-build.XXXXXXXX")" &&
     env -u ZBOX_SIGNING_IDENTITY -u ZBOX_CATALOG_KEY python3 scripts/build.py \
       --configuration release --allow-ad-hoc --cos-market --dmg \
       --base-catalog "$PREVIOUS/apps/macos/catalog.json" --catalog-public-key "$PUBLIC_KEY" \
       --build-dir "$ZBOX_BUILD" --dist-dir "$PWD/dist"
   ```

6. 从源码根目录执行下面的命令，按目录中的实际拼写确认两个归档名的大小写，再核对 ZIP、DMG 与应用的内容和签名。将校验脚本输出的 `pluginVersions` 与本次选定的全部官方轻应用版本逐项比对。确认更新清单的版本、平台、下载地址中的发行标签和 ZIP 文件名、ZIP 大小及 SHA-256 与最终产物一致。[归档校验脚本](../../../scripts/verify_package_contents.py)

   ```sh
   ZBOX_APP="$ZBOX_BUILD/zBox.app"
   ZBOX_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ZBOX_APP/Contents/Info.plist")" &&
     ZBOX_ARCHIVE="zbox-${ZBOX_VERSION}-macos-universal" &&
     test -n "$(find dist -maxdepth 1 -type f -name "${ZBOX_ARCHIVE}.zip")" &&
     test -n "$(find dist -maxdepth 1 -type f -name "${ZBOX_ARCHIVE}.dmg")" &&
     python3 scripts/verify_package_contents.py \
       --app "$ZBOX_APP" \
       --zip "dist/${ZBOX_ARCHIVE}.zip" \
       --dmg "dist/${ZBOX_ARCHIVE}.dmg" &&
     (cd dist && shasum -a 256 -c SHA256SUMS.txt)
   ```

7. 默认构建须确认 `codesign` 显示 `Signature=adhoc` 和 `runtime`，`build-metadata.json` 中 `market.channel` 为 `cos`，宿主仅启用 `ZBoxCOSMarket`，未启用 `ZBoxLocalMarket` 或 `ZBoxBetaMarket`。正式在线宿主在交付前执行「同步正式 COS 市场」。`--cos-market` 只复制指定的签名目录，不会自动访问 COS。
8. 给出 ZIP、DMG、轻应用目录、更新清单、校验文件和发行说明的本地位置，说明版本、标签、签名、公证、市场渠道及实际验证状态。报告同步前后目录序号、上传的包和截图数量、最终核验结果及任何阻塞项。

## 同步正式 COS 市场

只操作广州桶 `zbox-1311786908` 的 `apps/macos/` 和 `apps/assets/screenshots/`。使用已配置的 COS 上传工具，或直接操作本机已登录的 COSBrowser。不要提取登录凭据或上传私钥。根据下列命令返回的 `action` 自动完成相应上传和核验，不能停在生成清单或暂存文件这一步。

```sh
python3 "$COS_TOOL" plan --work "$COS_WORK" --apps dist/apps --host "$ZBOX_APP"
```

1. **`upload_objects`**。仅上传脚本列出的 404 对象。核对 `folder` 内文件恰好是 `objects` 列表，只有 `apps/macos/packages/<id>/<version>.zbox` 和 `apps/assets/screenshots/<id>/<version>.jpeg`。在 COSBrowser 的桶根目录上传这一个增量 `apps` 文件夹，选择同名跳过、继承权限。安装包和截图的缓存策略不限，可省略 `Cache-Control`。禁止整目录上传 `dist/apps`，保留旧版本。等传输完成后执行第 2 步。
2. **`check_packages` 或上传完对象**。运行下列命令，内部执行与 `verify_market.py --remote packages` 相同的全量包和截图回读，检查签名、发布者、版本和文件内容。最后重读线上目录，检查是否有并发变更。

   ```sh
   python3 "$COS_TOOL" ready --work "$COS_WORK" --apps dist/apps --host "$ZBOX_APP"
   ```

3. **仅当 `ready` 返回 `upload_catalog`**，核对本地 SHA-256 与输出的 `catalogSHA256` 一致，立即将 `dist/apps/macos/catalog.json` 原样上传至 `apps/macos/catalog.json`，只覆盖这一个对象，设置 `Cache-Control: max-age=60`。工具支持条件写入时使用 `liveETag`。使用 COSBrowser 时避免并行发布。若中途停顿或连接中断，重跑 `ready`。
4. **`verify_all` 或上传完目录**。无需再写入。执行下列命令，确认所有线上对象与本轮产物逐字节一致。宿主打包还须确认新宿主的 `Contents/Resources/Market/catalog.json` 与 `dist/apps/macos/catalog.json` 一致。两项通过后才能交付在线宿主。

   ```sh
   python3 scripts/verify_market.py --apps dist/apps --host "$ZBOX_APP" --remote all
   ```

任何步骤失败都不能跳到发布目录或宣称同步完成。403、网络超时、重定向和签名目录缓存头异常均不能视为缺失。遇到同路径内容冲突、并发变更或版本回退，停止写入，核对来源。网络或登录恢复后重跑检查，只补缺失项。若发布后读到旧缓存，等一个目录缓存周期再复核一次，不重复覆盖。未解决时保留候选产物，指出失败路径和未完成步骤。不要放宽客户端验签和防回退校验。
