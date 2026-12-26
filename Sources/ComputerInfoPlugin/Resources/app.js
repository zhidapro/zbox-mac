'use strict';

const $ = selector => document.querySelector(selector);
const send = message => window.webkit.messageHandlers.computer.postMessage(message);
let english = false, masked = false, revealSerial = false, busy = true;
let tab = 'overview', snapshot = {}, updated = '', toastTimer;
const t = (zh, en) => english ? en : zh;
const missing = '—';
const join = (...items) => items.filter(Boolean).join(' · ');

function bytes(amount, memory = false) {
  if (!Number.isFinite(amount) || amount < 0) return null;
  const unit = memory ? 1024 : 1000;
  let n = 0;
  while (amount >= unit && n < 5) { amount /= unit; n++; }
  return `${Number(amount.toFixed(1))} ${['B', 'KB', 'MB', 'GB', 'TB', 'PB'][n]}`;
}

function uptime(seconds) {
  if (seconds == null) return null;
  const d = Math.floor(seconds / 86400), h = Math.floor(seconds / 3600) % 24, m = Math.floor(seconds / 60) % 60;
  return [d && t(d + ' 天', d + 'd'), (h || d) && t(h + ' 小时', h + 'h'), t(m + ' 分钟', m + 'm')].filter(Boolean).join(' ');
}

function zone(h) {
  const seconds = h.timeZoneOffset;
  if (seconds == null) return h.timeZone;
  const mins = Math.floor(Math.abs(seconds) / 60);
  const offset = Math.floor(mins / 60) + (mins % 60 ? ':' + String(mins % 60).padStart(2, '0') : '');
  return join(h.timeZone, 'UTC' + (seconds < 0 ? '−' : '+') + offset);
}

function localeName(code, type) {
  if (!code) return null;
  try { return new Intl.DisplayNames([english ? 'en' : 'zh-CN'], {type}).of(code); }
  catch { return code; }
}

function os(h) {
  if (!h.osVersion) return null;
  const name = {15: 'Sequoia', 26: 'Tahoe'}[h.osVersion.split('.')[0]];
  return ['macOS', name, h.osVersion].filter(Boolean).join(' ');
}

function modelName(h) {
  if (!h.model || english) return h.model;
  return h.model.replace(/\((\d+(?:\.\d+)?)-inch, (\d{4})\)$/, '（$1 英寸，$2 年）');
}

const cores = n => n ? t(n + ' 核', n + (n === 1 ? ' core' : ' cores')) : null;
const unified = h => h.architecture === 'arm64' && h.gpus.some(g => g.unified);
const memory = h => h.memoryBytes ? bytes(h.memoryBytes, true) + (unified(h) ? t(' 统一内存', ' unified') : '') : null;
const resolution = d => d.width && d.height ? `${d.width} × ${d.height}` : null;
const rate = d => d.refreshHz ? d.refreshHz + ' Hz' : d.maxRefreshHz ? t('最高 ', 'Up to ') + d.maxRefreshHz + ' Hz' : null;
const displayLabel = d => d.builtIn ? t('内建屏幕', 'Built-in display') : t('外接屏幕', 'External display');
const adapterName = n => n.kind === 'wifi' ? 'Wi-Fi' : t('以太网', 'Ethernet');
const startup = () => snapshot.storage?.volumes.find(d => d.isStartup);
const diskType = d => join(d.isInternal == null ? null : d.isInternal ? t('内置', 'Internal') : t('外置', 'External'),
  d.isSSD == null ? null : d.isSSD ? 'SSD' : 'HDD').replace(' · ', ' ');
function diskUsage(d) {
  const total = d.totalBytes, free = d.availableBytes;
  if (!(total > 0) || free == null || free < 0 || free > total) return {};
  const used = total - free;
  return {used: bytes(used), percent: Math.round(used / total * 1000) / 10};
}

