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

  const toolbar = document.querySelector('main > .toolbar');
  const header = document.querySelector('main > header, body > header');
  function positionFeedback() {
    if (box.hidden) return;
    // Without a toolbar, align with the workspace so header labels stay clear.
    const center = toolbar && !toolbar.hidden
      ? toolbar.getBoundingClientRect().bottom + 10
      : document.querySelector('main > header ~ :not([hidden]), body > header + main')?.getBoundingClientRect().top;
    box.style.setProperty('--feedback-center', Math.max(center ?? 0, box.offsetHeight / 2 + 8) + 'px');
  }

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
    positionFeedback();
    timer = setTimeout(hide, 2000);
  };
  const layout = new ResizeObserver(positionFeedback);
  if (toolbar) layout.observe(toolbar);
  if (header) layout.observe(header);
  window.addEventListener('resize', positionFeedback);
  window.addEventListener('scroll', positionFeedback);
  window.addEventListener('pagehide', hide);
})();
