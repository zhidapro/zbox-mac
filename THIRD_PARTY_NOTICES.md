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

## Prompt Library

The [marketplace icons](assets/visual-identity/prompt-markets) identify [AiShort](https://www.aishort.top/), [prompts.chat](https://prompts.chat/), [PromptBase](https://promptbase.com/), [PromptHero](https://prompthero.com/), [Prompt Engineering Guide](https://www.promptingguide.ai/zh/prompts) and [FlowGPT](https://flowgpt.com/). The icons come from the sites themselves. All marks belong to their respective owners. The directory opens sites in the user's browser and does not bundle their prompt collections.

## Trending News

The [source icons](assets/visual-identity/hot-news) identify the respective services. They use site icons from Weibo, Zhihu, GitHub, AIHOT, Kuaishou and Sina News and shapes from [Simple Icons](https://github.com/simple-icons/simple-icons) (CC0). All marks belong to their respective owners.

The reader requests public rankings from Weibo, [Zhihu](https://www.zhihu.com/hot), Baidu, [GitHub Trending](https://github.com/trending?since=daily), [AIHOT](https://aihot.news/terms), Douyin, [XTikAPI](https://xtikapi.com/zh/trends/xiaohongshu) for Xiaohongshu, [Kuaishou](https://www.kuaishou.com/brilliant), [SoPilot](https://sopilot.net/zh/rank/tweets?range=24h) for X, Sina News and Hacker News. GitHub entries include repository descriptions and daily star counts. The reader combines SoPilot’s 24-hour rankings with its [English category](https://sopilot.net/rank/tweets?range=24h&category=English), deduplicates Chinese and English posts and orders them by reply count. This ranking covers [accounts tracked by SoPilot](https://sopilot.net/data-methodology). The app keeps X posts in memory and opens their original links on X.

If Weibo is unavailable, the reader tries [搜搜热](https://soso.re/weibo), [solarhell's hot-search-crawler](https://solarhell.github.io/hot-search-crawler/latest.json) and [60s](https://60s.viki.moe/v2/weibo) in order. It also uses 搜搜热 as a fallback for [Zhihu](https://soso.re/zhihu) and [Kuaishou](https://soso.re/kuaishou).

The project license does not grant rights to third-party content or services. Check each provider's terms before distribution. AIHOT requires prior written authorization for external commercial use.

## Translation services

The built-in Youdao and Bing channels in the Translator and screenshot translation use consumer web endpoints. The project has not confirmed that the providers authorize third-party programmatic access through these endpoints or commercial use of this integration. The MIT license covers zbox's own code and grants no right to use the services. Availability and use are governed by the providers' terms. See the [Youdao service terms](https://c.youdao.com/dict/law/youdao_dict_service.html) and [Microsoft Services Agreement](https://www.microsoft.com/zh-cn/servicesagreement/).

Translator sends the input text to the selected provider. Screenshot translation performs OCR locally and sends the recognized text when you request a translation. User-configured translation models are governed by the terms of the provider you select.
