const Timestamp = (() => {
  'use strict';

  const formatters = new Map(), offsetFormatters = new Map();
  const days = 'Sun Mon Tue Wed Thu Fri Sat'.split(' ');
  const months = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ');
  const pad = (n, size = 2) => String(n).padStart(size, '0');
  const first = Date.parse('0000-01-01T00:00:00Z');
  const last = Date.parse('9999-12-31T23:59:59.999Z');
  let english = false;

  function setLanguage(language) { english = language === 'en'; }
  function fail(zh, en) { throw new Error(english ? en : zh); }
  function checked(ms) {
    if (!Number.isSafeInteger(ms) || ms < first || ms > last) {
      fail('时间超出范围，请使用 0000 至 9999 年之间的日期', 'Use a date between years 0000 and 9999.');
    }
    return ms || 0;
  }

  function detectUnit(text) {
    return /^[+-]?\d{12,}$/.test(String(text).trim()) ? 'ms' : 's';
  }

  function fromStamp(text, unit = 'auto') {
    const raw = String(text).trim();
    const match = /^([+-]?)(\d+)(?:\.(\d+))?$/.exec(raw);
    if (!match) fail('请输入数字时间戳', 'Enter a numeric timestamp.');
    const [, sign, integer, fraction = ''] = match;
    if (unit === 'auto') unit = detectUnit(raw);
    if (unit === 'ms' && fraction) fail('毫秒时间戳必须是整数', 'Milliseconds must be an integer.');
    if (fraction.length > 3) fail('秒数最多保留 3 位小数', 'Use at most 3 decimal places for seconds.');
    // Parse the fraction separately to preserve all milliseconds, including -0.001.
    const ms = unit === 'ms' ? Number(integer) : Number(integer) * 1000 + Number(fraction.padEnd(3, '0'));
    return checked(sign === '-' ? -ms : ms);
  }

  function stamp(ms, unit = 's') {
    return String(checked(ms) / (unit === 'ms' ? 1 : 1000));
  }

  // Date.UTC maps years 00–99 to 1900–1999. Set the full year explicitly.
  function wallTime(y, m, d, h, i, s, ms) {
    const time = new Date(0);
    time.setUTCFullYear(y, m - 1, d);
    time.setUTCHours(h, i, s, ms);
    return time.getTime();
  }

  function formatter(zone) {
    if (!formatters.has(zone)) {
      try {
        if (!zone) throw new RangeError();
        formatters.set(zone, new Intl.DateTimeFormat('en-US', {
          timeZone: zone, calendar: 'iso8601', hourCycle: 'h23', era: 'short',
          year: 'numeric', month: 'numeric', day: 'numeric',
          hour: 'numeric', minute: 'numeric', second: 'numeric'
        }));
      } catch {
        fail('请选择有效的时区', 'Choose a valid time zone.');
      }
    }
    return formatters.get(zone);
  }

  // Resolve the wall clock at an instant. Historical offsets can include seconds.
  function localTime(ms, zone) {
    if (zone === 'UTC') return ms;
    // Probe the offset at each exact instant, including across DST changes.
    // Reading a GMT offset avoids allocating all date parts for every probe.
    if (!offsetFormatters.has(zone)) {
      try {
        if (!zone) throw new RangeError();
        offsetFormatters.set(zone, new Intl.DateTimeFormat('en-US', {
          timeZone: zone, hour: 'numeric', hourCycle: 'h23', timeZoneName: 'longOffset'
        }));
      } catch { offsetFormatters.set(zone, null); }
    }
    const formatted = offsetFormatters.get(zone)?.format(ms);
    const match = formatted && / GMT(?:([+-])(\d\d):(\d\d)(?::(\d\d))?)?$/.exec(formatted);
    if (match) {
      if (!match[1]) return ms;
      const seconds = +match[2] * 3600 + +match[3] * 60 + Number(match[4] || 0);
      return ms + (match[1] === '-' ? -seconds : seconds) * 1000;
    }
    // Keep the parts-based calculation for engines with different GMT labels.
    const fields = {};
    for (const {type, value} of formatter(zone).formatToParts(ms)) fields[type] = value;
    const year = fields.era === 'BC' ? 1 - Number(fields.year) : Number(fields.year);
    return wallTime(year, +fields.month, +fields.day, +fields.hour, +fields.minute, +fields.second,
      ((ms % 1000) + 1000) % 1000);
  }

  // Probe both sides of a possible clock change. A local time may correspond to
  // zero instants (a gap) or two (a fold), including non-hour transitions.
  function matchingInstants(local, zone) {
    if (zone === 'UTC') return [local];
    const offsets = new Set();
    for (const hours of [-36, 0, 36]) {
      const t = local + hours * 3600000;
      offsets.add(localTime(t, zone) - t);
    }
    return [...offsets].map(o => local - o).filter(t => localTime(t, zone) === local);
  }

  function fromDate(text, zone) {
    const match = /^(\d{4})-(\d\d)-(\d\d)(?:[ T](\d\d):(\d\d)(?::(\d\d)(?:\.(\d{1,3}))?)?(?: *(Z|([+-])(\d\d):?(\d\d)))?)?$/i.exec(String(text).trim());
    if (!match) fail('请用 YYYY-MM-DD HH:mm:ss 或 ISO 8601 格式', 'Use YYYY-MM-DD HH:mm:ss or ISO 8601.');
    const [, y, m, d, h = 0, i = 0, s = 0, fraction = '', tz, sign, oh = 0, om = 0] = match;
    if (+h > 23 || +i > 59 || +s > 59) fail('请检查时、分、秒是否超出范围', 'Check the hour, minute and second.');
    const local = wallTime(+y, +m, +d, +h, +i, +s, Number(fraction.padEnd(3, '0')));
    const check = new Date(local);
    if (check.getUTCFullYear() !== +y || check.getUTCMonth() + 1 !== +m || check.getUTCDate() !== +d) {
      fail('日期不存在，请检查年月日', 'Invalid date. Check the year, month and day.');
    }
    if (tz) {
      if (+oh > 23 || +om > 59) fail('请检查时区偏移量', 'Check the UTC offset.');
      return checked(local - (sign === '-' ? -1 : 1) * (+oh * 60 + +om) * 60000);
    }
    const matches = matchingInstants(local, zone);
    if (!matches.length) fail('当地时钟跳过了这段时间，请换个时间', 'The clock skipped this time. Choose another time.');
    if (matches.length > 1) fail('当地时钟回拨，这一时间出现两次，请指定时区偏移量', 'This time occurs twice. Include the UTC offset.');
    return checked(matches[0]);
  }

  function parts(ms, zone) {
    const t = new Date(checked(localTime(checked(ms), zone)));
    return {
      y: t.getUTCFullYear(), m: t.getUTCMonth() + 1, d: t.getUTCDate(),
      h: t.getUTCHours(), i: t.getUTCMinutes(), s: t.getUTCSeconds(),
      ms: t.getUTCMilliseconds(), weekday: t.getUTCDay()
    };
  }

  const clock = p => [p.h, p.i, p.s].map(n => pad(n)).join(':');
  function date(ms, zone, forceMS = false) {
    const p = parts(ms, zone);
    const day = [pad(p.y, 4), pad(p.m), pad(p.d)].join('-');
    return day + ' ' + clock(p) + (p.ms || forceMS ? '.' + pad(p.ms, 3) : '');
  }

  function offset(ms, zone) {
    const difference = localTime(checked(ms), zone) - ms;
    const seconds = Math.abs(difference) / 1000;
    const hhmm = pad(Math.floor(seconds / 3600)) + ':' + pad(Math.floor(seconds / 60) % 60);
    return (difference < 0 ? '-' : '+') + hhmm + (seconds % 60 ? ':' + pad(seconds % 60) : '');
  }

  // Keep dates editable and reversible even when two instants share the same clock reading.
  function dateForInput(ms, zone, forceMS = false) {
    const local = localTime(checked(ms), zone);
    const text = date(local, 'UTC', forceMS);
    if (matchingInstants(local, zone).length < 2) return text;
    const suffix = offset(ms, zone);
    return suffix.length > 6 ? date(ms, 'UTC', forceMS) + 'Z' : text + ' ' + suffix;
  }

  // Neither wire format can represent a sub-minute offset. Use UTC in that case
  // instead of silently shifting the instant by rounding the historical offset.
  function iso(ms, zone) {
    const suffix = offset(ms, zone);
    if (suffix.length > 6) return date(ms, 'UTC').replace(' ', 'T') + 'Z';
    return date(ms, zone).replace(' ', 'T') + suffix;
  }

  function rfc(ms, zone) {
    const suffix = offset(ms, zone);
    const p = parts(ms, suffix.length > 6 ? 'UTC' : zone);
    const tz = suffix.length > 6 ? '+0000' : suffix.replace(':', '');
    return [days[p.weekday] + ',', pad(p.d), months[p.m - 1], pad(p.y, 4), clock(p), tz].join(' ');
  }

  const api = {parts, fromDate, fromStamp, stamp, date, dateForInput, offset, iso, rfc, detectUnit, setLanguage};
  if (typeof module !== 'undefined') module.exports = api;
  return api;
})();
