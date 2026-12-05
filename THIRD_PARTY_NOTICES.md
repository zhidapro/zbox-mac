# Third-party notices

The root MIT license covers original zbox source code and accompanying documentation. The components listed here retain their upstream terms and copyright notices. The links below point to the source checkout. Built bundles collect the corresponding texts by filename under `Contents/Resources/Licenses`. The zbox name and logo identify the official project. Trademark rights are outside the scope of the source code license.

| Component | Version or source | License text in this repository |
| --- | --- | --- |
| [sqlparser-rs WASM bindings](https://github.com/guanmingchiu/sqlparser-ts) and [Apache DataFusion SQL Parser](https://github.com/apache/datafusion-sqlparser-rs) | sqlparser-rs npm 0.61.1, ANSI grammar. WASM bytes embedded for offline use, loader adapted to a classic script. | Apache-2.0, [license](WebTools/sql/vendor/sqlparser-LICENSE.txt) |
| [ZIPFoundation](https://github.com/weichsel/ZIPFoundation/tree/0.9.20) | 0.9.20, as pinned by SwiftPM | MIT, [license](licenses/ZIPFoundation.txt) |
| [lunar-swift](https://github.com/6tail/lunar-swift/tree/a7ec0e9b29f84a5d98b09b9ffd31145f17470d56) | 1.1.8, as pinned by SwiftPM | MIT, [license](Sources/CalendarCore/Resources/lunar-swift-LICENSE.txt) |
| [lunar-javascript](https://github.com/6tail/lunar-javascript/tree/4c45a59f79b856125516f31aefa8295035c16afd) | 1.7.7 | MIT, [license](WebTools/calendar/vendor/lunar-LICENSE.txt) |
| [holiday-cn](https://github.com/NateScarlet/holiday-cn/tree/29173d8fc96eb300759267c885afcc0e2da1fb12) | 2024–2026 schedules. The 2024 data includes two additional weekend entries. | MIT, [license](Sources/CalendarCore/Resources/holiday-cn-LICENSE.txt) |
| [markdown-it](https://github.com/markdown-it/markdown-it/tree/14.0.0) | 14.0.0, used by the WeChat editor and Notes export | MIT, [editor notice](WebTools/wechat-editor/vendor/markdown-it-LICENSE.txt), [Notes export notice](Sources/NotesExportCore/Resources/markdown-it-LICENSE.txt) |
| [huasheng_editor](https://github.com/alchaincyf/huasheng_editor/tree/433819c557ea0d2a014118111dca18053aff6960) | The WeChat editor adapts the Sky Blue Chapters, Monochrome Newspaper and Orange Letter article styles, along with rendering logic for CJK emphasis, consecutive-image grids, conversion of image grids to tables for clipboard output, and inline heading styles. See the [source attribution](WebTools/wechat-editor/THIRD-PARTY.md). | MIT, [license](WebTools/wechat-editor/vendor/huasheng-LICENSE.txt) |
| Dependencies in the markdown-it browser bundle | entities 4.5.0, linkify-it 5.0.0, mdurl 2.0.0, punycode.js 2.3.1 and uc.micro 2.0.0 | BSD-2-Clause and upstream MIT license terms, [license texts](licenses/markdown-it/) |
| [Turndown](https://github.com/mixmark-io/turndown/tree/v7.2.0) | 7.2.0 | MIT, [license](WebTools/wechat-editor/vendor/turndown-LICENSE.txt). The browser bundle includes the MIT notice for collapse-whitespace inline. |
| [highlight.js](https://github.com/highlightjs/highlight.js/tree/11.9.0) | 11.9.0 | BSD-3-Clause, [license](WebTools/wechat-editor/vendor/highlight-LICENSE.txt) |
| [CryptoJS](https://www.npmjs.com/package/crypto-js/v/4.2.0) | 4.2.0 | MIT, [license](WebTools/translator/vendor/LICENSE.crypto-js) and embedded notices |
| [@jsquash/webp](https://www.npmjs.com/package/@jsquash/webp/v/1.5.0) | 1.5.0, loader adapted for local script loading | Apache-2.0, [license](WebTools/image-workbench/vendor/J-SQUASH-LICENSE.txt) |
| [libwebp](https://github.com/webmproject/libwebp/tree/d2e245ea9e959a5a79e1db0ed2085206947e98f2) | 1.1.0 encoder WebAssembly in the WebP codec | BSD-3-Clause, [license](WebTools/image-workbench/vendor/LIBWEBP-LICENSE.txt) and [additional patent grant](WebTools/image-workbench/vendor/LIBWEBP-PATENTS.txt) |

System SDK frameworks, SQLite and zlib are linked through macOS. Built app bundles include third-party notices alongside their delivered components and the Swift runtime when required by the toolchain.

The [About banner](assets/visual-identity/brand/about-wechat.png) uses the WeChat mark to identify the official account. The WeChat mark belongs to Tencent.

## Translation services

The built-in Youdao and Bing channels in the Translator and screenshot translation use consumer web endpoints. The project has not confirmed that the providers authorize third-party programmatic access through these endpoints or commercial use of this integration. The MIT license covers zbox's own code and grants no right to use the services. Availability and use are governed by the providers' terms. See the [Youdao service terms](https://c.youdao.com/dict/law/youdao_dict_service.html) and [Microsoft Services Agreement](https://www.microsoft.com/zh-cn/servicesagreement/).

Translator sends the input text to the selected provider. Screenshot translation performs OCR locally and sends the recognized text when you request a translation. User-configured translation models are governed by the terms of the provider you select.
