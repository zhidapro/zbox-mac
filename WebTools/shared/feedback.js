(() => {
  const box = document.createElement('div');
  box.className = 'zbox-feedback';
  box.hidden = true;
  box.setAttribute('role', 'status');
  box.setAttribute('aria-atomic', 'true');
  const icon = document.createElement('span');
  icon.className = 'zbox-feedback-icon';
  icon.setAttribute('aria-hidden', 'true');
  const label = document.createElement('span');
  box.append(icon, label);
  document.body.append(box);

  let timer;
  function hide() {
    clearTimeout(timer);
    box.hidden = true;
    label.textContent = '';
  }
  window.showFeedback = (message, error = false) => {
    clearTimeout(timer);
    icon.textContent = error ? '!' : '✓';
    box.classList.toggle('is-error', error);
    label.textContent = message;
    box.hidden = false;
    timer = setTimeout(hide, 2000);
  };
  window.addEventListener('pagehide', hide);
})();
