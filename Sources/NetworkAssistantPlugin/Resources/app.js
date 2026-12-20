'use strict';

// Network access, site definitions and clipboard writes belong to the native plugin.
// The page only submits identifiers, never URLs.
const $ = id => document.getElementById(id);
const send = message => window.webkit.messageHandlers.network.postMessage(message);
const esc = value => String(value ?? '').replaceAll('&', '&amp;').replaceAll('"', '&quot;')
  .replaceAll('<', '&lt;').replaceAll('>', '&gt;');
const icon = (name, size = 16, cls = '') =>
  `<svg class="icon ${cls}" width="${size}" height="${size}" aria-hidden="true"><use href="#icon-${name}"/></svg>`;
const button = (action, content, cls = '', extra = '') =>
  `<button data-act="${esc(action)}" class="${cls}" ${extra}>${content}</button>`;
const label = name => `aria-label="${esc(name)}" title="${esc(name)}"`;
const pressed = value => `aria-pressed="${!!value}"`;
const truncate = value => `<span class="truncate" title="${esc(value)}">${esc(value)}</span>`;
const pipe = '<i class="pipe"></i>';
let english = false;
const t = (zh, en) => english ? en : zh;
const displayName = item => english && item.english ? item.english : item.name;
const categoryNames = {
  '全部': 'All', '搜索引擎': 'Search', '社交社区': 'Social', '影音娱乐': 'Media',
  'AI': 'AI', '综合': 'General', '开发资源': 'Dev', '异常': 'Issues',
  '全部地区': 'All regions', '国内': 'China', '国际': 'Global'
};
const category = key => english ? categoryNames[key] : esc(key);
const categories = ['全部', '搜索引擎', '社交社区', '影音娱乐', 'AI', '综合', '开发资源', '异常'];
const addresses = [{id: 'v4', name: 'IPv4'}, {id: 'local', name: '本机 IP', english: 'Local IP', g: '国内'}];
const sources = ['IP138', 'IP.cn', 'Cloudflare', 'IPinfo.io'].map((name, i) =>
  ({id: 's' + i, name, g: i < 2 ? '国内' : '国际'}));
let links = [];
let homeItems = [];
const pageState = () => ({results: new Map(), batch: null, time: '', stopped: false});
const pages = {home: pageState(), split: pageState()};
let sites = [];
let tab = 'home';
let started = false, menuOpen = false, defaultMask = false;
let toastTimer, copyMessage;
const privacy = {ip: false, 国内: false, 国际: false};
const filters = {region: '全部地区', type: '全部', query: '', ip: ''};
const page = () => pages[tab];
const hasFilters = () => !!(filters.ip || filters.query || filters.region !== '全部地区' || filters.type !== '全部');
const normalize = value => value.normalize('NFKC').toLowerCase().replace(/[\s._-]/g, '');
const latency = result => Number.isFinite(result?.ms) ? `${result.ms} ms` : '—';
const family = ip => ip.includes(':') ? 'IPv6' : 'IPv4';
// Prefer IPv6 group boundaries for display, without adding characters to
// the address that users can select, filter by or copy.
const ipText = ip => esc(ip).replace(/:+/g, '$&<wbr>');
// A successful HTTPS reply without a client IP is common and needs no automatic retry.
const failed = result => !!result?.error && result.error !== 'noIP';

function issue(code) {
  switch (code) {
    case 'timeout': return t('请求超时', 'Timed out');
    case 'offline': return t('网络离线', 'Offline');
    case 'noIP': return t('未返回 IP', 'No IP returned');
    case 'invalid': return t('响应无效', 'Invalid reply');
    case 'noLocalIP': return t('未找到本机 IP', 'No local IP found');
    default: return t('请求失败', 'Failed');
  }
}

function resultLabel(item, code) {
  if (code === 'noIP' && item.timingOnly) return t('仅测连通性', 'Connectivity only');
  return issue(code);
}

function visibleSites() {
  const q = normalize(filters.query);
  return sites.filter(item => {
    const result = pages.split.results.get(item.id);
    if (filters.region !== '全部地区' && item.g !== filters.region) return false;
    if (filters.type === '异常' ? !failed(result) : filters.type !== '全部' && item.type !== filters.type) return false;
    if (filters.ip && filters.ip !== result?.ip) return false;
    return !q || item.search.some(field => field.includes(q));
  });
}

function currentItems() {
  return tab === 'home' ? homeItems : visibleSites();
}