// Sharing uses an allowlist, independent of the current tab and the on-screen privacy toggle.
function summary() {
  const {hardware: h, storage, network} = snapshot;
  const lines = [];
  const line = (label, text) => { if (text) lines.push(label + '  ' + text); };
  if (h) {
    lines.push(modelName(h) || h.modelIdentifier, join([os(h), h.osBuild && '(' + h.osBuild + ')'].filter(Boolean).join(' '), h.architecture));
    line('CPU', join(h.cpu, cores(h.physicalCores)));
    line(t('内存', 'Memory'), memory(h));
    for (const gpu of h.gpus) line('GPU', join(gpu.name, cores(gpu.cores), bytes(gpu.vramBytes, true)));
    for (const d of h.displays) line(displayLabel(d), join(resolution(d), rate(d)));
    if (h.graphicsFailed) lines.push(t('部分图形信息不可用', 'Some graphics information is unavailable'));
  }
  const volume = startup();
  if (volume) {
    const free = bytes(volume.availableBytes);
    line(diskType(volume) || t('启动磁盘', 'Startup disk'), join(bytes(volume.totalBytes), free && t('可用 ' + free, free + ' available')));
  }
  if (network) {
    const kinds = [...new Set(network.interfaces.map(adapterName))];
    line(t('网络', 'Network'), kinds.join(t('、', ', ')) || t('未获取地址', 'No address'));
  }
  if (!h || !network || !storage) lines.push(t('部分配置未读取', 'Some information could not be read'));
  return lines.filter(Boolean).join('\n');
}

// Device, network and volume names are untrusted text. Never parse a field as HTML.
function el(tag, cls, ...children) {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  node.append(...children.filter(c => c != null && c !== false));
  return node;
}
const span = (text, cls) => el('span', cls, text);
const row = (...children) => el('div', 'row', ...children);
const push = () => span('', 'push');
const split = () => span('', 'split');

function icon(name, size = 16, extra = '') {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  const use = document.createElementNS(svg.namespaceURI, 'use');
  svg.setAttribute('class', 'i ' + extra);
  svg.setAttribute('width', size);
  svg.setAttribute('height', size);
  svg.setAttribute('aria-hidden', 'true');
  use.setAttribute('href', '#icon-' + name);
  svg.append(use);
  return svg;
}

function button(action, text, glyph, cls = '', title = '') {
  const b = el('button', cls, glyph && icon(glyph), text);
  b.dataset.act = action;
  if (title) { b.title = title; b.setAttribute('aria-label', title); }
  return b;
}

function copyButton(label, text, explicit = true) {
  const b = button('copy', explicit ? '' : text, explicit ? 'copy' : null, explicit ? 'mini' : 'copyval',
    t('复制' + label, 'Copy ' + label));
  b.dataset.value = String(text);
  if (!explicit) b.setAttribute('aria-label', b.title + ' ' + text);
  return b;
}

// Mask before constructing text, tooltips or clipboard controls.
function value(label, text, sensitive = false, explicit = false) {
  if (text == null || text === '') return span(missing, 'dim');
  if (sensitive && masked) return span('••••••••', 'dim');
  const copy = copyButton(label, text, explicit);
  if (!explicit) return copy;
  const result = document.createDocumentFragment();
  const display = span(text, 'value');
  // Let long IPv6 addresses wrap between groups without adding characters to the copied value.
  if (typeof text === 'string' && text.includes(':') && /^[\da-f:]+$/i.test(text)) {
    display.replaceChildren();
    for (const group of text.split(/(?<=:)(?!:)/)) display.append(group, el('wbr'));
  }
  result.append(display, copy);
  return result;
}
const pair = (label, content) => el('div', 'pair', el('dt', '', label), el('dd', '', content));
const field = (label, ...args) => pair(label, value(label, ...args));
const fields = list => el('dl', 'fields', ...list.map(args => field(...args)));
const panel = (glyph, title, body, extra, color = '') => el('section', 'card ' + color,
  el('div', 'heading', icon(glyph, 18), el('h2', '', title), push(), extra), ...[body].flat());
const stack = (...items) => el('div', 'stack', ...items);
const sheet = items => el('div', items.length === 1 ? 'sheet single' : 'sheet', ...items);
const active = text => span(row(span('', 'dot'), text), 'status ok');
function more(to, label) {
  const b = button('tab:' + to, t('详情', 'Details'), null, 'link', t('查看' + label + '详情', label + ' details'));
  b.append(icon('chevron', 13));
  return b;
}

