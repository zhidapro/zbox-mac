/* Markdown and theme rendering. Image URLs are inert until explicitly resolved. */
window.WechatRenderer = (() => {
  'use strict';
  const md = window.markdownit({html: false, linkify: true, typographer: false, highlight(code, lang) {
    let content = md.utils.escapeHtml(code);
    if (window.hljs && lang && hljs.getLanguage(lang)) {
      try { content = hljs.highlight(code, {language: lang}).value; } catch { /* Keep escaped code. */ }
    }
    return content;
  }});
  // Match the upstream CJK emphasis rules without rewriting literal code or source text.
  const isCJKLetter = c => c >= 0x3400 && c <= 0x9fff || c >= 0xf900 && c <= 0xfaff || c >= 0xff01 && c <= 0xffdc;
  const isCJKPunctuation = c => c >= 0x3000 && c <= 0x303f || c >= 0xff01 && c <= 0xff0f || c >= 0xff1a && c <= 0xff20 || c >= 0xff3b && c <= 0xff40 || c >= 0xff5b && c <= 0xff65 || c >= 0xfe10 && c <= 0xfe1f || c >= 0xfe30 && c <= 0xfe6f;
  const openingPunctuation = new Set(Array.from('「『《〈（【〔〖［｛﹁﹃﹙﹛﹝“‘', c => c.charCodeAt(0)));
  let openingUnicode; try { openingUnicode = new RegExp('[\\p{Ps}\\p{Pi}]', 'u'); } catch { openingUnicode = null; }
  const scanDelims = md.inline.State.prototype.scanDelims;
  md.inline.State.prototype.scanDelims = function(start, canSplitWord) {
    const marker = this.src.charCodeAt(start);
    if (![0x2a, 0x5f, 0x7e].includes(marker)) return scanDelims.call(this, start, canSplitWord);
    const last = start > 0 ? this.src.charCodeAt(start - 1) : 0x20; let pos = start;
    while (pos < this.posMax && this.src.charCodeAt(pos) === marker) pos++;
    const next = pos < this.posMax ? this.src.charCodeAt(pos) : 0x20, u = md.utils;
    const lastSpace = u.isWhiteSpace(last), nextSpace = u.isWhiteSpace(next);
    let lastPunct = u.isMdAsciiPunct(last) || u.isPunctChar(String.fromCharCode(last));
    let nextPunct = u.isMdAsciiPunct(next) || u.isPunctChar(String.fromCharCode(next));
    if (nextPunct && (openingPunctuation.has(next) || openingUnicode?.test(String.fromCharCode(next)))) nextPunct = false;
    if (marker === 0x5f) {
      if (!lastSpace && !lastPunct && isCJKLetter(last)) lastPunct = true;
      if (!nextSpace && !nextPunct && isCJKLetter(next)) nextPunct = true;
    }
    if (marker === 0x2a) {
      if (lastPunct && isCJKPunctuation(last) && !u.isMdAsciiPunct(last)) lastPunct = false;
      if (nextPunct && isCJKPunctuation(next) && !u.isMdAsciiPunct(next)) nextPunct = false;
    }
    const left = !nextSpace && (!nextPunct || lastSpace || lastPunct);
    const right = !lastSpace && (!lastPunct || nextSpace || nextPunct);
    return {can_open: left && (canSplitWord || !right || lastPunct), can_close: right && (canSplitWord || !left || nextPunct), length: pos - start};
  };
  md.renderer.rules.image = (tokens, index, options, env) => {
    const token = tokens[index], source = token.attrGet('src') || '';
    const caption = env?.imageCaptions && token.attrGet('title');
    return `<img data-asset="${md.utils.escapeHtml(source)}" alt="${md.utils.escapeHtml(token.content)}"${caption ? ` data-caption="${md.utils.escapeHtml(caption)}"` : ''}>`;
  };
  // Paired palettes remain readable on the light and dark code backgrounds in article themes.
  const highlightGroups = [
    ['#57606a', '#aab4c2', 'comment quote'], ['#8250df', '#d2a8ff', 'doctag keyword formula'],
    ['#a40e26', '#ff9ba4', 'section name selector-tag deletion subst'], ['#0550ae', '#79c0ff', 'literal'],
    ['#116329', '#a5d6a7', 'string regexp addition attribute'],
    ['#953800', '#ffa657', 'attr variable template-variable type selector-class selector-attr selector-pseudo number'],
    ['#0550ae', '#79c0ff', 'symbol bullet link meta selector-id title'], ['#7d4e00', '#f2cc60', 'built_in']
  ].map(([light, dark, names]) => [light, dark, names.split(' ').map(name => 'hljs-' + name)]);
  function lightCodeBackground(css) {
    const background = (css.match(/background(?:-color)?\s*:\s*([^;]+)/i) || [])[1] || '#fff';
    const colors = background.match(/#[0-9a-f]{6}\b|#[0-9a-f]{3}\b/gi) || [];
    if (!colors.length) {
      const rgb = /rgba?\(\s*(\d+)\s*[, ]\s*(\d+)\s*[, ]\s*(\d+)/i.exec(background);
      return rgb ? (0.2126 * Number(rgb[1]) + 0.7152 * Number(rgb[2]) + 0.0722 * Number(rgb[3])) / 255 >= 0.6 : true;
    }
    const brightness = colors.map(hex => {
      const value = hex.slice(1), full = value.length === 3 ? [...value].map(c => c + c).join('') : value;
      return (0.2126 * parseInt(full.slice(0,2),16) + 0.7152 * parseInt(full.slice(2,4),16) + 0.0722 * parseInt(full.slice(4,6),16)) / 255;
    });
    return brightness.reduce((sum, value) => sum + value, 0) / brightness.length >= 0.6;
  }
  function inferTitle(source) {
    const doc = new DOMParser().parseFromString(md.render(source), 'text/html');
    for (const node of doc.body.children) {
      if (node.tagName !== 'H1') continue;
      const text = node.textContent.replace(/\s+/g, ' ').trim();
      if (text) return Array.from(text).slice(0, 200).join('');
    }
    return '';
  }
  function isMisidentifiedCodeTitle(source, title) {
    const match = /^#\s+(.+)$/m.exec(source);
    if (!match || match[1] !== title) return false;
    const line = source.slice(0, match.index).split('\n').length - 1;
    return md.parse(source, {}).some(token => ['fence', 'code_block'].includes(token.type) && token.map && token.map[0] <= line && line < token.map[1]);
  }
  function renderMarkdown(source, resolveImage) {
    const doc = new DOMParser().parseFromString(md.render(source), 'text/html');
    doc.querySelectorAll('img[data-asset]').forEach(img => {
      const src = resolveImage?.(img.getAttribute('data-asset'));
      if (src) img.setAttribute('src', src);
    });
    // Previewing a link must not navigate away from the current editor.
    doc.querySelectorAll('a').forEach(link => link.removeAttribute('href'));
    return doc.body.innerHTML;
  }
  function replaceTag(element, tag) {
    const replacement = element.ownerDocument.createElement(tag);
    for (const {name, value} of element.attributes) replacement.setAttribute(name, value);
    replacement.append(...element.childNodes);
    element.replaceWith(replacement);
    return replacement;
  }

  function prepareForClipboard(root, styledImages = false) {
    prepareForExport(root, styledImages);
    root.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(heading => {
      const frame = heading.closest('.wf-heading-wrap');
      let block;
      if (frame && heading.style.display === 'inline-block') {
        // The colored badge takes the width of its text. Its frame owns alignment.
        replaceTag(heading, 'span');
        block = frame;
      } else {
        block = replaceTag(heading, 'section');
        if (frame) {
          block.style.removeProperty('margin');
          block.style.cssText = frame.style.cssText + ';' + block.style.cssText;
          frame.replaceWith(block);
        }
      }
      block.setAttribute('role', 'heading');
      block.setAttribute('aria-level', heading.tagName.slice(1));
      // P contributes two line breaks when rich text is converted to visible text.
      // Adjacent sections keep the title and body independently editable on successive lines.
      let following = block.nextElementSibling;
      while (following?.matches('blockquote,ul,ol,li')) following = following.firstElementChild;
      if (following?.tagName === 'P') replaceTag(following, 'section');
      while (block.nextSibling?.nodeType === Node.TEXT_NODE && /^[\t\n\f\r ]*$/.test(block.nextSibling.data)) {
        block.nextSibling.remove();
      }
    });
  }

  function prepareForExport(root, styledImages = false) {
    if (styledImages) root.querySelectorAll('.image-grid').forEach(grid => {
      const table = root.createElement('table'), images = [...grid.querySelectorAll('img')];
      const columns = Number(grid.dataset.columns) || 2;
      table.style.cssText = 'width:100%;border-collapse:collapse;table-layout:fixed;border:0;background:transparent;';
      table.style.margin = grid.style.margin;
      for (let offset = 0; offset < images.length; offset += columns) {
        const row = root.createElement('tr');
        for (let column = 0; column < columns; column++) {
          const cell = root.createElement('td'), img = images[offset + column];
          cell.style.cssText = `width:${100 / columns}%;padding:4px 8px 8px 4px;vertical-align:top;border:0;background:transparent;`;
          if (img) { img.style.width = '100%'; img.style.height = 'auto'; img.style.margin = '0'; cell.append(img); }
          row.append(cell);
        }
        table.append(row);
      }
      grid.replaceWith(table);
    });
    // Rich-text editors may discard white-space: pre and collapse spaces between tokens.
    root.querySelectorAll('pre code').forEach(code => {
      code.parentElement.style.setProperty('text-align', 'left', 'important');
      code.style.setProperty('text-align', 'left', 'important');
      const walker = code.ownerDocument.createTreeWalker(code, NodeFilter.SHOW_TEXT);
      const nodes = []; while (walker.nextNode()) nodes.push(walker.currentNode);
      let column = 0;
      for (const node of nodes) {
        const fragment = code.ownerDocument.createDocumentFragment(); let text = '';
        for (const char of node.data) {
          if (char === '\n') {
            if (text) fragment.append(code.ownerDocument.createTextNode(text));
            fragment.append(code.ownerDocument.createElement('br')); text = ''; column = 0;
          } else if (char === '\t') {
            const count = 8 - column % 8; text += '\u00a0'.repeat(count); column += count;
          } else { text += char === ' ' ? '\u00a0' : char; column++; }
        }
        if (text) fragment.append(code.ownerDocument.createTextNode(text));
        node.replaceWith(fragment);
      }
    });
  }
  function groupImages(doc) {
    const children = [...doc.body.children]; let group = [];
    function flush() {
      if (group.length < 2) { group = []; return; }
      const cols = group.length === 2 || group.length === 4 ? 2 : 3;
      const grid = doc.createElement('div'); grid.className = 'image-grid';
      grid.dataset.columns = String(cols); grid.dataset.imageCount = String(group.length);
      grid.setAttribute('style',`display:grid;grid-template-columns:repeat(${cols},1fr);gap:8px;margin:20px auto;max-width:100%;align-items:start`);
      group.forEach(paragraph => {
        const cell = doc.createElement('div'); cell.setAttribute('style','width:100%;height:auto;overflow:hidden');
        const img = paragraph.querySelector('img'); img.setAttribute('style','width:100%;height:auto;display:block;border-radius:8px');
        cell.append(img); grid.append(cell);
      });
      group[0].before(grid); group.forEach(p => p.remove()); group = [];
    }
    for (const child of children) {
      const onlyImages = child.tagName === 'P' && [...child.childNodes].every(n => n.nodeType === Node.ELEMENT_NODE ? ['IMG','BR'].includes(n.tagName) : n.nodeType === Node.TEXT_NODE && !n.textContent.trim());
      if (!onlyImages) { flush(); continue; }
      const imgs = [...child.querySelectorAll('img')];
      if (imgs.length === 1) group.push(child);
      else { flush(); if (imgs.length > 1) { imgs.forEach(img => { const p = doc.createElement('p'); p.append(img); child.before(p); group.push(p); }); child.remove(); flush(); } }
    }
    flush();
  }
  function numberedArticle(doc) {
    doc.querySelectorAll('h2').forEach((heading, index) => {
      // Recognize explicit short numbering, without consuming years such as 2026.
      const prefix = /^\s*(\d{1,2})(?:[.、．]\s*|\s+)(?=\S)/.exec(heading.textContent);
      if (prefix) {
        let remaining = prefix[0].length;
        const walker = doc.createTreeWalker(heading, NodeFilter.SHOW_TEXT);
        while (remaining && walker.nextNode()) {
          const node = walker.currentNode, length = Math.min(remaining, node.data.length);
          node.data = node.data.slice(length); remaining -= length;
        }
      }
      const number = doc.createElement('span'); number.className = 'chapter-number';
      number.textContent = String(prefix ? Number(prefix[1]) : index + 1).padStart(2, '0');
      heading.prepend(number);
    });
    doc.querySelectorAll('p').forEach(paragraph => {
      const onlyImages = [...paragraph.childNodes].every(n => n.nodeType === Node.ELEMENT_NODE ? ['IMG','BR'].includes(n.tagName) : n.nodeType === Node.TEXT_NODE && !n.textContent.trim());
      if (!onlyImages || !paragraph.querySelector('img')) return;
      paragraph.classList.add('image-paragraph');
      paragraph.querySelectorAll('br').forEach(br => br.remove());
      paragraph.querySelectorAll('img').forEach(img => {
        const block = doc.createElement('span'); block.className = 'image-block';
        img.replaceWith(block); block.append(img);
        const text = img.getAttribute('data-caption');
        if (text) { const caption = doc.createElement('span'); caption.className = 'image-caption'; caption.textContent = text; block.after(caption); }
      });
    });
    doc.querySelectorAll('[data-caption]').forEach(img => img.removeAttribute('data-caption'));
  }
  function decorateArticle(doc, style, custom) {
    doc.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(heading => {
      const frame = doc.createElement('section'); frame.className = 'wf-heading-wrap';
      heading.before(frame); frame.append(heading);
    });
    // Keep semantic lists, nested blocks and explicit ordered-list start values.
    [...doc.querySelectorAll('li')].reverse().forEach(item => {
      const list = item.parentElement, ordered = list.tagName === 'OL';
      const index = [...list.children].indexOf(item), start = Number(list.getAttribute('start') || 1);
      const marker = doc.createElement('span'); marker.className = 'wf-list-marker';
      const symbol = doc.createElement('span'); symbol.className = ordered ? 'wf-list-number' : 'wf-list-bullet';
      symbol.textContent = ordered ? String(start + index) + (style['.wf-quote-mark'] ? '' : '.') : '\u00a0';
      if (!ordered) symbol.setAttribute('aria-hidden','true');
      marker.append(symbol);
      const body = doc.createElement('section'); body.className = 'wf-list-body';
      body.append(...item.childNodes); item.append(marker,body);
    });
    if (style['.wf-quote-mark'] && (!custom.quoteStyle || custom.quoteStyle === 'original')) doc.querySelectorAll('blockquote').forEach(quote => {
      for (const [text,end] of [['“',false],['”',true]]) {
        const mark = doc.createElement('span'); mark.className = 'wf-quote-mark';
        mark.textContent = text; mark.setAttribute('aria-hidden','true');
        if (end) quote.append(mark); else quote.prepend(mark);
      }
    });
  }
  function decorateCodeBlocks(doc) {
    doc.querySelectorAll('pre').forEach(pre => {
      const frame = doc.createElement('section'); frame.className = 'wf-code-frame';
      const header = doc.createElement('section'); header.className = 'wf-code-header'; header.setAttribute('aria-hidden','true');
      for (const color of ['#ff5f56','#ffbd2e','#27c93f']) {
        const dot = doc.createElement('span'); dot.className = 'wf-code-dot'; dot.style.backgroundColor = color; dot.textContent = '\u00a0'; header.append(dot);
      }
      pre.before(frame); frame.append(header,pre);
    });
  }
  function render(source, theme, resolveImage) {
    const snapshot = typeof theme === 'object' ? theme : null;
    const style = WechatStyles.resolve(snapshot || (typeof theme === 'string' ? theme : WechatStyles.defaultID));
    const numbered = Object.hasOwn(style, '.chapter-number');
    const layout = Object.hasOwn(style, '.wf-heading-wrap'), custom = snapshot?.values || {};
    const framedCode = !!style['.wf-code-frame'];
    const doc = new DOMParser().parseFromString(md.render(source, {imageCaptions:numbered}), 'text/html');
    if (numbered) numberedArticle(doc); else groupImages(doc);
    if (layout) decorateArticle(doc, style, custom);
    if (framedCode) decorateCodeBlocks(doc);
    for (const [selector, css] of Object.entries(style)) {
      if (['container', 'pre code'].includes(selector) || selector === 'code' && !layout) continue;
      doc.querySelectorAll(selector).forEach(el => {
        if (el.closest('.image-grid') && ['TABLE','TR','TD'].includes(el.tagName)) return;
        if (el.tagName === 'IMG' && el.closest('.image-grid') && !layout) return;
        if (selector === 'code' && el.closest('pre')) return;
        el.setAttribute('style', `${el.getAttribute('style') || ''}; ${css}`);
      });
    }
    if (layout) {
      doc.querySelectorAll('.wf-heading-wrap').forEach(frame => {
        const heading = frame.firstElementChild;
        frame.style.margin = heading.style.margin; frame.style.textAlign = heading.style.textAlign || 'left';
        heading.style.setProperty('margin','0','important');
      });
      doc.querySelectorAll('blockquote p,.wf-list-body > p').forEach(p => {
        p.style.setProperty('text-indent','0','important'); p.style.setProperty('color','inherit','important');
        p.style.setProperty('background-color','transparent','important');
        p.style.setProperty('margin','0 0 8px','important');
        if (p === p.parentElement.lastElementChild) p.style.setProperty('margin-bottom','0','important');
      });
      doc.querySelectorAll('blockquote > .wf-quote-mark:last-child').forEach(mark => {
        mark.style.textAlign = 'right'; mark.style.margin = '10px 0 0';
      });
      doc.querySelectorAll('.image-grid img').forEach(img => {
        img.style.width = '100%'; img.style.height = 'auto'; img.style.margin = '0';
        img.parentElement.style.overflow = 'visible'; img.parentElement.style.padding = '0 6px 6px 0';
      });
    }
    if (Object.hasOwn(custom, 'indent')) doc.querySelectorAll('li p,blockquote p').forEach(p => p.style.setProperty('text-indent','0','important'));
    doc.querySelectorAll('.image-grid').forEach(grid => {
      if (Object.hasOwn(custom, 'imageGap')) grid.style.margin = `${custom.imageGap}px auto`;
      grid.querySelectorAll('img').forEach(img => {
        if (Object.hasOwn(custom, 'imageRadius')) img.style.borderRadius = custom.imageRadius + 'px';
        if (Object.hasOwn(custom, 'imageBorder')) img.style.border = custom.imageBorder ? `1px solid ${WechatStyles.tint(WechatStyles.controls(snapshot).accent,.7)}` : 'none';
      });
    });
    if (Object.hasOwn(custom, 'codeSize')) doc.querySelectorAll('code').forEach(code => code.style.fontSize = custom.codeSize + 'px');
    const light = lightCodeBackground(style.pre || '');
    const shadow = /gradient\(/i.test(style.pre || '') ? (light ? 'text-shadow:0 1px 2px #fff;' : 'text-shadow:0 1px 2px #000,0 0 3px #000;') : '';
    doc.querySelectorAll('pre code').forEach(code => {
      const preStyle = doc.createElement('pre').style; preStyle.cssText = style.pre || '';
      const size = custom.codeSize || (framedCode || layout ? parseFloat(preStyle.fontSize) || 13 : 14);
      const wrap = preStyle.overflowWrap ? `overflow-wrap:${preStyle.overflowWrap};` : '';
      code.setAttribute('style', `display:block;white-space:${preStyle.whiteSpace || 'pre'};${wrap}padding:0 !important;border:0 !important;background:transparent !important;color:${light ? '#24292f' : '#e6edf3'} !important;font-family:'SF Mono',Monaco,'Cascadia Code',Consolas,monospace;font-size:${size}px;line-height:inherit;${shadow}`);
    });
    doc.querySelectorAll('pre code [class]').forEach(span => {
      for (const [lightColor, darkColor, classes] of highlightGroups) if (classes.some(cls => span.classList.contains(cls))) span.style.color = light ? lightColor : darkColor;
      if (span.classList.contains('hljs-title') && (span.classList.contains('class_') || span.closest('.hljs-class'))) span.style.color = light ? '#7d4e00' : '#f2cc60';
      if (span.classList.contains('hljs-comment') || span.classList.contains('hljs-quote') || span.classList.contains('hljs-emphasis')) span.style.fontStyle = 'italic';
      if (span.classList.contains('hljs-strong')) span.style.fontWeight = 'bold';
      if (span.classList.contains('hljs-link')) span.style.textDecoration = 'underline';
    });
    const headingRules = {strong:'font-weight:700;', em:'font-style:italic;', a:'text-decoration:none !important;border-bottom:1px solid currentColor !important;', code:'border:none !important;padding:0 !important;'};
    doc.querySelectorAll('h1,h2,h3,h4,h5,h6').forEach(heading => heading.querySelectorAll('strong,em,a,code,span,b,i,del,mark,s,u,ins,kbd,sub,sup').forEach(node => {
      if (numbered && node.classList.contains('chapter-number')) return;
      for (const property of ['color','background','background-color','border','border-bottom','border-radius','text-decoration','box-shadow','padding']) node.style.removeProperty(property);
      node.style.cssText += ';color:inherit !important;background-color:transparent !important;' + (headingRules[node.tagName.toLowerCase()] || '');
    }));
    if (doc.body.firstElementChild && !(numbered && doc.body.firstElementChild.tagName === 'H2')) doc.body.firstElementChild.style.setProperty('margin-top', '0', 'important');
    doc.querySelectorAll('img[data-asset]').forEach(img => {
      const src = resolveImage?.(img.getAttribute('data-asset'));
      if (src) img.setAttribute('src', src);
    });
    const wrapper = doc.createElement('div'); wrapper.setAttribute('style',style.container); wrapper.innerHTML = doc.body.innerHTML;
    return wrapper.outerHTML;
  }
  return Object.freeze({render, renderMarkdown, inferTitle, isMisidentifiedCodeTitle, prepareForClipboard, prepareForExport, themes: STYLES});
})();