// Keep one display policy for the UI, tooltips and reports. The public IP
// has no known destination category. Protect it if either region is hidden.
function details(item, result) {
  const hidden = item.g ? privacy[item.g] : privacy['国内'] || privacy['国际'];
  const masked = hidden || privacy.ip;
  const address = masked ? (result.ip?.includes(':') ? '••••:••••:••••::••' : '•••.•••.•••.•••') : result.ip;
  if (item.id === 'local') {
    const {kind, interface: device, mask, gateway} = result.local || {};
    const connection = kind === 'wifi' ? 'Wi-Fi' : kind === 'ethernet' ? t('以太网', 'Ethernet') : '';
    const status = hidden ? t('已隐藏', 'Hidden') : [connection, device].filter(Boolean).join(' · ');
    const tags = [
      t('子网掩码 ', 'Subnet mask ') + (masked ? '—' : mask || '—'),
      t('网关 ', 'Gateway ') + (masked ? '—' : gateway || '—')
    ];
    return {hidden, masked, address, status, tags};
  }
  const metadata = value => {
    if (hidden) return t('已隐藏', 'Hidden');
    if (!value) return '—';
    return masked && result.ip && value.includes(result.ip) ? '—' : value;
  };
  return {hidden, masked, address, location: metadata(result.location), isp: metadata(result.isp), asn: metadata(result.asn)};
}

function routeGroups(items, state) {
  const grouped = new Map();
  for (const item of items) {
    const result = state.results.get(item.id);
    if (!result?.ip || result.error) continue;
    if (!grouped.has(result.ip)) grouped.set(result.ip, {items: [], index: grouped.size});
    const group = grouped.get(result.ip);
    group.items.push(item);
    const info = details(item, result);
    if (!group.info || group.info.hidden || (!info.hidden && info.location !== '—')) group.info = info;
  }
  return grouped;
}

function run(retry = '') {
  const state = page();
  if (!started || state.batch) return;
  let items = currentItems();
  if (retry === 'all') items = items.filter(item => failed(state.results.get(item.id)));
  else if (retry) items = items.filter(item => item.id === retry);
  if (!items.length) return;
  const ids = items.map(item => item.id);
  // Results become visible together. A cancelled rerun keeps the last
  // complete results and does not overwrite entries outside this selection.
  state.batch = {ids, pending: new Map(), retry, cancelling: false};
  state.stopped = false;
  state.scroll = $('sitetable')?.scrollTop || 0;
  render();
  send({action: 'run', page: tab, ids});
}

function stop() {
  const batch = page().batch;
  if (!batch || batch.cancelling) return;
  batch.cancelling = true;
  render();
  send({action: 'cancel', page: tab});
}

function finish(event) {
  const state = pages[event.page];
  if (!state?.batch) return;
  const {ids, pending, cancelling} = state.batch;
  state.batch = null;
  state.stopped = event.cancelled || cancelling;
  if (!state.stopped) {
    for (const id of ids) state.results.set(id, pending.get(id) || {error: 'failed'});
    state.time = new Date().toTimeString().slice(0, 8);
    if (event.page === 'split') {
      if (filters.ip && !routeGroups(sites, state).has(filters.ip)) filters.ip = '';
      if (filters.type === '异常' && !visibleSites().length) filters.type = '全部';
    }
  }
  if (tab === event.page) render();
}

function report() {
  const title = tab === 'home' ? t('网络概览', 'Overview') : t('网站分流', 'Split routing');
  const rows = [`${t('网络助手', 'Network Assistant')} · ${title} · ${page().time}`];
  for (const item of currentItems()) {
    const result = page().results.get(item.id);
    if (!result) continue;
    const row = [displayName(item)];
    if (item.domain) row.push(item.domain);
    if (item.type) row.push(category(item.g), category(item.type));
    if (result.error) row.push(resultLabel(item, result.error));
    else if (result.ip) {
      const shown = details(item, result);
      if (item.id === 'local') {
        row.push(shown.address, shown.status);
        if (!shown.hidden) row.push(...shown.tags);
      } else {
        if (item.type) row.push(family(result.ip));
        row.push(shown.address, shown.location);
        if (!shown.hidden) row.push(shown.isp, shown.asn);
      }
    }
    if (result.ms != null) row.push(latency(result));
    rows.push(row.join('  '));
  }
  return rows.join('\n');
}