function unavailable(title, message, full = false, glyph = 'warn') {
  return el('div', full ? 'fullstate' : 'empty', el('b', 'row', icon(glyph, 18, 'warn'), title),
    el('p', '', message), button('refresh', t('重新读取', 'Retry'), 'refresh'));
}
const failure = (title, full = false) => unavailable(t('未能读取' + title, 'Could not read ' + title),
  t('请稍后重试，其他配置仍可查看。', 'Try again. Other information remains available.'), full);
const noAddress = full => unavailable(t('未找到本机 IP 地址', 'No local IP address'),
  t('请检查 Wi-Fi 或以太网连接后刷新。', 'Check your Wi-Fi or Ethernet connection and refresh.'), full, 'wifi');

function hero(h) {
  const name = t('计算机名', 'Computer name');
  const machine = modelName(h) || h.modelIdentifier || 'Mac';
  const parts = machine.match(/^(.+?)\s*[（(](.+)[）)]$/);
  const family = parts?.[1] || machine;
  const shown = !masked && h.computerName;
  const image = el('img');
  image.alt = '';
  image.src = h.battery || machine.includes('MacBook') ? 'device.svg' : 'device.svg#stand';
  const title = el('h1', '', shown || family);
  title.title = title.textContent;
  const compact = !shown || shown.includes(family);
  const meta = span(compact ? parts?.[2].replace(/[，,]\s*/g, ' · ') || h.modelIdentifier : machine, 'clip');
  meta.title = machine;
  const details = el('div', 'meta', meta);
  if (h.battery?.percent != null) {
    $('#icon-battery rect:last-child').setAttribute('width', 16 * h.battery.percent / 100);
    details.append(split(), icon('battery', 19), h.battery.percent + '%');
  }
  const label = masked ? t('计算机名已隐藏', 'Computer name hidden') : shown ? name : t('机型', 'Model');
  const info = el('div', 'name', el('small', '', label), row(title, shown && copyButton(name, shown)), details);
  const arch = h.architecture === 'arm64' ? t('Apple 芯片 (arm64)', 'Apple silicon (arm64)') : h.architecture;
  return el('section', 'hero', el('div', 'machine', image, info), el('dl', 'identity',
    field(t('操作系统', 'Operating system'), os(h)), field(t('系统架构', 'Architecture'), arch),
    field(t('开机时长', 'Uptime'), uptime(h.uptimeSeconds))));
}

function processorPreview(h) {
  let count = cores(h.physicalCores);
  const p = h.performanceCores, e = h.efficiencyCores;
  if (p && e && count) count += t(`（${p} 性能核 + ${e} 能效核）`, ` (${p}P + ${e}E)`);
  return fields([[t('处理器 (CPU)', 'Processor'), h.cpu], [t('CPU 核心', 'CPU cores'), count], [t('内存', 'Memory'), memory(h)]]);
}

function graphicsPreview(h) {
  if (!h.gpus.length || !h.displays.length) return failure(t('显卡与显示器信息', 'graphics and displays'));
  const gpu = h.gpus[0];
  const list = [[t('显卡 (GPU)', 'GPU'), join(gpu?.name, cores(gpu?.cores), h.gpus.length > 1 && t('共 ' + h.gpus.length + ' 块', h.gpus.length + ' total'))]];
  const [first, second] = h.displays;
  list.push([displayLabel(first), join(resolution(first), second && rate(first))]);
  if (!second) list.push([t('刷新率', 'Refresh rate'), rate(first)]);
  else if (h.displays.length === 2) list.push([displayLabel(second), join(resolution(second), rate(second))]);
  else list.push([t('已连接显示器', 'Displays connected'), h.displays.length]);
  return fields(list);
}

