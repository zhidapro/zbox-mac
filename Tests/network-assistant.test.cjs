const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.join(__dirname, '../Sources/NetworkAssistantPlugin/Resources');
const sites = JSON.parse(fs.readFileSync(path.join(root, 'sites.json'), 'utf8'));
const script = new vm.Script(fs.readFileSync(path.join(root, 'app.js'), 'utf8'));
const connectivity = Array.from({length:8}, (_, i) => ({
  id:'l' + i, name:i === 5 ? 'X/Twitter' : '站点' + i,
  english:i === 5 ? 'X/Twitter' : 'Site' + i, domain:i === 5 ? 'x.com' : 'site.example'
}));
const local = {ip:'192.168.1.28', kind:'wifi', interface:'en0', mask:'255.255.255.0', gateway:'192.168.1.1'};

// Drive the WebKit bridge without touching the network or system clipboard.
function ui(prefs = {}) {
  const sent = [], listeners = {}, app = {}, fields = {app, choices:{}, region:{focus(){}}};
  const document = {
    documentElement:{dataset:{}}, getElementById:id => fields[id],
    addEventListener:(name, handler) => { listeners[name] = handler; },
    querySelector:() => ({setAttribute(){}})
  };
  const window = {webkit:{messageHandlers:{network:{postMessage:msg => sent.push(structuredClone(msg))}}}};
  script.runInNewContext({document, window});
  const event = window.networkEvent;
  assert.deepEqual(sent.pop(), {action:'ready'});
  const initial = {language:'zh', theme:'light', skin:'clear-sky', hideIP:false, autoCheck:false, ...prefs};
  event({...initial, type:'init', connectivity, sites});
  const click = act => listeners.click({target:{closest:() => ({dataset:{act}, closest:() => null})}});
  const result = (page, id, payload) => event({type:'result', page, id, ...payload});
  const finish = (page, cancelled = false) => event({type:'finish', page, cancelled});
  const report = () => { click('report'); return sent.pop().text; };
  const settings = values => event({...initial, type:'settings', ...values});
  const region = value => listeners.change({target:{id:'region', value}});
  return {click, event, result, finish, report, settings, region, sent, html:() => app.innerHTML};
}

test('opening and changing preferences are local, auto-check starts the overview just once', () => {
  const view = ui();
  assert.deepEqual(view.sent, []);
  assert.match(view.html(), /IP\.SB/);
  assert.match(view.html(), /X\/Twitter/);
  view.settings({language:'en', autoCheck:true, theme:'dark', skin:'minimal'});
  assert.match(view.html(), /Check your public and local IPs/);
  view.click('split');
  assert.match(view.html(), /IP\.SB/);
  assert.deepEqual(view.sent, []);
  const auto = ui({autoCheck:true});
  auto.settings({autoCheck:true});
  assert.equal(auto.sent.length, 1);
  assert.deepEqual(auto.sent[0], {action:'run', page:'home', ids:['v4','local','s0','s1','s2','s3','l0','l1','l2','l3','l4','l5','l6','l7']});
});