function copy(id) {
  if (page().batch) return;
  let text;
  if (id) {
    const result = page().results.get(id);
    const item = currentItems().find(item => item.id === id);
    if (!item || !result?.ip || result.error || details(item, result).masked) return;
    text = result.ip;
    copyMessage = t('已复制 IP 地址', 'IP address copied');
  } else {
    if (!currentItems().some(item => page().results.has(item.id))) return;
    text = report();
    copyMessage = Object.values(privacy).some(Boolean) ? t('已复制脱敏报告', 'Masked report copied') : t('已复制报告', 'Report copied');
  }
  send({action: 'copy', text});
}

function toast(message) {
  clearTimeout(toastTimer);
  $('toast').textContent = message;
  $('toast').hidden = false;
  toastTimer = setTimeout(() => { $('toast').hidden = true; }, 1800);
}


const hideKeys = ['ip', '国内', '国际'];
const networkNotice = () => t('目标网站会看到你的出口 IP。归属地查询会将公网 IP 发送给 IP.SB。',
  'Sites see your public IP. It is sent to IP.SB for location lookup.');

function actions() {
  const items = currentItems(), state = page();
  const busy = !!state.batch;
  const canCopy = !busy && items.some(item => state.results.has(item.id));
  let caption = t('重新检测', 'Check again');
  if (tab === 'split') {
    const done = items.length && items.every(item => state.results.has(item.id));
    caption = t(`${done ? '重新检测' : '检测'} ${items.length} 项`, `${done ? 'Recheck' : 'Check'} ${items.length}`);
  }
  const copyButton = button('report', icon('copy') + t('复制报告', 'Copy report'), 'report', canCopy ? '' : 'disabled');
  if ((busy && !state.batch.retry) || (!busy && tab === 'home' && (!state.results.size || offline()))) return copyButton;
  const title = busy ? t('停止检测 (Esc)', 'Stop (Esc)') :
    tab === 'home' ? t('检测当前页 (⌘R)', 'Check this page (⌘R)') : t('只检测筛选出的网站 (⌘R)', 'Check filtered sites only (⌘R)');
  return copyButton + button(busy ? 'stop' : 'run',
    busy ? icon('stop', 14) + t('停止检测', 'Stop') : icon(canCopy ? 'refresh' : 'play') + caption,
    'primary', `title="${title}"${state.batch?.cancelling || !busy && !items.length ? ' disabled' : ''}`);
}

function toolbar() {
  const hidden = Object.values(privacy).some(Boolean);
  const choices = [t('隐藏所有 IP', 'Hide all IP addresses'), t('隐藏国内信息', 'Hide China details'), t('隐藏国际信息', 'Hide global details')];
  return `<div class="tools">
    <div class="tabs" role="group" aria-label="${t('检测项目', 'Checks')}">
      ${button('home', icon('globe', 17) + t('网络概览', 'Overview'), '', pressed(tab === 'home'))}
      ${button('split', icon('branch', 17) + t('网站分流', 'Split routing'), '', pressed(tab === 'split'))}
    </div>
    <div class="privacy push ${hidden ? 'on' : ''}">
      ${button('hide:0', icon(privacy.ip ? 'hide' : 'eye') + (privacy.ip ? t('显示 IP', 'Show IP') : t('隐藏 IP', 'Hide IP')), '', pressed(privacy.ip))}
      ${button('menu', icon('down', 13), '', label(t('更多隐藏选项', 'More privacy options')) + ` aria-expanded="${menuOpen}" aria-controls="choices"`)}
      <div class="menu" id="choices" role="group" aria-label="${t('显示选项', 'Privacy')}" ${menuOpen ? '' : 'hidden'}>
        ${choices.map((name, i) => button('hide:' + i, icon('check') + name, '', `role="checkbox" aria-checked="${privacy[hideKeys[i]]}"`)).join('')}
        <small>${t('复制报告时也会隐藏这些信息。', 'Hidden details are also masked in copied reports.')}</small>
      </div>
    </div>
    <div id="actions" class="row">${actions()}</div>
  </div>`;
}

function copyButton(item, info) {
  if (info.masked) return '';
  const title = item.id === 'local' ? t('复制本机 IP', 'Copy local IP') :
    t(`复制 ${displayName(item)} 的 IP`, `Copy ${displayName(item)} IP`);
  return button('ip:' + item.id, icon('copy', 15), 'ghost mini', label(title) + (page().batch ? ' disabled' : ''));
}