function systemPage() {
  const h = snapshot.hardware;
  if (!h) return failure(t('系统信息', 'system information'), true);
  const device = fields([
    [t('计算机名', 'Computer name'), h.computerName, true, true],
    [t('机型', 'Model'), modelName(h)],
    [t('型号标识符', 'Model identifier'), h.modelIdentifier],
    [t('本地主机名', 'Local hostname'), h.hostName, true]
  ]);
  const serial = t('序列号', 'Serial number');
  if (h.serialNumber) {
    const title = revealSerial ? t('隐藏序列号', 'Hide serial number') : t('显示序列号', 'Show serial number');
    const text = revealSerial ? value(serial, h.serialNumber, true, true) : span('••••••••••', 'dim');
    device.append(pair(serial, row(text, !masked && button('serial', '', revealSerial ? 'hide' : 'eye', 'mini', title))));
  }
  const left = stack(panel('monitor', t('设备信息', 'Device'), device));
  const b = h.battery;
  if (b) {
    const health = {good: t('正常', 'Normal'), fair: t('容量下降', 'Reduced capacity'), service: t('建议维修', 'Service recommended')};
    left.append(panel('battery', t('电池与电源', 'Battery & power'), fields([
      [t('当前电量', 'Charge'), b.percent == null ? null : b.percent + '%'],
      [t('供电方式', 'Power source'), b.onAC == null ? null : b.onAC ? t('电源适配器', 'Power adapter') : t('电池', 'Battery')],
      [t('电池状况', 'Condition'), health[b.health]],
      [t('循环计数', 'Cycle count'), b.cycles == null ? null : t(b.cycles + ' 次', b.cycles)]
    ]), null, 'teal'));
  }
  return sheet([left, panel('system', t('操作系统', 'Operating system'), fields([
    [t('系统版本', 'System version'), os(h)], [t('构建版本', 'Build'), h.osBuild],
    [t('系统架构', 'Architecture'), h.architecture], [t('内核版本', 'Kernel'), h.kernelVersion && 'Darwin ' + h.kernelVersion],
    [t('系统语言', 'Language'), localeName(h.language, 'language')], [t('地区', 'Region'), localeName(h.region, 'region')],
    [t('时区', 'Time zone'), zone(h)], [t('开机时长', 'Uptime'), uptime(h.uptimeSeconds)]
  ]), null, 'purple')]);
}

function hardwarePage() {
  const h = snapshot.hardware;
  if (!h) return failure(t('硬件信息', 'hardware information'), true);
  const cpu = [[t('处理器型号', 'Model'), h.cpu], [t('指令集架构', 'Architecture'), h.architecture],
    [t('核心总数', 'Physical cores'), h.physicalCores]];
  if (h.performanceCores) cpu.push([t('性能核心', 'Performance cores'), h.performanceCores]);
  if (h.efficiencyCores) cpu.push([t('能效核心', 'Efficiency cores'), h.efficiencyCores]);
  cpu.push([t('逻辑处理器', 'Logical processors'), h.logicalCores]);
  const ram = fields([[t('内存容量', 'Capacity'), bytes(h.memoryBytes, true)]]);
  const memoryCard = panel('memory', t('内存', 'Memory'), ram, null, 'teal');
  if (unified(h)) {
    ram.append(field(t('内存架构', 'Architecture'), t('统一内存', 'Unified memory')));
    memoryCard.append(el('p', 'explain', t('CPU 与 GPU 共享统一内存，显存不单独计入总容量。',
      'CPU and GPU share the same memory. Graphics memory is included in the total.')));
  }

  const right = stack();
  for (const gpu of h.gpus) {
    const shared = unified(h) ? t('共享统一内存', 'Unified memory') : t('共享系统内存', 'Shared system memory');
    right.append(panel('monitor', t('显卡 (GPU)', 'Graphics (GPU)'), fields([
      [t('图形处理器', 'GPU'), gpu.name], [t('GPU 核心', 'GPU cores'), gpu.cores],
      [t('显存', 'Graphics memory'), gpu.unified ? shared : bytes(gpu.vramBytes, true)]
    ]), null, 'purple'));
  }
  for (const d of h.displays) {
    const status = join(d.main && t('主显示器', 'Main display'), d.mirrored ? t('镜像显示', 'Mirrored') :
      !d.main && t('扩展显示', 'Extended'));
    right.append(panel('monitor', displayLabel(d), fields([
      [t('显示器', 'Display'), d.name, !d.builtIn],
      [d.native ? t('物理分辨率', 'Native resolution') : t('当前分辨率', 'Current resolution'), resolution(d)],
      [t('刷新率', 'Refresh rate'), rate(d)]
    ]), el('small', '', status), 'purple'));
  }
  if (h.graphicsFailed) {
    const title = t('部分图形信息', 'all graphics details');
    right.append(panel('monitor', t('显卡与显示器', 'Graphics & displays'), failure(title), null, 'purple'));
  }
  return sheet([stack(panel('cpu', t('处理器 (CPU)', 'Processor (CPU)'), fields(cpu)), memoryCard), right]);
}

