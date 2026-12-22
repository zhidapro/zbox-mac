const {test} = require('node:test');
const assert = require('node:assert/strict');
const T = require('../WebTools/timestamp/engine.js');
const shanghai = 'Asia/Shanghai', ny = 'America/New_York';

test('unit detection handles signs, the 12-digit boundary and decimal seconds', () => {
  for (const [raw, unit, expected] of [
    ['0', 's', 0], [' 946684800 ', 's', 946684800000],
    ['+99999999999', 's', 99999999999000], ['100000000000', 'ms', 100000000000],
    ['-100000000000', 'ms', -100000000000], ['1700000000123', 'ms', 1700000000123],
    ['100000000000.1', 's', 100000000000100], ['-0.001', 's', -1]
  ]) {
    assert.equal(T.detectUnit(raw), unit);
    assert.equal(T.fromStamp(raw), expected);
  }
  assert.equal(T.fromStamp('123', 'ms'), 123);
  assert.equal(T.fromStamp('100000000000', 's'), 100000000000000);
});

test('integer milliseconds round-trip exactly through seconds and milliseconds', () => {
  for (const ms of [-62167219200000, -12340, -1, 0, 1, 999, 1000, 1700000000123, 253402300799999]) {
    for (const unit of ['s', 'ms']) assert.equal(T.fromStamp(T.stamp(ms, unit), unit), ms);
  }
  assert.equal(T.stamp(-12340, 's'), '-12.34');
  assert.equal(T.stamp(-1, 's'), '-0.001');
  assert.equal(T.fromStamp('-0.000'), 0);
  for (const raw of ['', '1.0001', '2e4', '0xff', 'NaN', 'Infinity', '1 2', '1.', '--1', '1'.repeat(1000)]) {
    assert.throws(() => T.fromStamp(raw));
  }
  assert.throws(() => T.fromStamp('1.0', 'ms'), /整数/);
});

test('epoch, negative time, subsecond formatting and named zones', () => {
  assert.deepEqual(T.parts(0, shanghai), {y:1970, m:1, d:1, h:8, i:0, s:0, ms:0, weekday:4});
  assert.equal(T.date(0, 'UTC', true), '1970-01-01 00:00:00.000');
  assert.equal(T.date(-1, 'UTC'), '1969-12-31 23:59:59.999');
  assert.equal(T.date(-1, ny), '1969-12-31 18:59:59.999');
  assert.equal(T.iso(-1, shanghai), '1970-01-01T07:59:59.999+08:00');
  assert.equal(T.rfc(0, shanghai), 'Thu, 01 Jan 1970 08:00:00 +0800');
  assert.equal(T.rfc(0, ny), 'Wed, 31 Dec 1969 19:00:00 -0500');
  assert.equal(T.offset(1700000000000, 'Asia/Kathmandu'), '+05:45');
  assert.equal(T.offset(1700000000000, 'America/St_Johns'), '-03:30');
  assert.throws(() => T.date(0, 'Invalid/Zone'), /时区/);
});

test('calendar parsing accepts explicit offsets and rejects rollover and invalid times', () => {
  assert.equal(T.fromDate('1970-01-01', 'UTC'), 0);
  assert.equal(T.fromDate('1970-01-01 08:00', shanghai), 0);
  assert.equal(T.fromDate('1970-01-01T08:00:00+08:00', ny), 0);
  assert.equal(T.fromDate('1969-12-31 18:30 -0530', shanghai), 0);
  assert.equal(T.fromDate('2024-02-29T00:00:00.1Z', ny), Date.parse('2024-02-29T00:00:00.100Z'));
  for (const raw of ['2025-02-29', '1900-02-29', '2026-00-01', '2026-04-31', '2026-12-00',
    '2026-01-01 24:00', '2026-01-01 12:60', '2026-01-01 12:00:60', '2026-01-01 12:00:00.1234',
    '2026-01-01T12:00+24:00', '2026-01-01T12:00-12:60', '2026-01-01 02:00 UTC', '']) {
    assert.throws(() => T.fromDate(raw, shanghai));
  }
});

test('years 0000–9999 are enforced on both UTC and displayed dates', () => {
  for (const text of ['0000-01-01 00:00:00', '0099-12-31 23:59:59', '1582-10-10 12:00:00', '9999-12-31 23:59:59.999']) {
    assert.equal(T.date(T.fromDate(text, 'UTC'), 'UTC'), text);
    assert.equal(T.date(T.fromDate(text, 'Etc/UTC'), 'Etc/UTC'), text);
  }
  assert.throws(() => T.fromStamp('-62167219200001', 'ms'), /范围/);
  assert.throws(() => T.fromStamp('253402300800', 's'), /范围/);
  assert.throws(() => T.fromDate('0000-01-01T00:00+01:00', 'UTC'), /范围/);
  assert.throws(() => T.fromDate('9999-12-31T23:59:59-01:00', 'UTC'), /范围/);
  assert.throws(() => T.date(253402300799999, shanghai), /范围/);
  assert.throws(() => T.parts(-62167219200000, ny), /范围/);
});