function retry(item, iconOnly = false, again = false) {
  const batch = page().batch;
  const busy = batch?.retry === item.id;
  const title = (again ? t('重新检测 ', 'Check again ') : t('重试 ', 'Retry ')) + displayName(item);
  return button('retry:' + item.id, icon('refresh', 14, busy ? 'spin' : '') + (iconOnly ? '' : t('重试', 'Retry')),
    iconOnly ? 'ghost ico' : 'text', label(title) + (batch ? ' disabled' : ''));
}

function ipBlock(item) {
  const result = pages.home.results.get(item.id), fail = result.error;
  const info = details(item, result);
  const local = item.id === 'local';
  const title = local ? displayName(item) : t('公网 IPv4', 'Public IPv4');
  const status = fail ? t('未获取', 'Unavailable') : info.status || t('可用', 'Available');
  const hint = local ? t('请连接 Wi-Fi 或以太网后重试。', 'Connect to Wi-Fi or Ethernet and try again.') :
    t('请检查网络是否支持 IPv4，或稍后重试。', 'Check IPv4 support or retry later.');
  const metadata = info.hidden ? icon('hide', 15) + t('信息已隐藏', 'Details hidden') :
    local ? info.tags.map(esc).join(pipe) :
    icon('pin', 15) + [info.location, info.isp, info.asn].map(truncate).join(pipe);
  return `<section class="addr ${item.id}">
    <svg class="orb" aria-hidden="true"><use href="#icon-orb"/></svg>
    <h2 class="row">${icon(local ? 'nodes' : 'globe', 18)}${title}<span class="stat ${fail ? 'issue' : 'ok'}">${esc(status)}</span></h2>
    ${fail ? `<div class="row address"><h2>${issue(fail)}</h2>${retry(item)}</div>
      <small>${hint}</small>` :
      `<div class="row address"><span class="bigip">${esc(info.address)}</span>${copyButton(item, info)}</div>
      <div class="row tags">${metadata}</div>`}
  </section>`;
}

function ipCell(item, result, groups) {
  const info = details(item, result);
  const index = groups.get(result.ip).index;
  return `<div class="row ip"><i class="dot color-${index % 6}"></i>
    ${item.type ? `<span class="family">${family(result.ip)}</span>` : ''}
    <span class="cellip" title="${esc(info.address)}">${ipText(info.address)}</span>${copyButton(item, info)}</div>`;
}

function sourcePanel() {
  const state = pages.home;
  const groups = routeGroups(sources, state);
  const n = groups.size;
  return `<section class="panel">
    <div class="sect">${icon('nodes', 18, 'accent')}<h2>${t('多源 IP 对比', 'IP comparison')}</h2>
      <small>${t(`${n} 个出口 IP`, `${n} exit IP${n === 1 ? '' : 's'}`)}</small>
      ${button('split', t('查看网站分流', 'View split routing') + icon('chevron', 13), 'text push')}</div>
    <div class="src th"><span>${t('查询来源', 'Source')}</span><span>${t('区域', 'Region')}</span><span>${t('出口 IP', 'Exit IP')}</span>
      <span>${t('归属地', 'Location')}</span><span>${t('运营商', 'ISP')}</span><span class="num">${t('响应时间', 'Response')}</span></div>
    ${sources.map(item => {
      const result = state.results.get(item.id);
      const info = details(item, result);
      return `<div class="src"><span>${item.name}</span><span class="group">${category(item.g)}</span>
        ${result.error ? `<div class="row issue">${issue(result.error)}${retry(item)}</div><span class="muted">—</span><span class="muted">—</span>` :
          ipCell(item, result, groups) + truncate(info.location) + truncate(info.isp)}
        <span class="num">${latency(result)}</span></div>`;
    }).join('')}
  </section>`;
}

function connectivity() {
  const results = pages.home.results;
  const scale = Math.max(250, ...links.map(item => results.get(item.id).ms || 0));
  return `<section class="panel">
    <div class="sect">${icon('graph', 19, 'accent')}<h2>${t('网站连通性', 'Website connectivity')}</h2>
      <small class="push">${t('HTTPS 响应时间', 'HTTPS response time')}</small></div>
    <div class="links">${[0, 4].map(start => {
      const items = links.slice(start, start + 4);
      const count = items.filter(item => !results.get(item.id).error).length;
      return `<div class="linkgroup"><div class="linktitle row">${start ? t('国际网站', 'Global sites') : t('国内网站', 'Chinese sites')}
        <span class="push row ${count === 4 ? 'ok' : 'issue'}">${icon(count === 4 ? 'done' : 'warn', 14)}${count} / 4 ${t('可达', 'reachable')}</span></div>
        ${items.map(item => {
          const result = results.get(item.id), host = esc(item.domain);
          return `<div class="linkrow" data-host="${host}" title="${host}"><span>${esc(displayName(item))}</span>
            ${result.error ? `<span class="issue num">${issue(result.error)}</span>${retry(item)}` :
              `<progress class="${result.ms >= 200 ? 'slow' : result.ms >= 100 ? 'normal' : 'fast'}" value="${result.ms}" max="${scale}"></progress>
               <span class="num">${latency(result)}</span>`}</div>`;
        }).join('')}</div>`;
    }).join('')}</div>
  </section>`;
}