function drive(d, detail = false) {
  const {used, percent} = diskUsage(d);
  const total = bytes(d.totalBytes), free = bytes(d.availableBytes);
  const title = masked || !d.name ? t('启动磁盘', 'Startup disk') : d.name;
  const head = row(span(detail ? total || missing : title, detail ? 'big' : 'clip'),
    span(join(diskType(d), !detail && total), 'push fine'));
  if (!detail) head.classList.add('drive-label');
  const progress = el('progress', 'cap');
  progress.max = 100;
  progress.setAttribute('aria-label', t('已用空间', 'Space used'));
  if (percent != null) progress.value = percent;
  const bar = percent == null ? null : el('div', 'caprow', progress);
  const usedLabel = t('已用 ', 'Used ') + (used || missing);
  if (detail) return el('div', 'core', head, bar, el('div', 'row fine', usedLabel,
    span(t('可用 ', 'Available ') + (free || missing), 'push')));
  return el('div', 'core', head, el('div', 'row drive-value', span(free || missing, 'big'),
    span(t('可用', 'available'), 'fine'), span(usedLabel, 'push fine')), bar);
}

function storagePage() {
  if (!snapshot.storage) return failure(t('存储信息', 'storage information'), true);
  const volumes = snapshot.storage.volumes;
  if (!volumes.length) return unavailable(t('未找到本地磁盘', 'No local volumes'), t('请检查连接后刷新。', 'Check connections and refresh.'), true);
  return sheet(volumes.map(d => {
    const type = d.isStartup ? t('启动磁盘', 'Startup disk') : d.isInternal == null ? t('本地磁盘', 'Local disk') :
      d.isInternal ? t('内置磁盘', 'Internal disk') : t('外置磁盘', 'External disk');
    const title = masked || !d.name ? type : d.name;
    const percent = diskUsage(d).percent;
    return panel('drive', title, [drive(d, true), fields([
      [t('卷名', 'Volume'), d.name, true], [t('连接方式', 'Connection'), d.connection],
      [t('文件系统', 'File system'), d.fileSystem], [t('挂载位置', 'Mount point'), d.mountPath, true],
      [t('磁盘标识符', 'Identifier'), d.identifier],
      [t('可移除', 'Removable'), d.isRemovable == null ? null : d.isRemovable ? t('是', 'Yes') : t('否', 'No')],
      [t('已用比例', 'Usage'), percent == null ? null : percent + '%']
    ])], title === type ? null : el('small', '', type), d.isStartup ? '' : 'teal');
  }));
}

const localIP = family => t('本机 ', 'Local ') + family;
function networkPreview() {
  if (!snapshot.network) return failure(t('网络配置', 'network settings'));
  const n = snapshot.network.interfaces[0];
  if (!n) return noAddress(false);
  const label = localIP(n.ipv4 ? 'IPv4' : 'IPv6');
  const maskLabel = n.ipv4 ? t('子网掩码', 'Subnet mask') : t('前缀长度', 'Prefix');
  const gateway = t('网关', 'Gateway');
  return el('div', 'core', el('div', 'row fine', label, push(), active(join(adapterName(n), n.name))),
    el('div', 'row big', value(label, n.ipv4 || n.ipv6, true, true)),
    el('div', 'row fine', maskLabel, value(maskLabel, n.ipv4 ? n.mask : n.prefixLength, true), split(),
      gateway, value(gateway, n.gateway, true)));
}