test('overview escapes results and applies privacy to the display, tooltips and clipboard', () => {
  const view = ui({autoCheck:true});
  const ips = ['203.0.113.4', local.ip, '198.51.100.1', local.mask, local.gateway];
  for (const id of view.sent.pop().ids) {
    const data = id === 'local' ? {ip:local.ip, local} : id.startsWith('l') ? {ms:25} : {
      ip:ips[['s2','s3'].includes(id) ? 2 : 0],
      location:'<svg onload="bad">', isp:'Test ISP', asn:'AS64500'
    };
    view.result('home', id, data);
  }
  view.finish('home');
  assert.match(view.html(), /data-host="x\.com"/);
  assert.match(view.html(), /&lt;svg onload=&quot;bad&quot;&gt;/);
  assert.doesNotMatch(view.html(), /<svg onload=/);
  assert.match(view.report(), /X\/Twitter  x\.com  25 ms/);
  for (const text of ['本机 IP', 'Wi-Fi · en0', '子网掩码 ' + local.mask, '网关 ' + local.gateway, local.ip]) {
    assert.ok(view.html().includes(text));
    assert.ok(view.report().includes(text));
  }
  view.click('ip:v4');
  assert.deepEqual(view.sent.pop(), {action:'copy', text:ips[0]});
  view.click('ip:local');
  assert.deepEqual(view.sent.pop(), {action:'copy', text:local.ip});
  view.click('hide:0');
  view.settings({theme:'dark'});
  view.click('ip:v4');
  view.click('ip:local');
  assert.deepEqual(view.sent, []);
  const hidden = view.html() + view.report();
  for (const ip of ips) assert.ok(!hidden.includes(ip));
  view.click('hide:0');
  view.click('hide:1');
  const masked = view.html() + view.report();
  assert.ok(masked.includes(ips[2]));
  for (const ip of [ips[0], local.ip, local.gateway, local.mask]) assert.ok(!masked.includes(ip));
  view.click('ip:local');
  assert.deepEqual(view.sent, []);
  view.click('hide:1');
  view.settings({hideIP:true});
  for (const ip of ips) assert.ok(!(view.html() + view.report()).includes(ip));
});

test('split checks and retry apply to filtered identifiers, never infer an address for a reachable site', () => {
  const view = ui();
  const ids = sites.filter(item => item.type === 'AI' && item.g === '国际').map(item => item.id);
  assert.ok(ids.length > 1);
  view.click('split');
  view.region('国际');
  view.click('group:AI');
  view.click('run');
  assert.deepEqual(view.sent.pop(), {action:'run', page:'split', ids});
  view.result('split', ids[0], {ms:18});
  for (const id of ids.slice(1)) view.result('split', id, {ip:'203.0.113.17', ms:53, location:'Paris'});
  view.finish('split');
  assert.match(view.html(), /未返回 IP/);
  assert.match(view.report(), /未返回 IP  18 ms/);
  assert.equal(view.report().split('\n').length, ids.length + 1);
  assert.doesNotMatch(view.html(), /retry:all|group:异常/);
  view.click('retry:' + ids[0]);
  assert.deepEqual(view.sent.pop(), {action:'run', page:'split', ids:[ids[0]]});
  view.result('split', ids[0], {ip:'198.51.100.7', location:'Tokyo'});
  view.finish('split');
  assert.doesNotMatch(view.html(), /未返回 IP/);
  assert.match(view.html(), /data-act="route:1"/);
  view.click('hide:2');
  assert.doesNotMatch(view.html() + view.report(), /203\.0\.113|198\.51\.100|Paris|Tokyo/);
});

test('local address can recover without replacing IPv4, and does not require a mask or gateway', () => {
  const view = ui({autoCheck:true});
  for (const id of view.sent.pop().ids) {
    const result = id === 'local' ? {error:'noLocalIP'} : id.startsWith('l') ? {ms:20} : {ip:'203.0.113.24'};
    view.result('home', id, result);
  }
  view.finish('home');
  assert.match(view.html(), /未找到本机 IP/);
  assert.match(view.html(), /以太网/);
  view.click('retry:local');
  assert.deepEqual(view.sent.pop(), {action:'run', page:'home', ids:['local']});
  view.result('home', 'local', {ip:local.ip, local:{ip:local.ip, kind:'ethernet', interface:'en5'}});
  view.finish('home');
  const copy = view.report();
  assert.match(copy, /IPv4  203\.0\.113\.24/);
  assert.match(copy, /本机 IP  192\.168\.1\.28  以太网 · en5  子网掩码 —  网关 —/);
  view.settings({language:'en'});
  assert.match(view.html(), /Ethernet · en5/);
  assert.match(view.report(), /Subnet mask —  Gateway —/);
});