function overview() {
  return `<div class="ipgrid">${addresses.map(ipBlock).join('')}</div>${offline() ? empty() : sourcePanel() + connectivity()}`;
}


function table() {
  const state = pages.split;
  const groups = routeGroups(sites, state);
  const rows = visibleSites().map(item => {
    const result = state.results.get(item.id);
    const name = displayName(item);
    const available = item.timingOnly ? t('仅测连通性', 'Connectivity only') : t('未检测', 'Not tested');
    let data = `<span class="muted">${available}</span><span class="muted">—</span>`;
    if (result?.error === 'noIP') {
      const note = t('网站可达，但未提供出口 IP。', 'The site responded without an exit IP.');
      data = `<span class="row muted" title="${note}">${icon('done', 14, 'ok')}${resultLabel(item, result.error)}</span><span class="muted">—</span>`;
    } else if (result?.error) {
      data = `<span class="row issue">${icon('warn', 14)}${issue(result.error)}</span><span class="muted">—</span>`;
    } else if (result) {
      data = ipCell(item, result, groups) + truncate(details(item, result).location);
    }
    const action = result ? retry(item, !failed(result), !failed(result)) :
      button('retry:' + item.id, icon('play', 15), 'text ico', label(t('检测 ', 'Check ') + name) + (state.batch ? ' disabled' : ''));
    return `<div class="site">
      <div class="sitename" title="${esc(name)} · ${esc(item.domain)}"><b>${esc(name)}</b><small>${esc(item.domain)}</small></div>
      <span class="group">${category(item.g)}</span><span class="group">${category(item.type)}</span>${data}
      <span class="num">${latency(result)}</span><div class="action">${action}</div></div>`;
  });
  return `<div class="site th"><span>${t('网站', 'Website')}</span><span>${t('区域', 'Region')}</span><span>${t('分类', 'Category')}</span>
    <span>${t('网站看到的出口 IP', 'Exit IP seen by site')}</span><span>${t('归属地', 'Location')}</span><span class="num">${t('响应时间', 'Response')}</span><span class="action">${t('操作', 'Action')}</span></div>
    ${rows.join('') || `<div class="empty tiny">${icon('search', 30, 'muted')}<h3>${t('没有匹配的网站', 'No matching sites')}</h3>
      <small>${t('换个搜索词，或清除下方的筛选条件。', 'Try another search or clear the filters below.')}</small></div>`}`;
}

function routes() {
  const state = pages.split;
  const groups = routeGroups(sites, state);
  if (!groups.size) {
    const empty = !state.results.size;
    const title = offline() ? t('无法连接网络', 'No network connection') : empty ? t('比较不同网站的出口 IP', 'Compare website exit IPs') : t('没有网站返回出口 IP', 'No exit IPs returned');
    const note = offline() ? t('请检查网络连接，联网后重试。', 'Check your internet connection and retry.') : empty ? t('筛选要检测的网站，再点击右上角的检测按钮。', 'Filter sites, then click Check. ') + networkNotice() :
      t('部分网站不提供公网 IP。可达性和响应时间无法证明分流规则是否生效。', 'Some sites do not report an IP. Response times alone cannot confirm routing.');
    return `<div class="intro row"><div class="appicon">${icon('branch', 26)}</div><div><h2>${title}</h2><p>${note}</p></div></div>`;
  }
  const note = t('出口 IP 由目标网站返回，使用代理时可能与本机地址不同。', 'Sites report your exit IP. A proxy may use a different address from your device.');
  return `<small class="route-note">${note}</small><div class="routecards">${Array.from(groups, ([ip, {items, info, index}]) => {
    const n = items.length, active = filters.ip === ip;
    const location = info.location === '—' ? t('归属地未知', 'Unknown location') : info.location;
    const protocol = family(ip);
    return button('route:' + index, `<span class="row"><i class="dot"></i><strong class="truncate">${esc(location)}</strong>
      <span class="family">${protocol}</span>
      <span class="quantity push"><span class="count">${n}</span> ${t('个网站', n === 1 ? 'site' : 'sites')}</span></span>
      <span class="row"><span class="cellip">${ipText(info.address)}</span>
        ${protocol === 'IPv6' || info.hidden || info.isp === '—' ? '' : `<small class="push truncate">${esc(info.isp)}</small>`}</span>`,
      `routecard ${protocol} color-${index % 6}`, `${pressed(active)} title="${esc([location, protocol, info.address, info.isp].join(' · '))}"`);
  }).join('')}</div>`;
}