function networkPage() {
  if (!snapshot.network) return failure(t('网络配置', 'network settings'), true);
  const {interfaces} = snapshot.network;
  if (!interfaces.length) return noAddress(true);
  const single = interfaces.length === 1;
  const cards = interfaces.map(n => {
    const addresses = el('div', 'core');
    for (const [family, ip] of [['IPv4', n.ipv4], ['IPv6', n.ipv6]]) {
      if (!single && !ip) continue;
      const label = localIP(family);
      addresses.append(el('div', '', el('div', 'row fine', label), el('div', 'row big', value(label, ip, true, true))));
      if (!single) break;
    }
    const details = [[t('网络接口', 'Interface'), n.name], [t('IP 分配方式', 'IPv4 configuration'), n.method],
      [t('子网掩码', 'Subnet mask'), n.mask, true], [t('网关', 'Gateway'), n.gateway, true, true],
      [t('DNS 服务器', 'DNS servers'), n.dns.join(', '), true], [t('IPv6 前缀长度', 'IPv6 prefix length'), n.prefixLength],
      [t('MAC 地址', 'MAC address'), n.mac, true], ['MTU', n.mtu && n.mtu + t(' 字节', ' bytes')]];
    if (!single && n.ipv4 && n.ipv6) details.splice(4, 0, [t('IPv6 地址', 'IPv6 address'), n.ipv6, true, true]);
    const status = join(t('已连接', 'Connected'), n.isPrimary && t('默认接口', 'Primary'));
    const card = panel(n.kind === 'wifi' ? 'wireless' : 'nodes', adapterName(n), [addresses, fields(details)],
      active(status), n.kind === 'wifi' ? 'teal' : '');
    if (single) card.append(el('p', 'explain', t('这里显示本机网络接口的地址。查询公网 IP 或检测网站连通性，可使用「网络助手」。',
      'These are local interface addresses. Use Network Assistant to check the public IP or test website connectivity.')));
    return card;
  });
  return el('div', single ? 'sheet network-single' : 'sheet dual', ...cards);
}

function overview() {
  const h = snapshot.hardware;
  const cpu = t('处理器与内存', 'Processor & memory'), graphics = t('显卡与显示器', 'Graphics & displays');
  const disks = t('存储空间', 'Storage'), net = t('网络与 IP', 'Network & IP');
  const info = h ? hero(h) : el('section', 'hero unavailable', failure(t('设备信息', 'device information')));
  return el('div', 'overview', info,
    panel('cpu', cpu, h ? processorPreview(h) : failure(cpu), more('hardware', cpu)),
    panel('monitor', graphics, h ? graphicsPreview(h) : failure(graphics), more('hardware', graphics), 'purple'),
    panel('drive', disks, startup() ? drive(startup()) : failure(disks), more('storage', disks)),
    panel('globe', net, networkPreview(), more('network', net), 'teal'));
}

const pages = {overview, system: systemPage, hardware: hardwarePage, storage: storagePage, network: networkPage};
function toolbar(available) {
  const nav = el('nav');
  nav.setAttribute('aria-label', t('配置分类', 'Categories'));
  for (const [key, title, glyph] of [
    ['overview', t('概览', 'Overview'), 'grid'], ['system', t('系统', 'System'), 'system'],
    ['hardware', t('硬件', 'Hardware'), 'cpu'], ['storage', t('存储', 'Storage'), 'drive'],
    ['network', t('网络', 'Network'), 'globe']
  ]) {
    const b = button('tab:' + key, title, glyph);
    b.setAttribute('aria-pressed', tab === key);
    nav.append(b);
  }
  const mask = button('mask', masked ? t('显示敏感信息', 'Show private info') : t('隐藏敏感信息', 'Hide private info'),
    masked ? 'hide' : 'eye', masked ? 'active' : '');
  mask.setAttribute('aria-pressed', masked);
  const refresh = button('refresh', t('刷新', 'Refresh'), 'refresh');
  refresh.title = t('刷新', 'Refresh') + ' (⌘R)';
  refresh.disabled = busy;
  const copy = button('summary', t('复制摘要', 'Copy summary'), 'copy', 'primary');
  copy.disabled = !available;
  return el('div', 'toolbar row', nav, push(), mask, refresh, copy);
}

function footer(available) {
  const node = el('footer', 'footer');
  if (!busy) {
    const {hardware, network, storage} = snapshot;
    node.append(icon('clock', 15), t(updated + ' 更新', 'Updated ' + updated));
    if (!hardware || hardware.graphicsFailed || !network || !storage) {
      node.append(split(), span(t('部分信息未读取', 'Some details unavailable'), 'warn'));
    }
  }
  const preview = button('preview', t('预览摘要', 'Preview summary'), 'file', 'flat');
  preview.disabled = !available;
  node.append(push(), icon('shield'), t('仅在本机读取', 'Read locally'), split(), preview);
  return node;
}

