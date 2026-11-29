---
name: zbox-package
description: 在独立 zbox-mac 仓库本地生成和核对 macOS Universal ZIP、DMG、更新清单和校验文件。适用于打包、重打包和本地交付。
---

# zbox macOS 打包

1. 用 `git rev-parse --show-toplevel` 定位当前检出，确认包含 `macos/scripts/build.py`。阅读 [开发约定](../../../AGENTS.md) 和 [构建签名与更新](../../../docs/构建签名与更新.md)。查看工作区改动，保留已有工作。
2. 比较上一实际交付包、当前构建脚本及本轮改动，再确定宿主和受影响轻应用的版本。保存旧包及必要清单用于对照。本地验证沿用当前版本，新包交付按项目版本约定执行。一次打包内的重试沿用已定版本。
3. 确定精确发行标签，和宿主版本一起记录。构建默认使用无前缀标签，也接受 `v` 前缀；只有对应的 ZIP 下载路径才能写入更新清单。按本地验证或分发目的选用签名。
4. 本地验证执行 `python3 macos/scripts/build.py --configuration release --allow-ad-hoc --dmg`。正式分发用 `--signing-identity` 指定自己的 Developer ID Application，随后完成公证并核对最终归档。需要指定标签时用 `--release-tag`。
5. 按 [交付验收](../../../docs/测试与回归.md#四项交付与运行验收) 核对 ZIP、DMG 与应用签名和内容。然后在 `macos/dist` 执行 `shasum -a 256 -c SHA256SUMS.txt`。核对清单的版本、平台、标签、ZIP 大小及 SHA-256 对应最终产物。真实升级或线上验收按当前任务授权执行。
6. 给出 ZIP、DMG、更新清单、校验文件和发行说明的本地位置，说明版本、标签、签名、公证及实际验证状态。只有明确授权才执行会改变远端状态的操作。