function split() {
  const items = sites.filter(item => filters.region === '全部地区' || item.g === filters.region);
  const tabs = categories.map(key => {
    const n = items.filter(item => key === '全部' || (key === '异常' ? failed(pages.split.results.get(item.id)) : item.type === key)).length;
    if (key === '异常' && !n) return '';
    return button('group:' + key, `${category(key)}<span>${n}</span>`, key === '异常' ? 'bad' : '', pressed(key === filters.type));
  });
  const options = ['全部地区', '国内', '国际'].map(key =>
    `<option value="${key}" ${filters.region === key ? 'selected' : ''}>${category(key)}</option>`);
  return `${routes()}
    <div class="filters">
      ${tabs.join('')}
      <select class="push" id="region" aria-label="${t('网站区域', 'Site region')}">${options.join('')}</select>
      <label class="search">${icon('search')}<input id="search" type="search" spellcheck="false" autocomplete="off" value="${esc(filters.query)}"
        placeholder="${t('搜索名称或域名', 'Name or domain')}" aria-label="${t('搜索网站', 'Find sites')}"></label>
    </div>
    <section class="panel sitetable" id="sitetable" aria-label="${t('网站检测结果', 'Website results')}">${table()}</section>`;
}

function offline() {
  // The LAN may still be usable without an internet connection.
  const remote = Array.from(page().results).filter(([id]) => id !== 'local');
  return remote.length > 0 && remote.every(([, result]) => result.error === 'offline');
}

function empty() {
  const {batch, stopped} = page(), home = tab === 'home';
  if (batch && !batch.retry) {
    const title = home ? t('正在检测网络', 'Checking network') : t('正在检测网站出口', 'Checking website exits');
    return `<div class="empty"><div class="appicon">${icon('refresh', 28, 'spin')}</div><h2>${title}</h2>
      <progress id="meter" max="${batch.ids.length}" value="${batch.pending.size}"></progress><p id="step">${progressLabel(batch)}</p>
      ${button('stop', t('停止检测', 'Stop'), '', batch.cancelling ? 'disabled' : '')}</div>`;
  }
  if (offline()) {
    return `<div class="empty"><div class="appicon issue">${icon('wifi', 28)}</div><h2>${t('无法连接网络', 'No network connection')}</h2>
      <p>${t('请检查 Wi-Fi 或网线连接，联网后再试。', 'Check your Wi-Fi or Ethernet connection, then try again.')}</p>
      ${button('run', t('重新尝试', 'Retry'), 'primary', batch ? 'disabled' : '')}</div>`;
  }
  const targets = [
    [t('IP 查询', 'IP lookup'), ['IP.SB', ...sources.map(displayName)]],
    [t('国内网站', 'Chinese sites'), links.slice(0, 4).map(displayName)],
    [t('国际网站', 'Global sites'), links.slice(4).map(displayName)]
  ];
  return `<div class="empty"><div class="appicon">${icon('globe', 28)}</div>
    <h2>${stopped ? t('已停止检测', 'Check stopped') : t('查看公网和本机 IP', 'Check your public and local IPs')}</h2>
    <p>${t('查看公网 IPv4 和本机 IP，核对国内外查询结果，<br>并测试 8 个常用网站的连通性。',
      'View your public IPv4 and local IP, compare providers<br>and test connectivity to eight popular websites.')}</p>
    <div class="destinations">${targets.map(([title, names]) =>
      `<div class="targets"><strong>${title}</strong><span>${esc(names.join(t('、', ', ')))}</span></div>`).join('')}</div>
    ${button('run', t('检测网络', 'Check network'), 'primary')}
    <small class="row">${icon('shield', 15)}${networkNotice()}</small></div>`;
}

