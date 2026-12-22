(() => {
  'use strict';
  const $ = id => document.getElementById(id), {diffLines, inlineDiff} = ToolboxEditors;
  const {split, groupChanges, mergeChange} = ToolboxDiff, sides = ['left', 'right'];
  let english = false, differences = [], selected = -1, operations = null, layoutFrame = 0, comparisonFrame = 0;
  const lastScroll = {left: [0, 0], right: [0, 0]}, revisions = {left: 0, right: 0};
  const t = (zh, en) => english ? en : zh;
  function status(text, error = false) { $('status').textContent = text; $('status').classList.toggle('error', error); }
  function context(value) {
    document.documentElement.dataset.theme = value.theme;
    english = value.language === 'en'; document.documentElement.lang = english ? 'en' : 'zh-CN';
    document.querySelectorAll('[data-zh]').forEach(node => { node.textContent = english ? node.dataset.en : node.dataset.zh; });
    compare();
  }
  toolbox.getContext().then(context); toolbox.onContextChanged(context);
  async function copy(text) {
    try { await toolbox.clipboard.writeText(text); showFeedback(t('已复制', 'Copied')); }
    catch { showFeedback(t('复制失败，请重试。', 'Copy failed. Try again.'), true); }
  }
  let worker = null, workerURL = null;
  function cancelWorker() {
    if (worker) { worker.terminate(); worker = null; }
  }
  function changed() {
    cancelWorker();
    cancelAnimationFrame(detailFrame);
    toolbox.lifecycle.setDirty(Boolean($('left').value || $('right').value));
    if (!comparisonFrame) comparisonFrame = requestAnimationFrame(() => compare(true));
  }
  function sync(side) {
    const input = $(side), highlights = $(side + 'Highlights');
    highlights.style.width = input.clientWidth + 'px'; highlights.style.height = input.clientHeight + 'px';
    highlights.scrollTop = input.scrollTop; highlights.scrollLeft = input.scrollLeft;
    $(side + 'Gutter').scrollTop = input.scrollTop;
  }
  function rememberScroll(side) { lastScroll[side] = [$(side).scrollTop, $(side).scrollLeft]; }
  function scheduleLayout() {
    if (!layoutFrame) layoutFrame = requestAnimationFrame(() => { layoutFrame = 0; layout(); });
  }
  function line(text, kind = '', parts = null, side = '') {
    const element = document.createElement('div'); element.className = 'diff-line ' + kind;
    if (parts) {
      // Coalesce adjacent characters to keep large comparisons inexpensive.
      for (let i = 0; i < parts.length;) {
        const type = parts[i].type; let text = '';
        while (i < parts.length && parts[i].type === type) text += parts[i++][side] ?? '';
        if (text) { const span = document.createElement(type === 'equal' ? 'span' : 'mark'); span.textContent = text; element.append(span); }
      }
    } else element.textContent = text;
    if (!text) element.textContent = '\u200b';
    return element;
  }
  let detailFrame = 0;
  function render() {
    cancelAnimationFrame(detailFrame);
    const detailBudget = {remaining: 1_000_000}, pendingDetails = [];
    const texts = {left: split($('left').value), right: split($('right').value)};
    const nodes = {left: [], right: []};
    const previous = Object.fromEntries(sides.map(side => [side, Array.from($(side + 'Lines').children)]));
    const top = Math.floor($('right').scrollTop / 24), bottom = top + Math.ceil($('right').clientHeight / 24) + 2;
    function row(side, index, value, kind, peer, parts) {
      const old = previous[side][index];
      if (old && old.value === value && old.kind === kind && old.peer === peer) {
        old.classList.remove('current');
        if (parts && !old.detailed) {
          old.replaceChildren(...line(value, kind, parts, side).childNodes);
          old.detailed = true;
        }
        return old;
      }
      const node = line(value, kind, parts, side);
      Object.assign(node, {value, kind, peer, detailed: Boolean(parts)});
      return node;
    }
    differences.forEach(group => {
      const count = Math.max(group.leftEnd - group.leftStart, group.rightEnd - group.rightStart);
      for (let i = 0; i < count; i++) {
        const a = group.leftStart + i < group.leftEnd ? texts.left[group.leftStart + i] : undefined;
        const b = group.rightStart + i < group.rightEnd ? texts.right[group.rightStart + i] : undefined;
        const prior = previous.left[group.leftStart + i], other = previous.right[group.rightStart + i];
        const reused = prior?.detailed && other?.detailed && prior.value === a && prior.peer === b && other.value === b && other.peer === a;
        const index = group.rightStart + i;
        const parts = !reused && a !== undefined && b !== undefined && index >= top && index <= bottom ? inlineDiff(a, b, detailBudget) : null;
        if (a !== undefined && b !== undefined && !parts && !reused) {
          pendingDetails.push({a, b, left: group.leftStart + i, right: group.rightStart + i});
        }
        if (a !== undefined) nodes.left[group.leftStart + i] = row('left', group.leftStart + i, a, 'delete', b, parts);
        if (b !== undefined) nodes.right[group.rightStart + i] = row('right', group.rightStart + i, b, 'insert', a, parts);
      }
    });
    for (const side of sides) {
      const lines = $(side + 'Lines'), numbers = $(side + 'Numbers');
      const length = operations ? texts[side].length : 0;
      for (let i = 0; i < length; i++) {
        const node = nodes[side][i] ?? row(side, i, texts[side][i], '', undefined, null);
        if (!previous[side][i]) lines.append(node);
        else if (previous[side][i] !== node) previous[side][i].replaceWith(node);
      }
      while (lines.childElementCount > length) lines.lastElementChild.remove();
      const countNumbers = operations ? Math.max(1, length) : 0;
      while (numbers.childElementCount > countNumbers) numbers.lastElementChild.remove();
      while (numbers.childElementCount < countNumbers) {
        const number = document.createElement('div'); number.className = 'line-number';
        number.textContent = numbers.childElementCount + 1; numbers.append(number);
      }
      const count = texts[side].length || 1, characters = Array.from($(side).value).length;
      $(side + 'Stats').textContent = t(`${count} 行 · ${characters} 字符`, `${count} lines · ${characters} characters`);
    }
    $('connections').replaceChildren(); $('mergeButtons').replaceChildren();
    const renderedLeft = revisions.left, renderedRight = revisions.right;
    differences.forEach((group, index) => {
      group.path = document.createElementNS('http://www.w3.org/2000/svg', 'path'); group.path.classList.add('connection'); $('connections').append(group.path);
      group.buttons = sides.map(target => {
        const button = document.createElement('button'); button.className = 'merge-button to-' + target;
        button.hidden = true;
        button.textContent = target === 'right' ? '→' : '←';
        button.title = target === 'right' ? t(`将第 ${index + 1} 处差异从左侧合并到右侧`, `Merge difference ${index + 1} from original to modified`) : t(`将第 ${index + 1} 处差异从右侧合并到左侧`, `Merge difference ${index + 1} from modified to original`);
        button.setAttribute('aria-label', button.title);
        button.onclick = () => {
          let current = group;
          if (renderedLeft !== revisions.left || renderedRight !== revisions.right) {
            if (comparisonFrame || worker) compare();
            current = differences[index];
            // An edit outside this block can still be merged immediately. A changed
            // block needs a click on its new arrow so the user's latest input survives.
            if (!current || !sides.every(side => {
              const start = group[side + 'Start'], end = group[side + 'End'];
              if (current[side + 'Start'] !== start || current[side + 'End'] !== end) return false;
              const latest = split($(side).value);
              return texts[side].slice(start, end).every((line, offset) => line === latest[start + offset]);
            })) return;
          } else if (group !== differences[index]) return;
          const value = mergeChange($('left').value, $('right').value, current, target);
          // Validate before replacing input; merging can otherwise exceed the combined limit.
          try { diffLines(target === 'left' ? value : $('left').value, target === 'right' ? value : $('right').value, $('whitespace').checked); }
          catch (error) { showFeedback(error.message, true); return; }
          $(target).value = value; revisions[target]++; changed();
        };
        $('mergeButtons').append(button); return button;
      });
    });
    layout();
    // Keep line-level navigation and merging ready immediately. Exact character
    // marks beyond this frame's budget are filled in small, cancellable batches.
    let next = 0;
    function fillDetails() {
      if (comparisonFrame) return;
      const start = performance.now();
      do {
        const item = pendingDetails[next++], parts = inlineDiff(item.a, item.b);
        $('leftLines').children[item.left].replaceChildren(...line(item.a, 'delete', parts, 'left').childNodes);
        $('leftLines').children[item.left].detailed = $('rightLines').children[item.right].detailed = true;
        $('rightLines').children[item.right].replaceChildren(...line(item.b, 'insert', parts, 'right').childNodes);
      } while (next < pendingDetails.length && performance.now() - start < 4);
      if (next < pendingDetails.length) detailFrame = requestAnimationFrame(fillDetails);
      if ($('wrap').checked) scheduleLayout();
    }
    if (pendingDetails.length) detailFrame = requestAnimationFrame(fillDetails);
  }
  function compare(allowWorker = false) {
    cancelAnimationFrame(comparisonFrame); comparisonFrame = 0;
    cancelWorker();
    const args = [$('left').value, $('right').value, $('whitespace').checked];
    if (allowWorker === true && args.slice(0, 2).every(value => value.split('\n', 513).length >= 513)) {
      try {
        workerURL ??= URL.createObjectURL(new Blob([ToolboxEditors.diffWorkerSource()], {type: 'text/javascript'}));
        const current = new Worker(workerURL); worker = current;
        current.onmessage = ({data}) => {
          if (worker !== current) return;
          cancelWorker(); applyComparison(data.ops ?? null, data.error);
        };
        current.onerror = () => { if (worker === current) compare(); };
        current.postMessage(args); return;
      } catch { cancelWorker(); }
    }
    let ops;
    try { ops = diffLines(...args); } catch (error) { applyComparison(null, error.message); return; }
    applyComparison(ops);
  }
  function applyComparison(ops, error) {
    operations = ops; differences = ops ? groupChanges(ops) : []; selected = -1;
    status(error || '', Boolean(error));
    // Keep oversized input editable, but stop rendering decorations until it is within limits.
    render();
    $('differenceCount').textContent = differences.length ? t(`${differences.length} 处差异`, `${differences.length} differences`) : operations ? t('无差异', 'No differences') : t('无法比对', 'Cannot compare');
    $('previous').disabled = $('next').disabled = differences.length === 0;
    $('copyDiff').disabled = operations === null;
  }
  function layout() {
    for (const side of sides) {
      const input = $(side), highlights = $(side + 'Highlights');
      highlights.style.width = input.clientWidth + 'px'; highlights.style.height = input.clientHeight + 'px';
      const rows = $(side + 'Lines').children, numbers = $(side + 'Numbers').children;
      if ($('wrap').checked) {
        const heights = Array.from(rows, row => row.offsetHeight);
        heights.forEach((height, i) => { numbers[i].style.height = height + 'px'; });
      }
      // The gutter needs the same scroll range as the editor, including its horizontal scrollbar.
      $(side + 'Gutter').style.height = input.clientHeight + 'px';
      sync(side);
    }
    // Read line geometry together after wrapping/resizing. Scrolling only changes
    // the viewport offsets, so it needn't force a new layout for every arrow.
    for (const side of sides) {
      const rows = $(side + 'Lines').children;
      const last = rows[rows.length - 1];
      const boundary = i => i < rows.length ? rows[i].offsetTop : last ? last.offsetTop + last.offsetHeight : 8;
      for (const group of differences) {
        group[side] = [boundary(group[side + 'Start']), boundary(group[side + 'End'])];
      }
    }
    drawConnections();
  }
  function drawConnections() {
    const width = $('mergeTrack').clientWidth, height = $('mergeTrack').clientHeight;
    const leftTop = $('left').scrollTop, rightTop = $('right').scrollTop;
    differences.forEach(group => {
      const a = group.left[0] - leftTop, b = group.left[1] - leftTop;
      const c = group.right[0] - rightTop, d = group.right[1] - rightTop;
      // A merge button can still overlap the top even if its path is clipped.
      const offscreen = Math.max(b, d) < -20 || Math.min(a, c) > height;
      if (offscreen && !group.onScreen) return;
      group.onScreen = !offscreen;
      const visible = Math.max(b, d) >= 0 && Math.min(a, c) <= height;
      group.path.style.display = visible ? '' : 'none';
      if (visible) group.path.setAttribute('d', `M0 ${a} C${width / 2} ${a} ${width / 2} ${c} ${width} ${c} L${width} ${d} C${width / 2} ${d} ${width / 2} ${b} 0 ${b} Z`);
      group.buttons.forEach((button, index) => {
        // A rightward arrow sits at its left source; a leftward arrow at its right source.
        const y = index === 0 ? c : a;
        button.hidden = y < -20 || y > height;
        if (!button.hidden) button.style.top = Math.max(0, y + 1) + 'px';
      });
    });
  }
  for (const side of sides) {
    $(side).addEventListener('input', () => { revisions[side]++; changed(); });
    $(side).addEventListener('scroll', () => {
      const input = $(side), old = lastScroll[side];
      const moved = old[0] !== input.scrollTop || old[1] !== input.scrollLeft;
      rememberScroll(side); sync(side);
      if (moved && $('syncScroll').checked) {
        const other = side === 'left' ? 'right' : 'left', peer = $(other);
        peer.scrollTop = input.scrollTop / Math.max(1, input.scrollHeight - input.clientHeight) * (peer.scrollHeight - peer.clientHeight);
        peer.scrollLeft = input.scrollLeft;
        rememberScroll(other); sync(other);
      }
      drawConnections();
    });
    new ResizeObserver(scheduleLayout).observe($(side));
    $(side + 'File').onchange = () => importFile(side);
  }
  $('whitespace').onchange = compare;
  $('wrap').onchange = () => {
    document.querySelector('.comparison').classList.toggle('wrapping', $('wrap').checked);
    for (const side of sides) { $(side).wrap = $('wrap').checked ? 'soft' : 'off'; $(side).scrollLeft = 0; rememberScroll(side); }
    if (!$('wrap').checked) document.querySelectorAll('.line-number[style]').forEach(node => node.style.removeProperty('height'));
    layout();
  };
  $('syncScroll').onchange = () => { if ($('syncScroll').checked) { lastScroll.left = [-1, -1]; $('left').dispatchEvent(new Event('scroll')); } };
  function jump(step) {
    if (comparisonFrame || worker) compare();
    if (!differences.length) return;
    document.querySelectorAll('.current').forEach(node => node.classList.remove('current'));
    selected = (selected + step + differences.length) % differences.length;
    const group = differences[selected]; group.path.classList.add('current');
    for (const side of sides) {
      const input = $(side), nodes = $(side + 'Lines').children;
      const [start, end] = group[side];
      input.scrollTop = (start + Math.min(end, start + input.clientHeight)) / 2 - input.clientHeight / 2;
      for (let i = group[side + 'Start']; i < group[side + 'End']; i++) nodes[i].classList.add('current');
      rememberScroll(side); sync(side);
    }
    drawConnections(); $('differenceCount').textContent = t(`差异 ${selected + 1} / ${differences.length}`, `Difference ${selected + 1} / ${differences.length}`);
  }
  $('previous').onclick = () => jump(selected < 0 ? 0 : -1); $('next').onclick = () => jump(1);
  document.addEventListener('keydown', event => {
    if (event.altKey && !event.ctrlKey && !event.metaKey && !event.isComposing && ['ArrowUp', 'ArrowDown'].includes(event.key)) {
      event.preventDefault(); jump(event.key === 'ArrowDown' ? 1 : selected < 0 ? 0 : -1);
    }
  });
  $('copyLeft').onclick = () => copy($('left').value); $('copyRight').onclick = () => copy($('right').value);
  $('copyDiff').onclick = () => {
    if (comparisonFrame || worker) compare();
    if (operations) copy(operations.map(op => op.type === 'equal' ? '  ' + op.left : op.type === 'delete' ? '- ' + op.left : '+ ' + op.right).join('\n'));
  };
  $('swap').onclick = () => {
    const left = $('left').value; $('left').value = $('right').value; $('right').value = left;
    const name = $('leftFilename').textContent; $('leftFilename').textContent = $('rightFilename').textContent; $('rightFilename').textContent = name;
    revisions.left++; revisions.right++; changed();
  };
  $('clear').onclick = () => {
    for (const side of sides) { $(side).value = ''; revisions[side]++; $(side + 'Filename').textContent = side === 'left' ? 'original.txt' : 'modified.txt'; }
    changed();
  };
  $('importLeft').onclick = () => $('leftFile').click(); $('importRight').onclick = () => $('rightFile').click();
  async function importFile(side) {
    const picker = $(side + 'File'), file = picker.files[0], revision = revisions[side]; picker.value = '';
    if (!file) return;
    try {
      if (file.size > 800_000) throw new Error(t('文件过大，请选择不超过 800 KB 的文本文件。', 'Choose a text file no larger than 800 KB.'));
      const bytes = new Uint8Array(await file.arrayBuffer());
      const encoding = bytes[0] === 255 && bytes[1] === 254 ? 'utf-16le' : bytes[0] === 254 && bytes[1] === 255 ? 'utf-16be' : 'utf-8';
      let text;
      try { text = new TextDecoder(encoding, {fatal: true}).decode(bytes).replace(/\r\n?/g, '\n'); }
      catch { throw new Error(t('无法读取文本，请使用 UTF-8 或带 BOM 的 UTF-16 文件。', 'Use UTF-8 or UTF-16 with a BOM.')); }
      if (text.includes('\0')) throw new Error(t('请选择纯文本文件。', 'Choose a plain text file.'));
      if (revision !== revisions[side]) return showFeedback(t('读取期间文本已修改，请重新导入。', 'Text changed while reading. Import again.'), true);
      diffLines(side === 'left' ? text : $('left').value, side === 'right' ? text : $('right').value, $('whitespace').checked);
      $(side).value = text; $(side + 'Filename').textContent = file.name; revisions[side]++; changed();
    } catch (error) { showFeedback(error.message, true); }
  }
  compare();
})();
