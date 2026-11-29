const input = document.getElementById('input');
const result = document.getElementById('result');
function echo({text}) {
  result.textContent = text;
  return {text};
}
document.getElementById('echo').onclick = () => {
  echo({text: input.value});
  window.toolbox.lifecycle.setDirty(false);
};
input.oninput = () => window.toolbox.lifecycle.setDirty(Boolean(input.value));
window.toolbox.actions.register('echo', echo);
