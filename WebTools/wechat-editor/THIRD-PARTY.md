# 第三方来源

- [花生编辑器（huasheng_editor）](https://github.com/alchaincyf/huasheng_editor/tree/433819c557ea0d2a014118111dca18053aff6960) 由花生（alchaincyf）发布，采用 [MIT 许可证](vendor/huasheng-LICENSE.txt)。公众号排版改编了以下内容。
  - [`themes.js`](themes.js) 中的晴蓝序章、黑白报章、橙光文笺。 [上游文章样式](https://github.com/alchaincyf/huasheng_editor/blob/433819c557ea0d2a014118111dca18053aff6960/styles.js)
  - [`renderer.js`](renderer.js) 中中文等 CJK 文本的标点与 Markdown 强调解析，基于上游对 markdown-it `scanDelims` 的调整。 [上游强调解析](https://github.com/alchaincyf/huasheng_editor/blob/433819c557ea0d2a014118111dca18053aff6960/app.js#L2410-L2512)
  - `renderer.js` 中连续图片的网格布局，以及复制到剪贴板时将图片网格转换为表格的处理。 [上游图片布局与复制](https://github.com/alchaincyf/huasheng_editor/blob/433819c557ea0d2a014118111dca18053aff6960/app.js#L1485-L1668)
  - `renderer.js` 中标题子元素的内联样式处理。 [上游标题样式处理](https://github.com/alchaincyf/huasheng_editor/blob/433819c557ea0d2a014118111dca18053aff6960/app.js#L1355-L1425)
- 澄蓝商务和鸢尾留白使用 zbox 自有排版规则，保留历史样式 ID 以兼容已保存内容。
- markdown-it 14.0.0：`vendor/markdown-it.min.js`，MIT，见 `vendor/markdown-it-LICENSE.txt`。
- Turndown 7.2.0：`vendor/turndown.js`，MIT，见 `vendor/turndown-LICENSE.txt`。
- highlight.js 11.9.0：`vendor/highlight.min.js`，BSD-3-Clause，见 `vendor/highlight-LICENSE.txt`。
- 语法标记由 highlight.js 生成；轻应用按文章主题的明暗选择配色，并以行内样式保留到复制结果。