function progressLabel(batch) {
  const ratio = `${batch.pending.size} / ${batch.ids.length}`;
  return batch.cancelling ? t('正在停止', 'Stopping') : t(`已完成 ${ratio} 项`, `${ratio} completed`);
}

function footer() {
  const {batch, stopped, results, time} = page();
  const items = currentItems();
  const failures = items.filter(item => failed(results.get(item.id))).length;
  const errors = Array.from(results.values()).filter(failed).length;
  const pending = !!batch;
  let status = t('尚未检测', 'Not checked');
  if (pending) status = batch.retry ? t('正在重试', 'Retrying') : t('检测中', 'Checking');
  else if (stopped) status = t('已停止', 'Stopped');
  else if (offline()) status = t('网络离线', 'Offline');
  else if (errors) status = t(`${errors > failures ? '共 ' : ''}${errors} 项异常`, `${errors} issue${errors === 1 ? '' : 's'}`);
  else if (results.size) status = tab === 'home' || results.size === sites.length ?
    t('检测完成', 'Complete') : t(`已检测 ${results.size} 项`, `${results.size} checked`);
  const tone = pending || stopped || !results.size ? '' : errors ? 'issue' : 'ok';
  const glyph = pending ? 'refresh' : tone === 'issue' ? 'warn' : tone === 'ok' ? 'done' : 'info';
  const retryLabel = errors > failures ? t(`重试当前 ${failures} 项`, `Retry ${failures} shown`) : t('重试异常项', 'Retry issues');
  const retryButton = failures && !pending && !offline() ? button('retry:all', retryLabel, 'text') : '';
  const showFilter = tab === 'split' && (!pending || batch.retry);
  return `<footer><span class="row ${tone}" role="status">${icon(glyph, 15, pending ? 'spin' : '')}${status}</span>${retryButton}
    ${time && !pending ? pipe + `<span>${t(time + ' 更新', 'Updated ' + time)}</span>` : ''}
    ${showFilter ? pipe + `<span id="match">${t('显示 ', '')}${items.length} / ${sites.length} ${t('个网站', 'sites')}</span>
      ${hasFilters() ? button('reset', t('清除筛选', 'Clear filters'), 'text') : ''}` : ''}
    <span class="push row extra">${icon('shield', 15)}${t('结果仅保留在当前窗口', 'Results stay in this window')}</span>
    <i class="pipe extra"></i>${button('info', icon('info', 15) + t('检测说明', 'About checks'), 'ghost')}</footer>`;
}


function render(resetScroll = false) {
  const state = page();
  const focused = document.activeElement;
  const oldScroll = $('sitetable')?.scrollTop;
  const previousRoute = document.querySelector('.routecards')?.scrollLeft;
  const action = focused?.dataset.act;
  const keyFocus = focused?.matches(':focus-visible');
  const cursor = focused?.id === 'search' ? focused.selectionStart : null;
  const loading = state.batch && !state.batch.retry;
  const content = loading ? empty() : tab === 'split' ? split() : state.results.size ? overview() : empty();
  $('app').innerHTML = `${toolbar()}<div class="body">${content}</div>${footer()}`;
  if ($('sitetable')) $('sitetable').scrollTop = resetScroll ? 0 : oldScroll ?? state.scroll ?? 0;
  if (previousRoute) document.querySelector('.routecards')?.scrollTo(previousRoute, 0);
  if (cursor !== null && $('search')) {
    $('search').focus({preventScroll: true});
    $('search').setSelectionRange(cursor, cursor);
  } else if (action && keyFocus) {
    document.querySelector(`[data-act="${action}"]`)?.focus({preventScroll: true});
  }
}

function toggleMenu(open) {
  menuOpen = open;
  $('choices').hidden = !open;
  document.querySelector('[data-act=menu]').setAttribute('aria-expanded', open);
}

function act(action, inMenu = false) {
  const [op, arg] = action.split(':');
  if (op !== 'menu' && !inMenu) toggleMenu(false);
  switch (op) {
    case 'home':
    case 'split':
      if (tab === 'split' && $('sitetable')) page().scroll = $('sitetable').scrollTop;
      tab = op;
      break;
    case 'run': return run();
    case 'stop': return stop();
    case 'retry': return run(arg);
    case 'ip': return copy(arg);
    case 'report': return copy();
    case 'info': return send({action: 'help'});
    case 'menu': return toggleMenu(!menuOpen);
    case 'hide': {
      const key = hideKeys[Number(arg)];
      privacy[key] = !privacy[key];
      break;
    }
    case 'route': {
      const ip = Array.from(routeGroups(sites, pages.split).keys())[Number(arg)];
      filters.ip = filters.ip === ip ? '' : ip;
      if (filters.type === '异常') filters.type = '全部';
      break;
    }
    case 'group':
      filters.type = arg;
      if (arg === '异常') filters.ip = '';
      break;
    case 'reset':
      Object.assign(filters, {region: '全部地区', type: '全部', query: '', ip: ''});
      break;
  }
  render(['route', 'group', 'reset'].includes(op));
}