test('DST gaps and folds require explicit resolution, including non-hour transitions', () => {
  assert.throws(() => T.fromDate('2024-03-10 02:30', ny), /跳过/);
  assert.throws(() => T.fromDate('2024-11-03 01:30', ny), /两次/);
  assert.throws(() => T.fromDate('2024-10-06 02:15', 'Australia/Lord_Howe'), /跳过/);
  assert.throws(() => T.fromDate('2024-04-07 01:45', 'Australia/Lord_Howe'), /两次/);
  assert.throws(() => T.fromDate('2011-12-30', 'Pacific/Apia'), /跳过/);
  const earlier = T.fromDate('2024-11-03T01:30:00-04:00', ny);
  const later = T.fromDate('2024-11-03T01:30:00-05:00', ny);
  assert.equal(later - earlier, 3600000);
  assert.equal(T.date(earlier, ny), T.date(later, ny));
  assert.equal(T.iso(earlier, ny), '2024-11-03T01:30:00-04:00');
  assert.equal(T.iso(later, ny), '2024-11-03T01:30:00-05:00');
});

test('editable dates distinguish repeated clocks and round-trip through batch reversal', () => {
  assert.equal(T.dateForInput(0, 'UTC'), '1970-01-01 00:00:00');
  assert.equal(T.dateForInput(-1, ny), '1969-12-31 18:59:59.999');
  for (const [zone, raw] of [
    [ny, '2024-11-03 01:30:00.000 -04:00'], [ny, '2024-11-03 01:30:00.000 -05:00'],
    ['Australia/Lord_Howe', '2024-04-07 01:45:00.125 +11:00'],
    ['Australia/Lord_Howe', '2024-04-07 01:45:00.125 +10:30']
  ]) {
    const ms = T.fromDate(raw, zone);
    assert.equal(T.dateForInput(ms, zone, true), raw);
    assert.equal(T.fromDate(T.dateForInput(ms, zone), zone), ms);
  }
});

test('historical offsets with seconds preserve the instant in standard output', () => {
  const ms = Date.parse('1900-01-01T00:00:00.123Z');
  assert.equal(T.offset(ms, shanghai), '+08:05:43');
  assert.equal(T.date(ms, shanghai), '1900-01-01 08:05:43.123');
  assert.equal(T.fromDate(T.date(ms, shanghai), shanghai), ms);
  assert.equal(T.iso(ms, shanghai), '1900-01-01T00:00:00.123Z');
  assert.equal(T.fromDate(T.iso(ms, shanghai), ny), ms);
  assert.equal(T.rfc(ms, shanghai), 'Mon, 01 Jan 1900 00:00:00 +0000');
});

test('unrecognized GMT labels fall back to calendar fields at the same instant', () => {
  const source = require('node:fs').readFileSync(require.resolve('../WebTools/timestamp/engine.js'), 'utf8');
  function DateTimeFormat(locale, options) {
    if (options.timeZoneName) return {format: () => '14 local time'};
    return new Intl.DateTimeFormat(locale, options);
  }
  const fallback = require('node:vm').runInNewContext(source + '\nTimestamp', {Intl: {DateTimeFormat}});
  for (const [zone, raw] of [
    [shanghai, '1900-01-01T00:00:00.123Z'], [ny, '2024-11-03T05:30:00Z'],
    [ny, '2024-11-03T06:30:00Z'], ['Asia/Kathmandu', '2024-01-01T00:00:00Z']
  ]) {
    const ms = Date.parse(raw);
    assert.equal(fallback.dateForInput(ms, zone), T.dateForInput(ms, zone));
    assert.equal(fallback.offset(ms, zone), T.offset(ms, zone));
  }
});

test('English feedback can be changed back to Chinese without changing conversion', () => {
  T.setLanguage('en');
  try {
    assert.throws(() => T.fromStamp('abc'), /numeric timestamp/);
    assert.throws(() => T.fromDate('2026-02-30', shanghai), /Invalid date/);
    assert.throws(() => T.fromDate('2024-11-03 01:30', ny), /occurs twice/);
    assert.throws(() => T.date(0, 'Invalid/Zone'), /time zone/);
    assert.equal(T.fromDate('1970-01-01 08:00', shanghai), 0);
  } finally {
    T.setLanguage('zh-CN');
  }
  assert.throws(() => T.fromStamp('abc'), /时间戳/);
});
