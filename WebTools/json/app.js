(() => {
  'use strict';
  const $ = id => document.getElementById(id), {parseJSON, formatJSON} = ToolboxEditors;
  let english = false, output = null, parsed = null, lastError = null, compact = false;
  const t = (zh, en) => english ? en : zh;
  function status(text, error = false) { $('status').textContent = text; $('status').classList.toggle('error', error); }
  function context(value) {
    document.documentElement.dataset.skin = ['clear-sky', 'warm-workbench', 'rose-white', 'lavender', 'minimal'].includes(value.skin) ? value.skin : 'classic';
    document.documentElement.dataset.theme = value.theme;
    if (value.icon) document.querySelector('header img').src = value.icon;
    english = value.language === 'en'; document.documentElement.lang = english ? 'en' : 'zh-CN';
    document.querySelectorAll('[data-zh]').forEach(node => { node.textContent = english ? node.dataset.en : node.dataset.zh; });
    if (['2', '4', 'tab'].includes(value.jsonIndent) && $('indent').value !== value.jsonIndent) { $('indent').value = value.jsonIndent; if (parsed) run(compact); }
  }
  toolbox.getContext().then(context); toolbox.onContextChanged(context);
  function token(node, key = false) { const span = document.createElement('span'); span.className = key ? 'key' : node.type; span.textContent = node.raw; return span; }
  let frame = 0, expanded = true;
  function clearResult() {
    cancelAnimationFrame(frame); frame = 0;
    $('result').replaceChildren();
  }
  function* tree(node, parent, key, comma = '') {
    if (node.raw !== undefined || !node.children.length) {
      const row = document.createElement('div'); row.className = 'json-row';
      if (key) { row.append(token(key, true), document.createTextNode(': ')); }
      row.append(node.raw !== undefined ? token(node) : document.createTextNode(node.type === 'object' ? '{}' : '[]'), document.createTextNode(comma)); parent.append(row); yield; return;
    }
    const details = document.createElement('details'); details.open = expanded;
    const summary = document.createElement('summary');
    if (key) summary.append(token(key, true), document.createTextNode(': '));
    const object = node.type === 'object'; summary.append(document.createTextNode(object ? '{' : '[')); details.append(summary);
    const children = document.createElement('div');
    details.append(children); parent.append(details); yield;
    for (const [i, child] of node.children.entries()) {
      yield* tree(child.value, children, child.key, i < node.children.length - 1 ? ',' : '');
    }
    const closing = document.createElement('div'); closing.className = 'closing'; closing.textContent = (object ? '}' : ']') + comma; details.append(closing);
  }
  function draw() {
    clearResult(); expanded = true;
    $('result').style.setProperty('--json-indent', $('indent').value === '2' ? '16px' : '32px');
    if (compact) { $('result').textContent = output; return; }
    const rows = tree(parsed.tree, $('result'));
    let batchSize = $('input').value.length <= 8192 ? 2048 : 512;
    function nextBatch() {
      const start = performance.now();
      for (let i = 0; i < batchSize && performance.now() - start < 6; i++) {
        if (rows.next().done) return;
      }
      batchSize = 2048;
      frame = requestAnimationFrame(nextBatch);
    }
    nextBatch();
  }
  function run(minify = false) {
    compact = minify;
    try {
      parsed ??= parseJSON($('input').value); lastError = null;
      const indent = $('indent').value === 'tab' ? '\t' : ' '.repeat(Number($('indent').value));
      output = formatJSON(parsed.tree, indent, compact); draw();
      const duplicates = parsed.duplicates;
      status(duplicates.length ? t(`发现 ${duplicates.length} 个重复键，已全部保留：`, `${duplicates.length} duplicate keys; all preserved: `) + duplicates.slice(0, 10).map(item => JSON.stringify(item.key)).join(', ') : t('有效 JSON，数值精度和键顺序已保留。', 'Valid JSON. Number precision and key order preserved.'));
    } catch (error) {
      parsed = null; output = null; clearResult(); lastError = error.offset ?? 0;
      const before = $('input').value.slice(0, lastError), line = before.split('\n').length, column = before.length - before.lastIndexOf('\n');
      status(t(`第 ${line} 行，第 ${column} 列：`, `Line ${line}, column ${column}: `) + error.message + t('；原文已保留。', '; input preserved.'), true);
    }
  }
  $('input').addEventListener('input', () => {
    toolbox.lifecycle.setDirty(Boolean($('input').value)); output = null; parsed = null; lastError = null; clearResult();
    status(t('点击格式化或压缩处理当前输入。', 'Click Format or Minify to process the input.'));
  });
  $('format').onclick = () => run(false); $('compact').onclick = () => run(true); $('indent').onchange = () => { if (parsed) run(compact); };
  document.addEventListener('keydown', event => {
    if (event.key !== 'Enter' || !event.metaKey || event.altKey || event.ctrlKey || event.shiftKey || event.isComposing) return;
    event.preventDefault();
    if (!event.repeat) $('format').click();
  });
  function expandAll(value) {
    expanded = value;
    $('result').querySelectorAll('details').forEach(node => { node.open = value; });
  }
  $('expand').onclick = () => expandAll(true);
  $('collapse').onclick = () => expandAll(false);
  $('locate').onclick = () => { if (lastError !== null) { $('input').focus(); $('input').setSelectionRange(lastError, Math.min(lastError + 1, $('input').value.length)); } };
  $('copy').onclick = async () => {
    if (output === null) return status(t('请先格式化或压缩当前输入。', 'Format or Minify the current input first.'), true);
    try { await toolbox.clipboard.writeText(output); status(t('已复制完整结果（包含折叠内容）。', 'Full result copied, including folded content.')); }
    catch { status(t('复制失败，请重试。', 'Copy failed. Try again.'), true); }
  };
  $('clear').onclick = () => { $('input').value = ''; output = null; parsed = null; lastError = null; clearResult(); status(''); toolbox.lifecycle.setDirty(false); };
})();