test('local details and retry remain available when the internet is offline', () => {
  const view = ui({autoCheck:true});
  for (const id of view.sent.pop().ids) {
    view.result('home', id, id === 'local' ? {ip:local.ip, local} : {error:'offline'});
  }
  view.finish('home');
  assert.match(view.html(), /无法连接网络/);
  assert.match(view.html(), /Wi-Fi · en0/);
  view.click('ip:local');
  assert.deepEqual(view.sent.pop(), {action:'copy', text:local.ip});
  view.click('run');
  for (const id of view.sent.pop().ids) {
    view.result('home', id, {error:id === 'local' ? 'noLocalIP' : 'offline'});
  }
  view.finish('home');
  assert.match(view.html(), /未找到本机 IP/);
  assert.doesNotMatch(view.html() + view.report(), /192\.168|255\.255/);
  view.click('retry:local');
  assert.deepEqual(view.sent.pop(), {action:'run', page:'home', ids:['local']});
  view.result('home', 'local', {ip:local.ip, local});
  view.finish('home');
  assert.match(view.html(), /Wi-Fi · en0/);
});

test('timing-only websites are labelled separately', () => {
  const view = ui({timingOnly:['r0']});
  view.click('split');
  view.click('retry:r0');
  view.result('split', 'r0', {ms:15, error:'noIP'});
  view.finish('split');
  assert.match(view.report(), /仅测连通性  15 ms/);
  assert.doesNotMatch(view.html(), /未返回 IP|group:异常|data-act="route:0"/);
});

test('split groups, filters and copies full addresses, including IPv6 exits with the same prefix', () => {
  const view = ui();
  const ips = ['198.51.100.12', '2001:db8:1111:2222:3333:4444:5555:6821', '2001:db8:1111:2222:3333:4444:5555:68ac'];
  view.click('split');
  view.click('run');
  const ids = view.sent.pop().ids;
  ids.forEach((id, i) => view.result('split', id, {ip:ips[i % ips.length], ms:21}));
  view.finish('split');
  assert.match(view.html(), /网站看到的出口 IP/);
  assert.equal(view.html().match(/data-act="route:/g).length, 3);
  for (const [index, ip] of ips.entries()) {
    const protocol = index === 0 ? 'IPv4' : 'IPv6';
    assert.ok(view.html().includes('class="family">' + protocol));
    assert.ok(view.html().replaceAll('<wbr>', '').includes('>' + ip + '</span>'));
    assert.ok(view.report().includes(protocol + '  ' + ip));
  }
  view.click('route:2');
  const copy = view.report();
  assert.ok(copy.includes(ips[2]) && !copy.includes(ips[1]));
  view.click('ip:' + ids[2]);
  assert.deepEqual(view.sent.pop(), {action:'copy', text:ips[2]});
  view.click('hide:0');
  const hidden = view.html() + view.report();
  for (const ip of ips) assert.ok(!hidden.includes(ip));
});

test('cancellation keeps completed results and ignores late events, including with both pages running', () => {
  const view = ui({autoCheck:true});
  view.click('split');
  const id = sites[0].id;
  view.click('retry:' + id);
  view.result('split', id, {ip:'192.0.2.1'});
  view.finish('split');
  view.click('run');
  view.result('split', id, {ip:'192.0.2.2'});
  view.event({type:'shortcut', key:'escape'});
  assert.deepEqual(view.sent.pop(), {action:'cancel', page:'split'});
  view.finish('split', true);
  view.result('split', id, {ip:'192.0.2.3'});
  assert.match(view.report(), /192\.0\.2\.1/);
  assert.doesNotMatch(view.report(), /192\.0\.2\.[23]/);
  view.click('home');
  assert.match(view.html(), /正在检测网络/);
  for (const homeID of view.sent[0].ids) view.result('home', homeID, {error:'offline'});
  view.finish('home');
  assert.match(view.html(), /无法连接网络/);
});
