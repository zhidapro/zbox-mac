---
name: zbox-package
description: 在 zbox-mac 仓库打包独立轻应用 .zhplugin，或生成和核对 macOS 宿主 Universal ZIP、DMG、更新清单和校验文件。
---

# zbox macOS 打包

## 打包时跳过测试

独立轻应用和宿主安装包在打包、重打包及重试时一律跳过源码测试、导入与运行验收、升级测试和其他回归测试。仅在用户明确请求测试时单独执行。打包流程仍须核对产物的清单、版本、归档内容、签名和校验和，按下文对应步骤执行。

## 打包前核对轻应用版本

- 独立 `.zhplugin` 和宿主安装包都用当前源码构建。打包前按轻应用 ID 逐项核对版本，对照同 ID 最新已交付包的 `manifest.json`。独立包以载荷根目录的 `manifest.json` 为版本来源，宿主内置轻应用以 `scripts/build.py` 的 `PLUGIN_VERSIONS` 为准。[构建脚本](../../../scripts/build.py)
- 打包时直接落实版本更新。按 `x.y.z` 数值比较版本，源码落后于已交付包时先同步最新版源码。业务代码、界面、资源、依赖或清单行为有改动时，产物版本必须高于同 ID 最新已交付版本。检查共享组件的所有使用方，沿用已经为本轮改动递增的版本，重试沿用同一版本。[开发约定](../../../AGENTS.md)
- zbox 启动时会自动用随宿主打包的更高版本升级已安装的内置轻应用，并保留启停状态与业务数据。用户安装或更新宿主后，启动 zbox 即可使用新版轻应用，无需手动点击「更新轻应用」。[宿主升级逻辑](../../../Sources/ZboxHost/Runtime.swift)

## 打包独立轻应用

1. 找到目标轻应用的载荷目录。包的根目录需要包含 `manifest.json` 及其中声明的入口和图标文件。
2. 在仓库根目录运行 `python3 scripts/package_plugin.py <载荷目录> --output <输出目录>/<轻应用名>.zhplugin`。将输出放在载荷目录之外，由脚本校验清单和载荷。
3. 确认打包脚本输出的 ID 和版本与本次选定的版本一致，再给出 `.zhplugin` 文件路径和版本。[轻应用打包脚本](../../../scripts/package_plugin.py)

## 打包宿主安装包

1. 从包含 `Package.swift` 和 `scripts/build.py` 的源码根目录执行。使用 Git 检出时先核对工作区改动。[开发约定](../../../AGENTS.md) · [构建环境](../../../docs/development.md#从源码构建) · [打包与正式签名](../../../docs/development.md#打包-macos-安装包)
2. 比较上一实际交付包、当前构建脚本及本轮改动，再确定宿主版本，并按上节核对全部内置轻应用版本。将需保留的旧包及清单备份到 `dist` 之外。本地验证沿用当前宿主版本，新包交付按项目版本约定执行。一次打包内的重试沿用已定版本。
3. 宿主安装包的文件名统一为 `zbox-<版本>-macos-universal.zip` 和 `zbox-<版本>-macos-universal.dmg`，前缀固定为全小写 `zbox`。`zbox-update.json` 的下载地址和 `SHA256SUMS.txt` 的归档条目须使用完全一致的文件名。记录宿主版本和精确发行标签，默认使用无前缀标签，也接受 `v` 前缀。按本地验证或分发目的选用签名。
4. 每次打包或重试前，确认清理目标是当前检出的 `dist`。清空其中的旧归档、清单、校验文件、隐藏文件和其他残留内容，确认目录为空后再开始构建。若目录尚未生成，直接开始构建。
5. 本地验证执行 `env -u ZBOX_SIGNING_IDENTITY python3 scripts/build.py --configuration release --allow-ad-hoc --dmg`。正式分发用 `--signing-identity` 指定自己的 Developer ID Application，完成公证后按最终归档更新清单和校验文件。需要指定标签时用 `--release-tag`。[构建脚本](../../../scripts/build.py)
6. 从源码根目录执行下面的命令，按目录中的实际拼写确认两个归档名的大小写，再核对 ZIP、DMG 与应用的内容和签名。将校验脚本输出的 `pluginVersions` 与本次选定的全部内置轻应用版本逐项比对。确认更新清单的版本、平台、下载地址中的发行标签和 ZIP 文件名、ZIP 大小及 SHA-256 与最终产物一致。[归档校验脚本](../../../scripts/verify_package_contents.py)

   ```sh
   ZBOX_APP="$PWD/build/zBox.app"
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

7. 给出 ZIP、DMG、更新清单、校验文件和发行说明的本地位置，说明版本、标签、签名、公证及实际验证状态。只有明确授权才执行会改变远端状态的操作。
