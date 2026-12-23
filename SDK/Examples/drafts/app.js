const bridge = window.toolbox;
const draft = document.querySelector('#draft');
const save = document.querySelector('#save');
const output = document.querySelector('output');
const key = 'drafts/current.txt';
let english = false;
let preferences = {};
let saved = '';
let writable = false;
let saving = false;
let grants = [];

function refresh() {
  const title = preferences.title || (english ? 'Local Draft' : '本地草稿');
  document.querySelector('h1').textContent = title;
  document.querySelector('#count').textContent = preferences.count === false ? '' :
    Array.from(draft.value).length + (english ? ' characters' : ' 字');
  draft.setAttribute('aria-label', title);
  draft.style.fontSize = (preferences.size || 16) + 'px';
  draft.style.fontFamily = preferences.font === 'Monospace' ? 'monospace' : 'system-ui';
  save.disabled = saving || !writable || !grants.includes('storage.writeText') || draft.value === saved;
  document.querySelector('#export').disabled = !grants.includes('file.export');
  document.querySelector('#settings').disabled = !grants.includes('settings.open');
}

function display(context) {
  english = context.language === 'en';
  document.documentElement.lang = context.language;
  document.documentElement.dataset.theme = context.theme;
  save.textContent = english ? 'Save' : '保存';
  document.querySelector('#settings').textContent = english ? 'Settings' : '设置';
  document.querySelector('#export').textContent = english ? 'Export text' : '导出文本';
  draft.placeholder = english ? 'Start writing here' : '写点什么…';
  refresh();
}

function edited() {
  const dirty = draft.value !== saved;
  bridge.lifecycle.setDirty(dirty).catch(() => {});
  output.textContent = dirty ? (english ? 'Unsaved' : '未保存') : '';
  refresh();
}

draft.addEventListener('input', edited);
save.onclick = async () => {
  const snapshot = draft.value;
  saving = true;
  refresh();
  try {
    await bridge.storage.writeText(key, snapshot);
    saved = snapshot;
    edited();
    if (draft.value === saved) output.textContent = english ? 'Saved' : '已保存';
  } catch (error) {
    output.textContent = ['too_large', 'quota_exceeded'].includes(error.code)
      ? (english ? 'Storage limit reached. Export instead.' : '超过存储限额，请导出文本。')
      : (english ? 'Could not save. Check permissions.' : '未保存，请检查权限。');
  } finally { saving = false; refresh(); }
};
document.querySelector('#settings').onclick = async () => {
  try { await bridge.settings.open(); }
  catch { output.textContent = english ? 'Open settings in My light apps.' : '请从「我的轻应用」打开设置。'; }
};
document.querySelector('#export').onclick = async () => {
  try {
    await exportText('draft.txt', draft.value);
    output.textContent = english ? 'Exported a copy' : '已导出副本';
  } catch (error) {
    output.textContent = error.code === 'cancelled' ? (english ? 'Cancelled' : '已取消') :
      (english ? 'Could not export. Check permissions.' : '未能导出，请检查权限。');
  }
};

bridge.onContextChanged(display);
bridge.capabilities.onChanged(value => { grants = value; refresh(); });
bridge.settings.onChanged(value => { preferences = value; refresh(); });
async function start() {
  display(await bridge.getContext());
  grants = await bridge.capabilities.get();
  preferences = await bridge.settings.get().catch(() => ({}));
  try {
    draft.value = saved = await bridge.storage.readText(key) ?? '';
    writable = true;
  } catch {
    // A failed read is different from an empty file. Avoid overwriting the previous draft.
    output.textContent = english ? 'Could not read the draft. Edits are temporary.' : '未能读取草稿，本次编辑仅临时保留。';
  }
  draft.disabled = false;
  draft.focus();
  refresh();
}
start().catch(() => { output.textContent = '打开失败 / Could not open'; });
