# zbox for macOS

zbox 是一个原生 macOS 工具箱。宿主管理轻应用入口、安装启停、偏好、快捷键和主题。原生轻应用按需独立运行，Web 轻应用复用系统 WKWebView 容器。

内置 19 款轻应用，包括屏幕截图、截屏贴图、贴图展示、任意录屏、录音机、屏幕取色、应用快切、桌面排列、多剪切板、快捷回复、习惯提醒、输入法切换、导出备忘录、JSON助手、文本比对、中华日历、外语翻译、公众号排版和图像处理。

## 构建

需要 macOS 15 或更新版本、Xcode 16 或更新版本、Swift 6 和 Python 3.9 或更新版本。首次构建由 SwiftPM 获取锁定版本的 ZIPFoundation 和 lunar-swift。Web 资源已随源码提供，运行时使用系统框架。

```sh
xcodebuild -version
swift package --package-path macos resolve
python3 macos/scripts/build.py --configuration debug
open macos/build-debug/zBox.app
```

构建脚本生成同时支持 Apple Silicon 和 Intel 的 `zBox.app`，并组装宿主、轻应用、Web 容器及更新助手。也可打开 `macos/zBox.xcodeproj`，选择 `zBox` scheme。用自己的 Developer ID Application 证书生成正式包时，传入 `--configuration release --signing-identity <identity>`。`--allow-ad-hoc` 可用于本地验证 Release 归档，面向用户的正式发行仍需签名及公证。

zbox 默认把用户数据保存在 `~/Library/Application Support/zBox`。若本机已有安装，可先退出原来的 zbox，并在独立数据目录下试用本地构建。

```sh
TOOLBOX_DATA_ROOT="$(mktemp -d)" macos/build-debug/zBox.app/Contents/MacOS/zbox-host
```

## 测试

```sh
swift test --package-path macos
node --test macos/Tests/*.test.cjs macos/WebTools/translator/translator.test.cjs
node macos/scripts/test_calendar_web.cjs
python3 -m unittest discover -s macos/scripts -p 'test_*.py'
ZBOX_TEST_APP="$PWD/macos/build-debug/zBox.app" python3 macos/scripts/verify_wechat_renderer.py
```

最后一项在登录的 macOS 图形会话中运行真实 Web 容器，并使用独立的数据目录。长截图测试使用合成画面，可用 `python3 macos/Fixtures/generate_long_capture.py` 重新生成。

外语翻译和截图翻译的内置有道、Bing 渠道使用消费者网页接口。当前未确认提供方授权这种第三方程序化接入。翻译请求会把文字发往选定的渠道，个人 API Key 保存在系统钥匙串。服务适用单独的使用条款，见 [翻译服务声明](THIRD_PARTY_NOTICES.md#translation-services)。

复用官方更新渠道的下载与替换仍受现有签名身份和版本校验约束。

## 文档

- [macOS 工程和内置轻应用](macos/README.md)
- [使用与权限](docs/使用与权限.md) · [架构与数据](docs/架构与数据.md) · [轻应用开发](docs/轻应用开发.md)
- [构建签名与更新](docs/构建签名与更新.md) · [测试与回归](docs/测试与回归.md)
- 维护笔记 [公众号排版](docs/维护/公众号排版.md) · [长截图](docs/维护/长截图.md) · [中华日历](docs/维护/中华日历.md) · [外语翻译](docs/维护/外语翻译.md) · [皮肤与图标](docs/维护/皮肤与图标.md)
- [开发约定和项目 Skill](AGENTS.md)

## 许可

zbox 的自有代码与文档采用 [MIT 许可证](LICENSE)。第三方组件沿用各自许可，见 [第三方声明](THIRD_PARTY_NOTICES.md)。
