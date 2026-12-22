(() => {
  'use strict';

  const $ = id => document.getElementById(id);
  const all = selector => Array.from(document.querySelectorAll(selector));
  const systemZone = () => Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  const selected = (attr, value) => all('[' + attr + ']').forEach(el =>
    el.setAttribute('aria-pressed', el.getAttribute(attr) === value));
  const T = Timestamp;
  let english = false, mode = 'single', unit = 's', zoneName = 'local', zone = systemZone();
  const t = (zh, en) => english ? en : zh;
  const labels = all('[data-en]').map(el => [el, el.textContent]);
  const titles = all('[data-title]').map(el => [el, el.title]);
  const names = all('[data-label]').map(el => [el, el.getAttribute('aria-label')]);

  function icon(name, size = 16) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const use = document.createElementNS(svg.namespaceURI, 'use');
    use.setAttribute('href', '#icon-' + name);
    svg.setAttribute('class', 'icon');
    svg.setAttribute('aria-hidden', 'true');
    svg.setAttribute('width', size);
    svg.setAttribute('height', size);
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.append(use);
    return svg;
  }

  function units(id, value, auto = false) {
    const choices = [new Option(t('秒 (s)', 'Seconds (s)'), 's'), new Option(t('毫秒 (ms)', 'Milliseconds (ms)'), 'ms')];
    if (auto) choices.unshift(new Option(t('自动识别', 'Auto'), 'auto'));
    $(id).replaceChildren(...choices);
    $(id).value = value;
  }

  async function copy(text) {
    if (!text) return;
    try {
      await toolbox.clipboard.writeText(text);
      showFeedback(t('已复制', 'Copied'));
    } catch {
      showFeedback(t('复制失败，请重试', 'Copy failed. Try again.'), true);
    }
  }

  function copyButton(label, text, drawIcon = true) {
    const button = document.createElement('button');
    button.className = 'plain square push';
    button.title = t('复制', 'Copy ') + label;
    button.setAttribute('aria-label', button.title);
    if (drawIcon) button.append(icon('copy'));
    button.onclick = () => copy(text);
    return button;
  }

  function row([label, value]) {
    const el = document.createElement('div');
    el.className = 'format';
    const name = document.createElement('span'), code = document.createElement('code');
    name.textContent = label;
    code.textContent = value;
    el.append(name, code, copyButton(label, value));
    return el;
  }

  // The clock is independent of the instant being edited.
  let now = Date.now(), paused = false, clockTimer, lastSecond;
  for (let i = 0; i < 60; i++) {
    const line = document.createElementNS('http://www.w3.org/2000/svg', 'line');
    line.setAttribute('class', i % 5 ? 'tick' : 'major');
    line.setAttribute('transform', 'rotate(' + 6 * i + ' 60 60)');
    line.setAttribute('x1', 60);
    line.setAttribute('x2', 60);
    line.setAttribute('y1', 7.5);
    line.setAttribute('y2', i % 5 ? 10 : 13.8);
    $('ticks').append(line);
  }

  function tick() {
    if (!paused) now = Date.now();
    const seconds = Math.floor(now / 1000);
    $('stampNow').textContent = unit === 's' ? seconds : now;
    if (seconds !== lastSecond) {
      lastSecond = seconds;
      const p = T.parts(now, zone);
      const hand = (id, angle) => $(id).setAttribute('transform', 'rotate(' + angle + ' 60 60)');
      hand('hour', 30 * (p.h % 12) + p.i / 2 + p.s / 120);
      hand('minute', 6 * p.i + p.s / 10);
      hand('second', 6 * p.s);
      const day = t('星期' + '日一二三四五六'[p.weekday], ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'][p.weekday]);
      $('nowDate').textContent = T.date(now, zone).slice(0, 19) + '   ' + day + '   UTC' + T.offset(now, zone);
      if (instant !== null && $('relative')) $('relative').textContent = relative();
    }
    if (!paused) clockTimer = setTimeout(tick, unit === 'ms' ? 64 : 1002 - now % 1000);
  }

  function refreshClock() {
    clearTimeout(clockTimer);
    lastSecond = null;
    if (!document.hidden) tick();
  }

  function clockControls() {
    selected('data-live', unit);
    $('pause').replaceChildren(icon(paused ? 'play' : 'pause', 15), paused ? t('继续', 'Resume') : t('暂停', 'Pause'));
    $('indicator').textContent = paused ? t('已暂停', 'Paused') : t('实时', 'Live');
    $('indicator').classList.toggle('paused', paused);
    refreshClock();
  }

  $('pause').onclick = () => { paused = !paused; clockControls(); };
  $('copyNow').onclick = () => copy($('stampNow').textContent);
  all('[data-live]').forEach(b => b.onclick = () => { unit = b.dataset.live; clockControls(); });
  document.addEventListener('visibilitychange', refreshClock);
  window.addEventListener('pagehide', () => clearTimeout(clockTimer));

  let instant = null, source = 'stamp', formats = [];
  const stamp = $('stamp'), dateText = $('dateText');

  function relative() {
    const seconds = Math.floor(Math.abs(now - instant) / 1000);
    if (seconds < 2) return t('现在', 'Now');
    const [scale, zh, en] = seconds < 60 ? [1, '秒', 'second'] : seconds < 3600 ? [60, '分钟', 'minute'] :
      seconds < 86400 ? [3600, '小时', 'hour'] : [86400, '天', 'day'];
    const n = Math.floor(seconds / scale), future = instant > now;
    const amount = n + ' ' + en + (n > 1 ? 's' : '');
    return t(n + ' ' + zh + (future ? '后' : '前'), future ? 'in ' + amount : amount + ' ago');
  }

  function renderSingle(error = '') {
    const ok = instant !== null;
    updateZoneLabel();
    $('copyAll').disabled = !ok;
    for (const input of [stamp, dateText]) {
      const invalid = !!error && input.id === source;
      input.parentElement.classList.toggle('invalid', invalid);
      input.setAttribute('aria-invalid', invalid);
      input.nextElementSibling.disabled = !ok;
    }
    $('empty').hidden = ok;
    $('formats').hidden = !ok;
    $('status').classList.toggle('error', !!error);
    $('status').replaceChildren(icon(error ? 'warn' : 'info', 14), error ||
      t('编辑任意一侧即可自动转换，粘贴时自动识别 10 位秒或 13 位毫秒。', 'Edit either field to convert. Paste 10 digits for seconds or 13 for milliseconds.'));
    if (ok) {
      const rel = document.createElement('span');
      rel.className = 'push';
      rel.id = 'relative';
      $('status').append(rel);
      rel.textContent = relative();
    } else {
      $('emptyTitle').textContent = error ? t('无法转换', 'Unable to convert') : t('等待输入', 'Waiting for input');
      $('emptyHint').textContent = error ? t('修正上方标出的输入后，结果会自动更新。', 'Correct the highlighted input to update the results.') :
        t('输入时间戳或日期时间，也可以点击「填入当前」。', 'Enter a timestamp or date, or click “Use now”.');
    }
    $('formats').replaceChildren(...formats.map(row));
  }

  // Preserve the field being typed, including partial dates and explicit UTC offsets.
  function convert(field, detect = false) {
    source = field;
    const isStamp = source === 'stamp', value = $(source).value.trim();
    const other = isStamp ? dateText : stamp;
    other.value = '';
    instant = null;
    formats = [];
    if (!value) return renderSingle();
    // Short values around the epoch can use either unit. Keep the user's choice.
    if (detect && /^[+-]?(?:\d{10}|\d{13}|\d+\.\d+)$/.test(value)) $('unit').value = T.detectUnit(value);
    const seconds = $('unit').value === 's';
    try {
      const ms = isStamp ? T.fromStamp(value, $('unit').value) : T.fromDate(value, zone);
      const local = T.dateForInput(ms, zone, !seconds);
      formats = [
        seconds ? [t('毫秒时间戳', 'Milliseconds'), T.stamp(ms, 'ms')] : [t('秒时间戳', 'Seconds'), T.stamp(ms)],
        [t('UTC 时间', 'UTC time'), T.date(ms, 'UTC')],
        ['ISO 8601', T.iso(ms, zone)], ['RFC 2822', T.rfc(ms, zone)]
      ];
      other.value = isStamp ? local : T.stamp(ms, $('unit').value);
      instant = ms;
    } catch (error) {
      return renderSingle(error.message);
    }
    renderSingle();
  }

  function setInstant(ms) {
    stamp.value = ms === null ? '' : T.stamp(ms, $('unit').value);
    convert('stamp');
  }

  stamp.oninput = e => convert('stamp', e.inputType === 'insertFromPaste' || e.inputType === 'insertFromDrop' ||
    e.data?.length > 1 || /^[+-]?\d{13}$/.test(stamp.value));
  dateText.oninput = () => convert('dateText');
  $('unit').onchange = () => instant === null ? convert(source) : setInstant(instant);
  for (const input of [stamp, dateText]) input.onkeydown = e => {
    if (e.key === 'Enter' && !e.isComposing && instant !== null) setInstant(instant);
  };
  all('[data-copy]').forEach(el => el.onclick = () => copy($(el.dataset.copy).value));
  $('copyAll').onclick = () => copy(formats.map(pair => pair.join('\t')).join('\n'));

  const input = $('batchInput'), out = $('out');
  let reverse = false, values = [], firstBad = -1, roundTrip = null, batchTask;
  // Keep all text and accessible buttons in the document. Only instantiate the
  // SVG glyphs when a block approaches the viewport.
  const copyIcons = new IntersectionObserver(entries => {
    for (const {target, isIntersecting} of entries) {
      if (!isIntersecting || !target.isConnected) continue;
      copyIcons.unobserve(target);
      target.querySelectorAll('button:empty').forEach(button => button.append(icon('copy')));
    }
  }, {root: out, rootMargin: '600px 0px'});

  function direction(dateFirst, newUnit) {
    reverse = dateFirst;
    const dateLabel = t('日期时间', 'Date and time'), stampLabel = t('时间戳', 'Timestamp');
    $('batchLabel').textContent = reverse ? dateLabel : stampLabel;
    $('batchTarget').textContent = reverse ? stampLabel : dateLabel;
    units('batchUnit', newUnit, !reverse);
    input.placeholder = reverse ? t('每行输入一个日期时间', 'Enter one date per line') :
      t('每行输入一个时间戳', 'Enter one timestamp per line');
  }

  function sync() {
    $('lines').scrollTop = input.scrollTop;
    if (out.scrollTop !== input.scrollTop) out.scrollTop = input.scrollTop;
  }
  input.onscroll = sync;
  out.onscroll = () => {
    if (out.scrollTop !== input.scrollTop) input.scrollTop = out.scrollTop;
  };

  function updateBatch() {
    clearTimeout(batchTask);
    copyIcons.disconnect();
    const raw = input.value, choice = $('batchUnit').value;
    const count = $('count');
    values = [];
    firstBad = -1;
    $('copyBatch').disabled = true;
    $('switch').disabled = false;
    $('locate').hidden = true;
    out.replaceChildren();
    $('lines').textContent = '1';
    if (!raw.trim()) {
      const placeholder = document.createElement('span');
      placeholder.className = 'placeholder';
      placeholder.textContent = t('转换结果将逐行显示', 'Results appear here, one per line');
      out.append(placeholder);
      count.textContent = t('粘贴多行内容即可自动转换。', 'Paste multiple lines to convert them automatically.');
      return;
    }
    // Keep every result selectable, but let WebKit skip layout of offscreen blocks.
    const lines = raw.split('\n', 10001);
    if (lines.length > 10000) {
      count.textContent = t('每次最多转换 10,000 行，请分批输入。', 'Convert up to 10,000 lines at a time.');
      $('switch').disabled = true;
      return;
    }
    $('lines').textContent = lines.map((_, i) => i + 1).join('\n');
    // Reserve the complete scroll range up front. Replacing a long result with
    // only its first block would scroll both panes back to the top during edits.
    const blockSize = 200;
    const blocks = Array.from({length: Math.ceil(lines.length / blockSize)}, (_, i) => {
      const block = document.createElement('div');
      block.className = 'outBlock';
      block.style.setProperty('--rows', Math.min(blockSize, lines.length - i * blockSize));
      return block;
    });
    out.append(...blocks);
    sync();
    let success = 0, failed = 0;
    function chunk() {
      const end = Math.min(values.length + blockSize, lines.length);
      const block = blocks[values.length / blockSize];
      for (let i = values.length; i < end; i++) {
        const text = lines[i].trim(), div = document.createElement('div'), number = document.createElement('small');
        div.className = 'outLine';
        number.textContent = i + 1;
        div.append(number);
        let value = '';
        if (text) {
          try {
            const u = choice === 'auto' ? T.detectUnit(text) : choice;
            value = reverse ? T.stamp(T.fromDate(text, zone), u) : T.dateForInput(T.fromStamp(text, u), zone, u === 'ms');
            div.append(value, copyButton(t('第 ' + (i + 1) + ' 行', 'row ' + (i + 1)), value, block === blocks[0]));
            success++;
          } catch (error) {
            failed++;
            if (firstBad < 0) firstBad = i;
            div.classList.add('error');
            div.append(error.message);
          }
        }
        values.push(value);
        block.append(div);
      }
      if (block !== blocks[0]) copyIcons.observe(block);
      if (end < lines.length) {
        $('switch').disabled = true;
        count.textContent = t('正在转换 ', 'Converting ') + end + ' / ' + lines.length;
        batchTask = setTimeout(chunk, 0);
        return;
      }
      sync();
      count.textContent = t('成功 ' + success + ' 行', success + ' converted');
      const info = document.createElement('span');
      if (failed) {
        const errors = document.createElement('span');
        errors.textContent = t('失败 ' + failed + ' 行', failed + ' failed');
        errors.className = 'error';
        count.append(errors);
        info.textContent = t('复制时错误行留空', 'Invalid rows are copied as blank lines');
      } else {
        info.textContent = t('复制时保留空行', 'Blank lines are preserved');
      }
      count.append(info);
      $('switch').disabled = false;
      $('locate').hidden = !failed;
      $('copyBatch').disabled = success === 0;
    }
    chunk();
  }

  $('locate').onclick = () => {
    if (firstBad < 0) return;
    const lines = input.value.split('\n');
    const index = lines.slice(0, firstBad).reduce((n, line) => n + line.length + 1, 0);
    input.focus();
    input.setSelectionRange(index, index + lines[firstBad].length);
    input.scrollTop = Math.max(0, firstBad * 29 - 58);
    sync();
  };
  input.oninput = $('batchUnit').onchange = () => {
    roundTrip = null;
    updateBatch();
  };
  $('copyBatch').onclick = () => copy(values.join('\n'));
  $('switch').onclick = () => {
    // An immediate second reversal restores invalid lines and mixed units too.
    const outgoing = {input:input.value, unit:$('batchUnit').value};
    const restore = roundTrip && roundTrip.text === outgoing.input && roundTrip.otherUnit === outgoing.unit && roundTrip.zone === zone;
    // A paste in the wrong direction has no results. Reinterpret the original lines.
    const next = restore ? roundTrip.input : values.some(Boolean) ? values.join('\n') : outgoing.input;
    const nextUnit = restore ? roundTrip.unit : outgoing.unit === 'auto' ? unit : outgoing.unit;
    direction(!reverse, nextUnit);
    input.value = next;
    roundTrip = {...outgoing, text:next, otherUnit:nextUnit, zone};
    updateBatch();
  };
  $('sample').onclick = () => {
    roundTrip = null;
    input.value = reverse ? '2026-12-20 08:00:00\n2026-12-20 09:30:00.125\n2026-02-30 10:00:00\n2026-12-20 10:08:36\n2026-12-20T02:15:00Z\n2026-12-20 12:00:00' :
      '1797724800\n1797730200125\n1797730x42\n1797732516\n1797732900000\n1797739200';
    if (!reverse) $('batchUnit').value = 'auto';
    updateBatch();
  };

  const snippets = [
   ['JavaScript', 'Math.floor(Date.now() / 1000)', 'Date.now()'],
   ['Python', 'int(time.time())', 'time.time_ns() // 1_000_000'],
   ['Swift', 'Int64(Date().timeIntervalSince1970)', 'Int64(Date().timeIntervalSince1970 * 1000)'],
   ['Go', 'time.Now().Unix()', 'time.Now().UnixMilli()'],
   ['Java', 'Instant.now().getEpochSecond()', 'System.currentTimeMillis()'],
   ['MySQL', 'SELECT UNIX_TIMESTAMP();', 'SELECT FLOOR(UNIX_TIMESTAMP(NOW(3)) * 1000);'],
   ['Ruby', 'Time.now.to_i', '(Time.now.to_r * 1000).floor'],
   ['PHP', 'time()', '(int) (microtime(true) * 1000)'],
   ['C#', 'DateTimeOffset.UtcNow.ToUnixTimeSeconds()', 'DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()'],
   ['Dart', 'DateTime.now().millisecondsSinceEpoch ~/ 1000', 'DateTime.now().millisecondsSinceEpoch'],
   ['Rust', 'SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs()', 'SystemTime::now().duration_since(UNIX_EPOCH)?.as_millis()'],
   ['Kotlin', 'Instant.now().epochSecond', 'Instant.now().toEpochMilli()'],
   ['Shell', 'date +%s',"python3 -c 'import time; print(time.time_ns() // 1000000)'"]
  ];
  function drawCode() {
    const col = $('codeUnit').value === 's' ? 1 : 2;
    $('examples').replaceChildren(...snippets.map(example => row([example[0], example[col]])));
  }
  $('codeUnit').onchange = drawCode;

  function setMode(next) {
    mode = next;
    selected('data-mode', mode);
    for (const id of ['single', 'batch', 'code']) $(id).hidden = id !== mode;
    $('rightTools').hidden = mode === 'code';
    updateZoneLabel();
    if (mode === 'batch') sync();
  }
  all('[data-mode]').forEach(button => button.onclick = () => setMode(button.dataset.mode));
  $('clear').onclick = () => {
    if (mode === 'batch') {
      roundTrip = null;
      input.value = '';
      updateBatch();
      input.focus();
    } else {
      setInstant(null);
      stamp.focus();
    }
  };
  $('fill').onclick = $('stampNow').onclick = () => {
    const ms = unit === 's' ? Math.floor(now / 1000) * 1000 : now;
    if (mode === 'batch') {
      const target = $('batchUnit').value;
      const value = reverse ? T.dateForInput(ms, zone, unit === 'ms') : T.stamp(ms, target === 'auto' ? unit : target);
      roundTrip = null;
      input.value += (input.value && !input.value.endsWith('\n') ? '\n' : '') + value;
      updateBatch();
      input.focus();
      input.setSelectionRange(input.value.length, input.value.length);
      input.scrollTop = input.scrollHeight;
      sync();
    } else {
      setMode('single');
      $('unit').value = unit;
      setInstant(ms);
    }
  };

  let trigger = null;
  function closePopup(restore = false) {
    if (!trigger) return;
    $(trigger.getAttribute('aria-controls')).hidden = true;
    trigger.setAttribute('aria-expanded', 'false');
    if (restore) trigger.focus({preventScroll:true});
    trigger = null;
  }

  function positionPopup() {
    if (!trigger) return;
    const pop = $(trigger.getAttribute('aria-controls'));
    const rect = trigger.getBoundingClientRect();
    pop.style.left = Math.max(8, Math.min(innerWidth - pop.offsetWidth - 8, rect.right - pop.offsetWidth)) + 'px';
    pop.style.top = Math.max(8, Math.min(innerHeight - pop.offsetHeight - 8, rect.bottom + 6)) + 'px';
  }

  function openPopup(button) {
    const toggle = trigger === button;
    closePopup();
    if (toggle) return false;
    trigger = button;
    trigger.setAttribute('aria-expanded', 'true');
    $(trigger.getAttribute('aria-controls')).hidden = false;
    return true;
  }
  document.addEventListener('pointerdown', e => {
    if (trigger && !trigger.contains(e.target) && !e.target.closest('.popup')) closePopup();
  });
  document.addEventListener('keydown', e => {
    if (e.key === 'Escape' && !e.isComposing && trigger) {
      e.preventDefault();
      closePopup(true);
    }
  });
  document.addEventListener('focusin', e => {
    if (trigger && e.target !== trigger && !e.target.closest('.popup')) closePopup();
  });
  window.addEventListener('resize', positionPopup);

  const cities = {
    'Asia/Shanghai':'上海', 'UTC':'协调世界时', 'Asia/Hong_Kong':'香港', 'Asia/Tokyo':'东京',
    'Asia/Singapore':'新加坡', 'Asia/Taipei':'台北', 'Asia/Seoul':'首尔', 'America/New_York':'纽约',
    'America/Los_Angeles':'洛杉矶', 'Europe/London':'伦敦', 'Europe/Paris':'巴黎', 'Europe/Berlin':'柏林',
    'Australia/Sydney':'悉尼', 'Asia/Kolkata':'加尔各答', 'Asia/Dubai':'迪拜', 'America/Chicago':'芝加哥',
    'America/Toronto':'多伦多', 'America/Vancouver':'温哥华', 'Asia/Bangkok':'曼谷', 'Europe/Moscow':'莫斯科',
    'Pacific/Auckland':'奥克兰', 'America/Sao_Paulo':'圣保罗'
  };
  const zones = ['local', ...new Set([...Object.keys(cities), ...Intl.supportedValuesOf('timeZone')])];
  const city = z => t(cities[z], '') || z.split('/').pop().replaceAll('_', ' ');

  function updateZoneLabel() {
    const name = (zoneName === 'local' ? t('本地 · ', 'Local · ') : '') + city(zone);
    const suffix = mode === 'single' ? ' (UTC' + T.offset(instant ?? now, zone) + ')' : ' · ' + zone;
    $('zoneName').textContent = name + suffix;
    $('timeZone').title = zone + ' · ' + t('选择时区', 'Select time zone');
    $('nowDate').title = zone;
  }

  function changeZone(value) {
    const selectedZone = value === 'local' ? systemZone() : value;
    zoneName = value;
    zone = selectedZone;
    roundTrip = null;
    refreshClock();
    if (instant !== null) setInstant(instant);
    else convert(source);
    updateBatch();
  }

  function listZones() {
    const filter = $('search').value.trim().toLowerCase();
    const list = $('zoneOptions'), local = systemZone();
    list.replaceChildren();
    for (const key of zones) {
      const id = key === 'local' ? local : key;
      const name = key === 'local' ? t('跟随系统', 'System') : city(id);
      const aliases = key === 'Asia/Shanghai' ? '北京 beijing 中国' : '';
      if (![name, id, cities[id] || '', aliases].join(' ').toLowerCase().replaceAll('_', ' ').includes(filter.replaceAll('_', ' '))) continue;
      const btn = document.createElement('button'), label = document.createElement('span'), detail = document.createElement('small');
      label.textContent = name;
      detail.className = 'push';
      detail.textContent = id;
      btn.title = id;
      btn.append(label, detail);
      btn.setAttribute('aria-pressed', key === zoneName);
      if (key === zoneName) btn.append(icon('check', 15));
      btn.onclick = () => {
        closePopup(true);
        changeZone(key);
      };
      list.append(btn);
    }
    if (!list.childElementCount) {
      const hint = document.createElement('small');
      hint.textContent = t('没有找到该时区，请换个城市名。', 'No match. Try a different city.');
      list.append(hint);
    }
    list.scrollTop = 0;
    positionPopup();
  }

  $('timeZone').onclick = () => {
    if (!openPopup($('timeZone'))) return;
    $('search').value = '';
    listZones();
    $('search').focus();
  };
  $('search').oninput = listZones;
  $('search').onkeydown = e => {
    if (e.isComposing || !['Enter','ArrowDown'].includes(e.key)) return;
    const button = $('zoneOptions').querySelector('button');
    e.preventDefault();
    if (e.key === 'Enter') button?.click();
    else button?.focus();
  };
  $('zoneOptions').onkeydown = e => {
    if (!['ArrowUp','ArrowDown'].includes(e.key)) return;
    e.preventDefault();
    const options = all('#zoneOptions button'), idx = options.indexOf(e.target) + (e.key === 'ArrowUp' ? -1 : 1);
    if (idx < 0) $('search').focus();
    else options[idx]?.focus();
  };

  // Navigate calendar dates in UTC so month changes never skip a local day.
  let pageMonth, dayPicked;
  function calendarDate(text) {
    dayPicked = text.slice(0, 10);
    pageMonth = new Date(text.slice(0, 7) + '-01T00:00:00Z');
    paintMonth();
  }
  function paintMonth() {
    const y = pageMonth.getUTCFullYear(), m = pageMonth.getUTCMonth() + 1;
    $('month').textContent = t(y + ' 年 ' + m + ' 月', pageMonth.toLocaleString('en-US', {month:'long', timeZone:'UTC'}) + ' ' + y);
    const d = new Date(pageMonth);
    d.setUTCDate(1 - (d.getUTCDay() + 6) % 7);
    $('days').replaceChildren();
    for (let i = 0; i < 42; i++) {
      const button = document.createElement('button'), value = d.toISOString().slice(0, 10);
      button.textContent = d.getUTCDate();
      button.disabled = d.getUTCFullYear() < 0 || d.getUTCFullYear() > 9999;
      button.setAttribute('aria-pressed', dayPicked === value);
      button.setAttribute('aria-label', value);
      button.classList.toggle('other', d.getUTCMonth() !== pageMonth.getUTCMonth());
      button.onclick = () => {
        calendarDate(value);
        $('days').querySelector('[aria-pressed=true]').focus();
      };
      $('days').append(button);
      d.setUTCDate(d.getUTCDate() + 1);
    }
    $('prev').disabled = y === 0 && m === 1;
    $('next').disabled = y === 9999 && m === 12;
  }
  $('pickDate').onclick = () => {
    if (!openPopup($('pickDate'))) return;
    const text = T.date(instant ?? now, zone, $('unit').value === 'ms');
    calendarDate(text);
    $('pickerTime').value = text.slice(11);
    $('badTime').hidden = true;
    positionPopup();
    $('days').querySelector('[aria-pressed=true]').focus();
  };
  $('today').onclick = () => calendarDate(T.date(now, zone));
  $('prev').onclick = () => { pageMonth.setUTCMonth(pageMonth.getUTCMonth() - 1); paintMonth(); };
  $('next').onclick = () => { pageMonth.setUTCMonth(pageMonth.getUTCMonth() + 1); paintMonth(); };
  $('apply').onclick = () => {
    try {
      const time = $('pickerTime').value.trim();
      if (!time) throw new Error(t('请输入时分秒', 'Enter the time.'));
      const picked = dayPicked + ' ' + time;
      if (instant === null || picked !== T.date(instant, zone, $('unit').value === 'ms')) {
        setInstant(T.fromDate(picked, zone));
      } else {
        setInstant(instant);
      }
      closePopup(true);
    } catch (error) {
      $('badTime').textContent = error.message;
      $('badTime').hidden = false;
      positionPopup();
    }
  };
  $('pickerTime').onkeydown = e => { if (e.key === 'Enter' && !e.isComposing) $('apply').click(); };

  function context(value) {
    const root = document.documentElement;
    root.dataset.theme = value.theme;
    if (root.dataset.language === value.language) return;
    closePopup();
    english = value.language === 'en';
    root.lang = root.dataset.language = english ? 'en' : 'zh-CN';
    T.setLanguage(root.lang);
    document.title = t('Unix时间戳', 'Unix Timestamp');
    for (const [el, zh] of labels) el.textContent = t(zh, el.dataset.en);
    for (const [el, zh] of titles) {
      el.title = t(zh, el.dataset.title);
      if (el.tagName === 'BUTTON') el.setAttribute('aria-label', el.title);
    }
    for (const [el, zh] of names) el.setAttribute('aria-label', t(zh, el.dataset.label));
    $('search').placeholder = $('search').getAttribute('aria-label');
    stamp.placeholder = t('输入秒或毫秒时间戳', 'Enter seconds or milliseconds');
    $('weekdays').replaceChildren(...t('一 二 三 四 五 六 日', 'Mo Tu We Th Fr Sa Su').split(' ').map(day => {
      const label = document.createElement('span');
      label.textContent = day;
      return label;
    }));
    units('unit', $('unit').value || unit);
    units('codeUnit', $('codeUnit').value || unit);
    direction(reverse, $('batchUnit').value || 'auto');
    clockControls();
    convert(source);
    updateBatch();
    drawCode();
  }

  // Defaults are read only when creating the window. Reactivation keeps edits and pause state.
  async function start() {
    const [appearance, prefs] = await Promise.all([toolbox.getContext(), toolbox.settings.get().catch(() => ({}))]);
    unit = prefs.unit === 'ms' ? 'ms' : 's';
    if (prefs.timeZone && prefs.timeZone !== 'local') {
      try {
        T.parts(now, prefs.timeZone);
        zoneName = zone = prefs.timeZone;
        if (!zones.includes(zone)) zones.push(zone);
      } catch {
        showFeedback(appearance.language === 'en' ? 'Unknown time zone. Using the system time zone.' : '默认时区不可用，已跟随系统。', true);
      }
    }
    context(appearance);
    setInstant(unit === 's' ? Math.floor(now / 1000) * 1000 : now);
    toolbox.onContextChanged(context);
    function resume() {
      if (zoneName === 'local' && zone !== systemZone()) changeZone('local');
      else refreshClock();
    }
    toolbox.lifecycle.onResume(resume);
    toolbox.lifecycle.onClockChanged(resume);
  }
  start();
})();