function preview() {
  $('#summary-title').textContent = t('配置摘要', 'Configuration summary');
  $('dialog p').textContent = t('已省略计算机名、主机名、序列号、卷名和网络地址。',
    'Computer and host names, serial numbers, volume names and network addresses are omitted.');
  $('dialog pre').textContent = summary();
  $('dialog [data-act="copy-summary"]').textContent = t('复制摘要', 'Copy summary');
  $('dialog [data-act="dismiss"]').textContent = t('关闭', 'Close');
  if (!$('dialog').open) $('dialog').showModal();
}

function render(reset = false) {
  const scroll = reset ? 0 : $('#content')?.scrollTop || 0;
  const content = el('div');
  content.id = 'content';
  content.setAttribute('aria-busy', busy);
  const available = !busy && Object.keys(snapshot).length > 0;
  if (busy) content.append(el('div', 'fullstate', icon('refresh', 26, 'spin'), el('b', '', t('正在读取本机配置…', 'Reading configuration…'))));
  else if (!available) content.append(failure(t('本机配置', 'computer information'), true));
  else content.append(pages[tab]());
  $('#app').replaceChildren(toolbar(available), content, footer(available));
  content.scrollTop = scroll;
  if ($('dialog').open) preview();
}

function showTab(next) {
  tab = next;
  revealSerial = false;
  render(true);
}

function toast(success) {
  clearTimeout(toastTimer);
  const node = $('#toast');
  node.hidden = false;
  node.replaceChildren(icon(success ? 'done' : 'warn'), success ? t('已复制到剪贴板', 'Copied to clipboard') :
    t('复制失败，请重试', 'Copy failed. Try again.'));
  toastTimer = setTimeout(() => { node.hidden = true; }, 1800);
}

document.addEventListener('click', event => {
  const b = event.target.closest('button[data-act]');
  if (!b || b.disabled || !b.isConnected) return;
  const action = b.dataset.act;
  if (action.startsWith('tab:')) showTab(action.slice(4));
  else switch (action) {
    case 'mask':
      masked = !masked;
      revealSerial = false;
      render();
      break;
    case 'serial':
      if (!masked) { revealSerial = !revealSerial; render(); }
      break;
    case 'refresh': if (!busy) send({action: 'refresh'}); break;
    case 'preview': preview(); break;
    case 'dismiss': $('dialog').close(); break;
    case 'summary':
    case 'copy-summary':
      if ($('dialog').open) $('dialog').close();
      send({action: 'copy', text: summary()});
      break;
    case 'copy':
      if (b.dataset.value) send({action: 'copy', text: b.dataset.value});
      break;
  }
  if (!event.detail && !b.isConnected) $(`[data-act="${action}"]`)?.focus({preventScroll: true});
});

document.addEventListener('keydown', e => {
  if (!e.target.closest('nav') || !['ArrowLeft', 'ArrowRight'].includes(e.key)) return;
  e.preventDefault();
  const keys = Object.keys(pages);
  showTab(keys[(keys.indexOf(tab) + (e.key === 'ArrowRight' ? 1 : -1) + keys.length) % keys.length]);
  $('nav [aria-pressed="true"]').focus();
});

window.computerEvent = event => {
  switch (event.type) {
    case 'init':
    case 'appearance':
      if (event.type === 'init') masked = event.hideSensitive;
      english = event.language === 'en';
      document.documentElement.lang = event.language;
      document.documentElement.dataset.theme = event.theme;
      document.title = t('电脑信息', 'Computer Info');
      break;
    case 'loading':
      if ($('dialog').open) $('dialog').close();
      busy = true;
      revealSerial = false;
      snapshot = {};
      break;
    case 'snapshot':
      busy = false;
      snapshot = event.data;
      updated = new Date().toTimeString().slice(0, 8);
      break;
    case 'copied': toast(event.success); return;
  }
  render();
};
send({action: 'ready'});
