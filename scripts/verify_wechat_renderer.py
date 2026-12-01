#!/usr/bin/env python3
"""Exercise the packaged renderer in a real WebContainer with isolated data."""
import json
import tempfile
from pathlib import Path
from verify import Client

SCRIPT = r'''JSON.stringify((() => {
  const holder = document.createElement('div'); document.body.append(holder);
  const source = '# 标题 **强调** `标题代码`\n\n普通 `inline`，**中文标点，**后续。*斜体*。\n\n' +
    '```java\n// 注释\npublic class Demo {\n  String value = "<tag>";\n}\n```\n\n' +
    '## 二级标题\n\n### 三级标题\n\n#### 四级标题\n\n##### 五级标题\n\n###### 六级标题\n\n' +
    '> 引用\n\n- 项目 **强调**\n\n---\n\n![示例](https://example.com/sample.png)\n\n| 名称 | 值 |\n| --- | --- |\n| A | B |';
  const errors = [], themes = Object.keys(WechatRenderer.themes);
  const azure = new DOMParser().parseFromString(WechatRenderer.render(source,'wf-business-blue'), 'text/html');
  const azureBlock = azure.querySelector('.wf-code-frame').outerHTML;
  WechatRenderer.prepareForClipboard(azure,true);
  const azureClipboardBlock = azure.querySelector('.wf-code-frame').outerHTML;
  const monochromeBlock = html => html.replaceAll('#f5f8ff','#f8f8f8')
    .replaceAll('rgb(245, 248, 255)','rgb(248, 248, 248)').replaceAll('#eaf1ff','#eeeeee').replaceAll('#ccdbf3','#d9d9d9');
  function check(ok, message) { if (!ok) errors.push(message); }
  const expectedHeadings = {
    'wf-business-blue': {
      sizes: [24, 19.2, 17.6, 17, 16, 16],
      h1: {textAlign: 'center', fontWeight: '800', borderBottomWidth: '3px', borderBottomStyle: 'solid'},
      h2: {display: 'inline-block', color: 'rgb(255, 255, 255)', backgroundColor: 'rgb(59, 123, 248)', borderRadius: '4px'},
      h3: {borderBottomWidth: '1px', borderBottomStyle: 'dashed'},
    },
    'wf-minimalist-2': {
      sizes: [22.4, 20, 17.6, 17, 16, 16],
      h1: {textAlign: 'center', borderBottomWidth: '1px', borderBottomStyle: 'solid'},
      h2: {color: 'rgb(17, 24, 39)', borderLeftWidth: '4px', borderLeftColor: 'rgb(59, 123, 248)'},
    },
  };
  function checkArticleTypography(theme, mode) {
    const expected = expectedHeadings[theme];
    if (!expected) return;
    for (const [index, size] of expected.sizes.entries()) {
      const tag = 'h' + (index + 1);
      const block = mode === 'preview' ? holder.querySelector(tag) : holder.querySelector('[aria-level="' + (index + 1) + '"]');
      const heading = block?.querySelector(':scope > span[style*="inline-block"]') || block;
      const prefix = [theme, mode, tag].join(' ');
      check(!!heading, prefix + ' missing');
      if (!heading) continue;
      const style = getComputedStyle(heading);
      check(Math.abs(parseFloat(style.fontSize) - size) < 0.01, prefix + ' font size');
      for (const [property, value] of Object.entries(expected[tag] || {}))
        check(style[property] === value, prefix + ' ' + property);
    }
    const title = holder.querySelector(mode === 'preview' ? '.wf-heading-wrap' : '[aria-level="1"]');
    check(getComputedStyle(title).textAlign === 'center', theme + ' title container alignment');
    const business = theme === 'wf-business-blue';
    const quote = getComputedStyle(holder.querySelector('blockquote'));
    const emphasis = getComputedStyle(holder.querySelector('em'));
    const tableHead = getComputedStyle(holder.querySelector('th'));
    const prefix = theme + ' ' + mode;
    check(quote.color === (business ? 'rgb(71, 85, 105)' : 'rgb(75, 85, 99)') &&
      quote.fontWeight === (business ? '500' : '400'), prefix + ' quote typography');
    check(emphasis.color === (business ? 'rgb(100, 116, 139)' : 'rgb(75, 85, 99)'), prefix + ' emphasis color');
    check(tableHead.textAlign === (business ? 'center' : 'left'), prefix + ' table header alignment');
    if (!business) check(getComputedStyle(holder.querySelector('hr')).borderTopColor === 'rgb(229, 231, 235)', prefix + ' rule color');
  }
  check(themes.join() === 'wf-business-blue,wf-minimalist-2,blue-fresh,wechat-nyt,warm-docs', 'built-in order');
  const headingSource = Array.from({length: 6}, (_, i) =>
    `${'#'.repeat(i + 1)} 标题 ${i + 1} **强调**\n\n正文 ${i + 1}。`).join('\n\n');
  for (const theme of themes) {
    const builtin = WechatStyles.builtin(theme);
    for (const style of [builtin, {...builtin, values: {headingAlign: 'center', gap: 28}}]) {
      const clipboard = new DOMParser().parseFromString(WechatRenderer.render(headingSource, style), 'text/html');
      WechatRenderer.prepareForClipboard(clipboard, !!style.base['.wf-heading-wrap']);
      holder.innerHTML = clipboard.body.innerHTML;
      const headings = Array.from(holder.querySelectorAll('[role="heading"]'));
      check(headings.length === 6, theme + ': clipboard heading count');
      headings.forEach((heading, i) => {
        const body = `正文 ${i + 1}。`;
        check(heading.nextSibling?.textContent === body && heading.getAttribute('aria-level') === String(i + 1),
          theme + ': heading level and following paragraph ' + (i + 1));
        check(heading.querySelector('strong')?.textContent === '强调' &&
          holder.innerText.includes(`标题 ${i + 1} 强调\n${body}`), theme + ': one visible line break after heading ' + (i + 1));
      });
    }
    holder.innerHTML = WechatRenderer.render('# 开头\n\n## 章节\n\n> 引用  \n> 手动换行\n\n###### 结尾', theme);
    WechatRenderer.prepareForClipboard(holder);
    check(holder.innerText.includes('章节\n引用\n手动换行'), theme + ': quote after heading keeps its hard break');
    check(holder.lastElementChild.lastElementChild.getAttribute('aria-level') === '6', theme + ': final heading');
    holder.innerHTML = WechatRenderer.render(source, theme);
    const frame = holder.querySelector('pre'), code = frame?.querySelector('code');
    check(!!frame && !!code, theme + ': missing code block');
    if (!frame || !code) continue;
    const expected = document.createElement('pre'); expected.style.cssText = WechatRenderer.themes[theme].styles.pre; holder.append(expected);
    const frameStyle = getComputedStyle(frame), expectedStyle = getComputedStyle(expected), codeStyle = getComputedStyle(code);
    for (const property of ['backgroundColor','backgroundImage','paddingTop','paddingLeft','borderRadius','borderLeftWidth']) check(frameStyle[property] === expectedStyle[property], theme + ': code ' + property);
    check(codeStyle.backgroundColor === 'rgba(0, 0, 0, 0)', theme + ': code background');
    check(['rgb(36, 41, 47)', 'rgb(230, 237, 243)'].includes(codeStyle.color), theme + ': base code color');
    const isLight = codeStyle.color === 'rgb(36, 41, 47)'; expected.remove();
    check(code.textContent === '// 注释\npublic class Demo {\n  String value = "<tag>";\n}\n', theme + ': code text');
    const keyword = code.querySelector('.hljs-keyword'), comment = code.querySelector('.hljs-comment');
    check(!!keyword && getComputedStyle(keyword).color === (isLight ? 'rgb(130, 80, 223)' : 'rgb(210, 168, 255)'), theme + ': keyword');
    check(!!comment && getComputedStyle(comment).color === (isLight ? 'rgb(87, 96, 106)' : 'rgb(170, 180, 194)'), theme + ': comment');
    check([...code.querySelectorAll('span')].every(n => getComputedStyle(n).backgroundColor === 'rgba(0, 0, 0, 0)'), theme + ': token background');
    checkArticleTypography(theme, 'preview');
    check(holder.querySelectorAll('h1,h2,h3,h4,h5,h6').length === 6, theme + ': six heading levels');
    const article = getComputedStyle(holder.firstElementChild);
    if (expectedHeadings[theme]) {
      check(article.maxWidth === '740px' && article.paddingLeft === '16px', theme + ': paragraph measure');
      const business = theme === 'wf-business-blue';
      const quote = getComputedStyle(holder.querySelector('blockquote'));
      const bullet = getComputedStyle(holder.querySelector('.wf-list-bullet'));
      const image = getComputedStyle(holder.querySelector('img'));
      const table = getComputedStyle(holder.querySelector('table'));
      check(quote.borderLeftWidth === (business ? '6px' : '3px') &&
        quote.backgroundColor === (business ? 'rgb(241, 246, 255)' : 'rgb(243, 244, 246)'), theme + ': quote edge and fill');
      check(bullet.backgroundColor === 'rgb(59, 123, 248)' && bullet.borderRadius === (business ? '0px' : '50%'), theme + ': list marker');
      check(image.borderRadius === '8px' && image.borderLeftWidth === (business ? '1px' : '0px'), theme + ': image edge');
      check(table.borderLeftWidth === (business ? '1px' : '0px'), theme + ': table grid');
      check(getComputedStyle(holder.querySelector('th')).backgroundColor ===
        (business ? 'rgb(237, 244, 255)' : 'rgb(255, 255, 255)'), theme + ': table head');
    }
    const heading = holder.querySelector('h1'), bold = heading?.querySelector('strong'), headingCode = heading?.querySelector('code');
    check(!!bold && getComputedStyle(bold).color === getComputedStyle(heading).color, theme + ': heading bold');
    check(!!headingCode && getComputedStyle(headingCode).color === getComputedStyle(heading).color, theme + ': heading code');
    check(getComputedStyle(heading).marginTop === '0px', theme + ': first margin');
    check([...holder.querySelectorAll('strong')].some(e => e.textContent === '中文标点，'), theme + ': CJK emphasis');
    check(!!holder.querySelector('blockquote') && !!holder.querySelector('li') && holder.querySelectorAll('th').length === 2 && holder.querySelectorAll('td').length === 2, theme + ': blocks');
    const inline = [...holder.querySelectorAll('p code')].find(e => e.textContent === 'inline');
    check(!!inline && getComputedStyle(inline).backgroundColor === (WechatRenderer.themes[theme].styles['.wf-heading-wrap'] ? 'rgb(241, 245, 249)' : 'rgba(0, 0, 0, 0)'), theme + ': inline code');
    const style = WechatStyles.builtin(theme), controls = WechatStyles.controls(style);
    const monochrome = theme === 'wechat-nyt';
    if (monochrome) {
      check(getComputedStyle(holder.firstElementChild).backgroundColor === 'rgb(255, 255, 255)' &&
        getComputedStyle(holder.querySelector('p')).color === 'rgb(18, 18, 18)' &&
        getComputedStyle(holder.querySelector('p strong')).color === 'rgb(0, 0, 0)' &&
        getComputedStyle(heading).color === 'rgb(0, 0, 0)', theme + ': monochrome text');
    } else {
      check(controls.accent === '#3b7bf8' &&
        getComputedStyle(holder.querySelector('p strong')).color === 'rgb(59, 123, 248)', theme + ': primary blue');
    }
    check(controls.codeSize === 13 && controls.codeRadius === 6, theme + ': shared code settings');
    check(['normal', '0px'].includes(codeStyle.letterSpacing), theme + ': shared code letter spacing');
    check(holder.querySelector('.wf-code-frame')?.outerHTML === (monochrome ? monochromeBlock(azureBlock) : azureBlock), theme + ': shared code block with theme colors');
    WechatRenderer.prepareForClipboard(holder,true);
    checkArticleTypography(theme, 'clipboard');
    check(holder.querySelector('.wf-code-frame')?.outerHTML === (monochrome ? monochromeBlock(azureClipboardBlock) : azureClipboardBlock), theme + ': clipboard code block with theme colors');
    holder.innerHTML = WechatRenderer.render(source,{...style,values:{codeRadius:12,codeSize:16,codeTheme:'dark'}});
    const customized = holder.querySelector('.wf-code-frame');
    check(customized?.style.borderRadius === '12px' && customized.style.backgroundColor === 'rgb(36, 44, 56)' && customized.querySelector('code').style.fontSize === '16px', theme + ': custom code block settings');
  }
  const azureStyle = WechatStyles.builtin('wf-business-blue');
  holder.innerHTML = WechatRenderer.render(source, {...azureStyle, values:{headingAlign:'left', headingWeight:600, h2Size:22, accent:'#764e99'}});
  const customH1 = holder.querySelector('h1'), customH2 = holder.querySelector('h2');
  check(getComputedStyle(customH1).textAlign === 'left' && getComputedStyle(customH1).fontWeight === '600',
    'azure custom title alignment and weight');
  check(getComputedStyle(customH2).fontSize === '22px' && getComputedStyle(customH2).backgroundColor === 'rgb(118, 78, 153)',
    'azure custom section size and accent');
  const dividerColor = getComputedStyle(holder.querySelector('h3')).borderBottomColor;
  check(dividerColor.startsWith('rgba(118, 78, 153, ') &&
    getComputedStyle(holder.querySelector('hr')).borderTopColor === dividerColor, 'azure custom divider accent');
  for (const lang of ['java', 'javascript', 'python', 'sql', 'json', 'bash', 'unknown', '']) {
    const literal = '<tag> & "quotes" **** __\n';
    holder.innerHTML = WechatRenderer.render('```' + lang + '\n' + literal + '```', 'wechat-nyt');
    const code = holder.querySelector('pre code');
    check(!!code && code.textContent === literal, lang + ': escaped source');
    check(!holder.querySelector('tag'), lang + ': code must not become HTML');
    if (lang === 'unknown' || !lang) check(!code?.querySelector('span'), lang + ': fallback');
  }
  holder.innerHTML = WechatRenderer.render('正文 ![图一](https://example.com/a.png) 结尾\n\n![图二](https://example.com/b.png)\n![图三](https://example.com/c.png)', 'wechat-nyt');
  check(holder.textContent.includes('正文') && holder.textContent.includes('结尾'), 'image grouping discarded text');
  check(holder.querySelectorAll('img[data-asset]').length === 3, 'image references');
  check(holder.querySelectorAll('.image-grid img').length === 2, 'image grid count');
  check([...holder.querySelectorAll('.image-grid img')].every(i => i.style.margin === '' && i.style.width === '100%'), 'grid image style');
  holder.innerHTML = WechatRenderer.render('<script>window.__unsafe=true</script>\n\n![x](javascript:alert(1))', 'wechat-nyt');
  check(!holder.querySelector('script') && !window.__unsafe, 'raw HTML safety');
  holder.remove(); return {themes: themes.length, languages: 8, errors};
})())'''

def main():
    with tempfile.TemporaryDirectory(prefix='zbox-wechat-renderer-') as temporary:
        root = Path(temporary)
        client = Client(root / 'data', root / 'host.log')
        def command(action, values=None):
            result = client.command(action, values or {}, timeout=40)
            if result['action'] == 'error':
                raise RuntimeError(result)
            return result
        try:
            command('install', {'plugin': 'official.wechat-editor'})
            command('invoke', {'plugin': 'official.wechat-editor', 'command': 'open'})
            result = command('invoke', {'plugin': 'official.wechat-editor', 'command': 'web.evaluate', 'script': SCRIPT})
            report = json.loads(result['values']['result'])
            assert report['themes'] == 5 and not report['errors'], report
            print(json.dumps(report, ensure_ascii=False))
        finally:
            client.command('disable', {'plugin': 'official.wechat-editor', 'decision': 'discard'})
            client.close()

if __name__ == '__main__':
    main()
