(() => {
  'use strict';
  const $ = id => document.getElementById(id), {parseJSON, formatJSON} = ToolboxEditors;
  let english = false, output = null, parsed = null, lastError = null, compact = false;
  const example = '{"project":{"name":"ZBox","releases":[{"version":"1.0","tools":[{"name":"JSON","features":["format","minify"],"enabled":true}]}]}}';
  let inputRevision = 0, saving = false;
  function updateActions() {
    $('copy').disabled = output === null;
    $('save').disabled = output === null || saving;
  }
  const t = (zh, en) => english ? en : zh;
  function status(text, error = false) { $('status').textContent = text; $('status').classList.toggle('error', error); }
  function context(value) {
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
      row.append(node.raw !== undefined ? token(node) : document.createTextNode(node.type === 'object' ? '{}' : '[]'), document.createTextNode(comma)); parent.append(row); yield; return 1;
    }
    const details = document.createElement('details'); details.open = expanded;
    const summary = document.createElement('summary');
    if (key) summary.append(token(key, true), document.createTextNode(': '));
    const object = node.type === 'object'; summary.append(document.createTextNode(object ? '{' : '[')); details.append(summary);
    const children = document.createElement('div');
    details.append(children); parent.append(details); yield;
    // Keep native disclosure and selection, but skip offscreen layout in wide
    // collections. Count the opening/closing rows as well as the leaf values.
    let lines = 2;
    const size = 64;
    for (let i = 0; i < node.children.length; i += size) {
      const end = Math.min(i + size, node.children.length);
      const block = node.children.length > size * 2 ? document.createElement('div') : children;
      if (block !== children) children.append(block);
      const start = lines;
      for (let j = i; j < end; j++) {
        const child = node.children[j];
        lines += yield* tree(child.value, block, child.key, j < node.children.length - 1 ? ',' : '');
      }
      if (block !== children) {
        block.className = 'json-block';
        block.style.setProperty('--lines', lines - start);
        block.style.setProperty('--folded', end - i);
      }
    }
    const closing = document.createElement('div'); closing.className = 'closing'; closing.textContent = (object ? '}' : ']') + comma; details.append(closing);
    return lines;
  }
  function draw() {
    clearResult(); expanded = true;
    $('result').classList.remove('folded');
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
  function run(minify = false, notify = false) {
    compact = minify;
    try {
      parsed ??= parseJSON($('input').value); lastError = null;
      const indent = $('indent').value === 'tab' ? '\t' : ' '.repeat(Number($('indent').value));
      output = formatJSON(parsed.tree, indent, compact); draw();
      const duplicates = parsed.duplicates;
      if (notify) showFeedback(minify ? t('已压缩', 'Minified') : t('已格式化', 'Formatted'));
      status(duplicates.length ? t(`发现 ${duplicates.length} 个重复键，已全部保留：`, `${duplicates.length} duplicate keys; all preserved: `) + duplicates.slice(0, 10).map(item => JSON.stringify(item.key)).join(', ') : t('有效 JSON，数值精度和键顺序已保留。', 'Valid JSON. Number precision and key order preserved.'));
    } catch (error) {
      if (notify) showFeedback(t('JSON 格式有误', 'Invalid JSON'), true);
      parsed = null; output = null; clearResult(); lastError = error.offset ?? 0;
      const before = $('input').value.slice(0, lastError), line = before.split('\n').length, column = before.length - before.lastIndexOf('\n');
      status(t(`第 ${line} 行，第 ${column} 列：`, `Line ${line}, column ${column}: `) + error.message + t('；原文已保留。', '; input preserved.'), true);
    }
    updateActions();
  }
  function inputChanged() {
    inputRevision++;
    toolbox.lifecycle.setDirty(Boolean($('input').value)); output = null; parsed = null; lastError = null; clearResult();
    status(t('点击格式化或压缩处理当前输入。', 'Click Format or Minify to process the input.'));
    updateActions();
  }
  $('input').addEventListener('input', inputChanged);
  function replaceInput(text) {
    const input = $('input');
    input.value = text;
    input.focus();
    input.setSelectionRange(0, 0);
    input.scrollTop = input.scrollLeft = 0;
    inputChanged();
  }
  $('sample').onclick = () => replaceInput(example);
  const picker = $('jsonFile');
  $('import').onclick = () => {
    inputRevision++;
    picker.value = '';
    picker.click();
  };
  picker.onchange = async () => {
    const file = picker.files[0];
    if (!file) return;
    const revision = ++inputRevision;
    const limit = 2_000_000;
    const tooLarge = () => showFeedback(t('文件超过 200 万字符，请分段导入。', 'File exceeds 2,000,000 characters. Import it in parts.'), true);
    if (!/\.json$/i.test(file.name)) return showFeedback(t('请选择 .json 文件。', 'Choose a .json file.'), true);
    if (file.size > limit * 3 + 3) return tooLarge();
    try {
      const bytes = await file.arrayBuffer();
      if (revision !== inputRevision) return;
      const text = new TextDecoder('utf-8', {fatal: true}).decode(bytes);
      if (text.length > limit) return tooLarge();
      replaceInput(text);
    } catch {
      if (revision === inputRevision) showFeedback(t('读取失败，请选择 UTF-8 编码的 .json 文件。', 'Could not read the file. Choose a UTF-8 .json file.'), true);
    }
  };
  $('format').onclick = () => run(false, true); $('compact').onclick = () => run(true, true); $('indent').onchange = () => { if (parsed) run(compact); };
  document.addEventListener('keydown', event => {
    if (event.key !== 'Enter' || !event.metaKey || event.altKey || event.ctrlKey || event.shiftKey || event.isComposing) return;
    event.preventDefault();
    if (!event.repeat) $('format').click();
  });
  function expandAll(value) {
    expanded = value;
    $('result').classList.toggle('folded', !value);
    $('result').querySelectorAll('details').forEach(node => { node.open = value; });
  }
  $('expand').onclick = () => expandAll(true);
  $('collapse').onclick = () => expandAll(false);
  $('locate').onclick = () => { if (lastError !== null) { $('input').focus(); $('input').setSelectionRange(lastError, Math.min(lastError + 1, $('input').value.length)); } };
  $('copy').onclick = async () => {
    const text = output;
    if (text === null) return;
    try {
      await toolbox.clipboard.writeText(text);
      if (text === output) showFeedback(t('已复制', 'Copied'));
    } catch {
      if (text === output) showFeedback(t('复制失败，请重试。', 'Copy failed. Try again.'), true);
    }
  };
  $('save').onclick = async () => {
    const text = output;
    if (text === null || saving) return;
    saving = true;
    updateActions();
    try {
      await saveTextExport('result.json', text);
      if (text === output) showFeedback(t('已保存', 'Saved'));
    } catch (error) {
      if (text === output && error.code !== 'cancelled') showFeedback(t('保存失败，请重试。', 'Save failed. Try again.'), true);
    } finally {
      saving = false;
      updateActions();
    }
  };
  $('clear').onclick = () => { replaceInput(''); status(''); };
})();