function shortcut(key) {
  if (key === 'escape') {
    if (menuOpen) {
      toggleMenu(false);
      document.querySelector('[data-act=menu]').focus();
    } else if (document.activeElement?.id === 'search' && filters.query) {
      filters.query = '';
      render(true);
    } else stop();
  } else if (key === 'run') act('run');
  else if (key === 'search') {
    if (tab !== 'split') act('split');
    $('search')?.select();
  }
}

function settings(event) {
  const root = document.documentElement;
  english = event.language === 'en';
  root.lang = t('zh-CN', 'en');
  root.dataset.theme = event.theme;
  root.dataset.skin = event.skin;
  document.title = t('网络助手', 'Network Assistant');
  if (!started || defaultMask !== event.hideIP) privacy.ip = event.hideIP;
  defaultMask = event.hideIP;
}

window.networkEvent = event => {
  switch (event.type) {
    case 'init':
      if (started) return;
      settings(event);
      links = event.connectivity;
      homeItems = [...addresses, ...sources, ...links];
      const timingOnly = new Set(event.timingOnly);
      sites = event.sites.map(item => ({...item, timingOnly: timingOnly.has(item.id),
        search: [item.name, item.english, item.alias, item.domain].filter(Boolean).map(normalize)}));
      started = true;
      if (event.autoCheck) run();
      else render();
      break;
    case 'settings':
      settings(event);
      if (started) render();
      break;
    case 'result': {
      const batch = pages[event.page]?.batch;
      if (!batch || batch.cancelling || !batch.ids.includes(event.id)) return;
      const result = {...event};
      if (!Number.isFinite(result.ms)) delete result.ms;
      if (result.id === 'local') {
        result.ip = result.local?.ip || result.ip;
        if (!result.ip) result.error = 'noLocalIP';
      } else if (!result.error && !result.ip && !result.id.startsWith('l')) result.error = 'noIP';
      batch.pending.set(result.id, result);
      if (tab === event.page && $('meter')) {
        $('meter').value = batch.pending.size;
        $('step').textContent = progressLabel(batch);
      }
      break;
    }
    case 'finish': finish(event); break;
    case 'shortcut': if (started) shortcut(event.key); break;
    case 'copied': toast(event.success ? copyMessage : t('无法写入剪贴板', 'Could not write to the clipboard')); break;
  }
};

document.addEventListener('click', event => {
  const target = event.target.closest('button[data-act]');
  if (target && !target.disabled) act(target.dataset.act, !!target.closest('.menu'));
  else if (menuOpen && !event.target.closest('.privacy')) toggleMenu(false);
});

document.addEventListener('input', event => {
  if (event.target.id !== 'search') return;
  // Preserve the focused native search field and its IME composition.
  filters.query = event.target.value;
  $('sitetable').innerHTML = table();
  $('sitetable').scrollTop = 0;
  $('actions').innerHTML = actions();
  document.querySelector('footer').outerHTML = footer();
});

document.addEventListener('change', event => {
  if (event.target.id !== 'region') return;
  filters.region = event.target.value;
  filters.ip = '';
  if (filters.type === '异常' && !visibleSites().length) filters.type = '全部';
  render(true);
  $('region').focus({preventScroll: true});
});

document.addEventListener('keydown', event => {
  if (!started || event.isComposing) return;
  if (event.key === 'Escape') {
    event.preventDefault();
    shortcut('escape');
  } else if (event.metaKey && ['r', 'f'].includes(event.key)) {
    event.preventDefault();
    shortcut(event.key === 'r' ? 'run' : 'search');
  } else if (event.target.closest('.tabs') && ['ArrowLeft', 'ArrowRight'].includes(event.key)) {
    event.preventDefault();
    act(event.key === 'ArrowLeft' ? 'home' : 'split');
    document.querySelector(`[data-act="${tab}"]`).focus();
  }
});

send({action: 'ready'});
