---
name: zbox-package
description: 在 zbox-mac 仓库打包独立轻应用 .zhplugin，或生成和核对 macOS 宿主 Universal ZIP、DMG、更新清单和校验文件。
---

# zbox macOS 打包

## 打包独立轻应用

1. 找到目标轻应用的载荷目录。包的根目录需要包含 `manifest.json` 及其中声明的入口和图标文件。
2. 在仓库根目录运行 `python3 scripts/package_plugin.py <载荷目录> --output <输出目录>/<轻应用名>.zhplugin`。将输出放在载荷目录之外，由脚本校验清单和载荷。
3. 成功后给出 `.zhplugin` 文件路径。如需验证导入和运行，使用隔离的 Debug 宿主并参考回归脚本。[轻应用打包脚本](../../../scripts/package_plugin.py) · [导入回归脚本](../../../scripts/verify_plugin_packages.py)

## 打包宿主安装包

宿主打包和重打包流程跳过源码测试、运行验收和升级测试。单独请求的测试独立执行。

1. 从包含 `Package.swift` 和 `scripts/build.py` 的源码根目录执行。使用 Git 检出时先核对工作区改动。[开发约定](../../../AGENTS.md) · [构建环境](../../../docs/development.md#从源码构建) · [打包与正式签名](../../../docs/development.md#打包-macos-安装包)
2. 比较上一实际交付包、当前构建脚本及本轮改动，再确定宿主和受影响轻应用的版本。将需保留的旧包及清单备份到 `dist` 之外。本地验证沿用当前版本，新包交付按项目版本约定执行。一次打包内的重试沿用已定版本。
3. 确定精确发行标签，和宿主版本一起记录。构建默认使用无前缀标签，也接受 `v` 前缀；只有对应的 ZIP 下载路径才能写入更新清单。按本地验证或分发目的选用签名。
4. 每次打包或重试前，确认清理目标是当前检出的 `dist`。清空其中的旧归档、清单、校验文件、隐藏文件和其他残留内容，确认目录为空后再开始构建。若目录尚未生成，直接开始构建。
5. 本地验证执行 `env -u ZBOX_SIGNING_IDENTITY python3 scripts/build.py --configuration release --allow-ad-hoc --dmg`。正式分发用 `--signing-identity` 指定自己的 Developer ID Application，完成公证后按最终归档更新清单和校验文件。需要指定标签时用 `--release-tag`。[构建脚本](../../../scripts/build.py)
6. 从源码根目录执行下面的命令，核对 ZIP、DMG 与应用的内容和签名。确认更新清单的版本、平台、下载地址中的发行标签、ZIP 大小和 SHA-256 与最终产物一致。[归档校验脚本](../../../scripts/verify_package_contents.py)

   ```sh
   ZBOX_APP="$PWD/build/zBox.app"
   ZBOX_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$ZBOX_APP/Contents/Info.plist")" &&
     python3 scripts/verify_package_contents.py \
       --app "$ZBOX_APP" \
       --zip "dist/zBox-${ZBOX_VERSION}-macos-universal.zip" \
       --dmg "dist/zBox-${ZBOX_VERSION}-macos-universal.dmg" &&
     (cd dist && shasum -a 256 -c SHA256SUMS.txt)
   ```

7. 给出 ZIP、DMG、更新清单、校验文件和发行说明的本地位置，说明版本、标签、签名、公证及实际验证状态。只有明确授权才执行会改变远端状态的操作。
