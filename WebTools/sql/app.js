(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const input = $('input'), result = $('result'), modes = ['format','compact','clean'];
  let english = false, output = '', mode = '', error = null, notice = null, saving = false;
  const exampleSQL = `-- 已支付订单，按地区汇总
select region, count(*) as orders
from sales where status = 'paid'
and note <> '--' group by region
order by orders desc;`;
  let inputRevision = 0;
  const t = (zh, en) => english ? en : zh;
  const labels = [...document.querySelectorAll('[data-en]')].map(node => [node, node.textContent]);

  function paint(node, text) {
    // Avoid allocating a DOM element per token for a large paste.
    if (text.length > 32000) { node.textContent = text; return; }
    const fragment = document.createDocumentFragment();
    for (const token of SQL.tokenize(text)) {
      if (['keyword','number','string','comment'].includes(token.type)) {
        const span = document.createElement('span');
        span.className = token.type; span.textContent = token.raw; fragment.append(span);
      } else fragment.append(document.createTextNode(token.raw));
    }
    node.replaceChildren(fragment);
  }

  function lineNumbers(node, text) {
    const count = text.split('\n').length;
    node.textContent = Array.from({length:count}, (_, i) => i + 1).join('\n');
    return count;
  }
  function syncInput() {
    $('highlight').scrollTop = $('ig').scrollTop = input.scrollTop;
    $('highlight').scrollLeft = input.scrollLeft;
  }
  function diagnosticMessage(message) {
    if (english) return message;
    const expected = message.match(/^Expected:? (?:an? )?(expression|identifier|end of statement), found: (.+)$/i);
    if (expected) {
      const what = {expression:'表达式',identifier:'标识符','end of statement':'语句结束符'}[expected[1].toLowerCase()];
      return expected[2] === 'EOF' ? '语句末尾缺少' + what : expected[2] + ' 前缺少' + what;
    }
    if (message.includes('Unterminated string')) return '字符串未闭合';
    if (message.includes('multi-line comment')) return '块注释未闭合';
    return message;
  }
  function refresh() {
    const actionable = Boolean(input.value.trim());
    for (const id of modes) $(id).disabled = !actionable;
    $('copy').disabled = !output;
    $('save').disabled = !output || saving;
    $('mode').textContent = mode ? $(mode).querySelector('span')?.textContent || $(mode).textContent : '';
    $('count').textContent = input.value.length + t(' 字符',' chars');
    $('locate').hidden = !error || error.start == null;
    $('diagnostic').className = error ? 'bad' : '';
    let diagnostic = t('标准 SQL','Standard SQL');
    if (error?.start != null) {
      const rows = input.value.slice(0,error.start).split('\n');
      const col = Array.from(rows.at(-1)).length + 1;
      diagnostic = t('第 '+rows.length+' 行，第 '+col+' 列','Line '+rows.length+', column '+col)+' · '+diagnosticMessage(error.message);
    } else if (error) {
      diagnostic = error.message === 'input_limit'
        ? t('输入超过 512,000 个字符，请分段处理。','Input exceeds 512,000 characters. Process it in parts.')
        : t('处理结果过长，请分段处理。','Output is too long. Process the input in parts.');
    }
    $('diagnostic').textContent = diagnostic;
    result.className = output ? '' : 'idle';
    if (!output) {
      result.textContent = error ? t('修正原文后，再次处理','Correct the input and try again') : t('处理后的 SQL 将显示在这里','Processed SQL will appear here');
      $('og').textContent = '';
    }
    $('lines').textContent = output ? output.split('\n').length + t(' 行',' lines') : '';
    const status = notice || (error ? ['处理失败','Processing failed','bad'] : mode ? (output ? ['处理完成','Done','ok'] : ['没有可输出的 SQL','No SQL to output','']) : ['等待处理','Waiting for input','']);
    $('status').textContent = t(status[0],status[1]); $('status').className = status[2];
  }
  function run(id) {
    output = ''; mode = ''; error = notice = null;
    try {
      output = SQL.process(input.value,id,$('casing').value,$('indent').value);
      mode = id;
      if (output) { paint(result,output); lineNumbers($('og'),output); }
    } catch (failure) { error = failure; }
    result.scrollTop = result.scrollLeft = $('og').scrollTop = 0;
    refresh();
  }
  for (const id of modes) $(id).onclick = () => run(id);
  document.addEventListener('keydown', event => {
    if (!event.metaKey || event.key !== 'Enter' || event.shiftKey || event.altKey || event.ctrlKey || event.isComposing) return;
    event.preventDefault();
    if (!event.repeat) $('format').click();
  });
  function inputChanged() {
    inputRevision++;
    output = mode = ''; error = notice = null;
    paint($('highlight'),input.value);
    if (input.value.length <= SQL.maxInput) lineNumbers($('ig'),input.value);
    else $('ig').textContent = '';
    syncInput(); refresh();
    toolbox.lifecycle.setDirty(Boolean(input.value));
  }
  input.oninput = inputChanged;
  function replaceInput(sql) {
    input.value = sql;
    input.focus();
    input.setSelectionRange(0,0);
    input.scrollTop = input.scrollLeft = 0;
    inputChanged();
  }
  $('sample').onclick = () => replaceInput(exampleSQL);
  const picker = $('sqlFile');
  $('importSQL').onclick = () => {
    inputRevision++;
    picker.value = '';
    picker.click();
  };
  picker.onchange = async () => {
    const file = picker.files[0];
    if (!file) return;
    const revision = ++inputRevision;
    const tooLarge = ['文件超过 512,000 个字符，请分段导入。','File exceeds 512,000 characters. Import it in parts.','bad'];
    if (!/\.sql$/i.test(file.name)) {
      notice = ['请选择 .sql 文件','Choose a .sql file','bad'];
    } else if (file.size > SQL.maxInput * 4 + 3) {
      notice = tooLarge;
    } else {
      try {
        const bytes = await file.arrayBuffer();
        if (revision !== inputRevision) return;
        const text = new TextDecoder('utf-8', {fatal:true}).decode(bytes).replace(/\r\n?/g,'\n');
        if (text.length <= SQL.maxInput) { replaceInput(text); return; }
        notice = tooLarge;
      } catch {
        if (revision !== inputRevision) return;
        notice = ['读取失败，请选择 UTF-8 编码的 .sql 文件。','Could not read the file. Choose a UTF-8 .sql file.','bad'];
      }
    }
    refresh();
  };
  input.onscroll = syncInput;
  result.onscroll = () => { $('og').scrollTop = result.scrollTop; };
  $('locate').onclick = () => {
    if (error?.start == null) return;
    input.focus(); input.setSelectionRange(error.start,error.end);
    input.scrollTop = Math.max(0,(input.value.slice(0,error.start).split('\n').length - 2) * 25);
  };

  async function exportSQL(text) {
    const bytes = new TextEncoder().encode(text);
    const transfer = await toolbox.transfer.begin(bytes.length);
    try {
      for (let offset = 0; offset < bytes.length; offset += 24576) {
        const chunk = bytes.subarray(offset,offset+24576);
        await toolbox.transfer.append({id:transfer,offset,data:btoa(String.fromCharCode(...chunk))});
      }
      if (toolbox.files.saveExport) return await toolbox.files.saveExport('query.sql',transfer);
      // Earlier compatible hosts expose a directory picker with collision-safe filenames.
      await toolbox.files.chooseExportDirectory();
      try { return await toolbox.files.writeExport('query.sql',transfer); }
      finally { await toolbox.files.finishExport(); }
    } finally { await toolbox.transfer.discard(transfer); }
  }
  $('save').onclick = async () => {
    const text = output;
    if (!text || saving) return;
    saving = true; refresh();
    try {
      const name = await exportSQL(text);
      if (output === text) notice = ['已保存 '+name,'Saved '+name,'ok'];
    } catch (failure) {
      if (output === text) notice = failure.code === 'cancelled' ? ['已取消保存','Save cancelled',''] : ['保存失败，请重试','Save failed. Try again.','bad'];
    } finally { saving = false; refresh(); }
  };
  $('copy').onclick = async () => {
    const text = output;
    if (!text) return;
    try {
      await toolbox.clipboard.writeText(text);
      if (text === output) notice = ['已复制处理结果','Result copied','ok'];
    } catch { if (text === output) notice = ['复制失败，请重试','Copy failed. Try again.','bad']; }
    refresh();
  };
  const prefKey = 'preferences/format.json';
  let preferenceChanged = false, write = Promise.resolve();
  function updateFormat() { if (mode === 'format') run('format'); }
  for (const id of ['casing','indent']) $(id).onchange = () => {
    preferenceChanged = true;
    const json = JSON.stringify({casing:$('casing').value,indent:$('indent').value});
    write = write.then(() => toolbox.storage.writeText(prefKey,json)).catch(() => {
      notice = ['未能保存格式偏好','Could not save format preferences','bad']; refresh();
    });
    updateFormat();
  };
  toolbox.storage.readText(prefKey).then(raw => {
    if (!raw || preferenceChanged) return;
    const prefs = JSON.parse(raw);
    for (const id of ['casing','indent']) if ([...$(id).options].some(o => o.value === prefs[id])) $(id).value = prefs[id];
    updateFormat();
  }).catch(() => {});
  function context(value) {
    english = value.language === 'en';
    document.documentElement.lang = english ? 'en' : 'zh-CN';
    document.documentElement.dataset.skin = value.skin || 'classic';
    document.documentElement.dataset.theme = value.theme;
    if (value.icon) $('icon').src = value.icon;
    for (const [node,zh] of labels) node.textContent = t(zh,node.dataset.en);
    input.placeholder = t('输入或粘贴标准 SQL…','Type or paste standard SQL…');
    input.setAttribute('aria-label',t('SQL 原文','SQL input')); refresh();
  }
  lineNumbers($('ig'),''); refresh();
  toolbox.getContext().then(context); toolbox.onContextChanged(context);
})();
