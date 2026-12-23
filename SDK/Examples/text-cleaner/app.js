const bridge = window.toolbox;
const input = document.querySelector('#input');
const result = document.querySelector('#result');
const copy = document.querySelector('#copy');
const statusText = document.querySelector('output');
let english = false;

function display(context) {
  english = context.language === 'en';
  document.documentElement.lang = context.language;
  document.documentElement.dataset.theme = context.theme;
  document.querySelector('h1').textContent = english ? 'Text Cleaner' : '文本整理';
  document.querySelector('#before').textContent = english ? 'Original' : '原文';
  document.querySelector('#after').textContent = english ? 'Result' : '整理结果';
  document.querySelector('#clear').textContent = english ? 'Clear' : '清空';
  copy.textContent = english ? 'Copy result' : '复制结果';
  input.placeholder = english ? 'Paste text here' : '在这里粘贴文字';
  document.querySelector('#hint').textContent = english ? 'Trims each line and collapses blank lines.' : '自动去除行首尾空白，合并连续空行。';
}

function format() {
  result.value = input.value.split('\n').map(line => line.trim()).join('\n').replace(/\n{3,}/g, '\n\n').trim();
  copy.disabled = !result.value;
  statusText.textContent = '';
}

input.addEventListener('input', format);
document.querySelector('#clear').onclick = () => { input.value = ''; format(); input.focus(); };
copy.onclick = async () => {
  try {
    await bridge.clipboard.writeText(result.value);
    statusText.textContent = english ? 'Copied' : '已复制';
  } catch {
    result.select();
    statusText.textContent = english ? 'Use the system copy shortcut' : '已选中结果，请使用系统复制快捷键';
  }
};
bridge.onContextChanged(display);
bridge.getContext().then(display);
