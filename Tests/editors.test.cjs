const {test} = require('node:test');
const assert = require('node:assert/strict');
const {parseJSON, formatJSON, diffLines, inlineDiff} = require('../WebTools/shared/editors.js');

test('JSON keeps raw numeric precision, order, exponent and all duplicate keys', () => {
  const source = '{"z":900719925474099312345,"a":0.12345678901234567890,"z":-0,"n":1.234567890123456789e+99}';
  const parsed = parseJSON(source);
  assert.equal(formatJSON(parsed.tree, '  ', true), source);
  assert.deepEqual(parsed.duplicates.map(x => x.key), ['z']);
  assert.equal(formatJSON(parsed.tree, '    '), '{\n    "z": 900719925474099312345,\n    "a": 0.12345678901234567890,\n    "z": -0,\n    "n": 1.234567890123456789e+99\n}');
});
test('JSON duplicate keys detect decoded Unicode escapes and nested object scope', () => {
  const parsed = parseJSON('{"a":1,"\\u0061":2,"obj":{"a":3},"arr":[{"x":1,"x":2}]}');
  assert.deepEqual(parsed.duplicates.map(x => x.key), ['a', 'x']);
});
test('JSON rejects nonstandard syntax and preserves source with an error offset', () => {
  for (const source of ['{"x":1,}', '[1,]', '{x:1}', '01', '+1', 'NaN', 'undefined', '/*x*/{}', '[true false]', '"unterminated', '"\\x20"', '"\n"', '1e', '-', '1.', '{}{}', '', '\uFEFF{}']) {
    assert.throws(() => parseJSON(source), error => Number.isInteger(error.offset));
  }
  assert.throws(() => parseJSON('['.repeat(258) + '0' + ']'.repeat(258)), /Nesting limit/);
});
test('JSON locates invalid string characters and incomplete escapes in the original text', () => {
  for (const [source, bad] of [
    ['{"x":"🙂\\q"}', 'q'], ['{"bad\\u01G0":0}', 'G'], ['"a\nb"', '\n'], ['"a\tb"', '\t'],
    ['"\\u12"', '"'], ['"\\u12', null], ['"abc\\', null]
  ]) {
    const offset = bad === null ? source.length : source.lastIndexOf(bad);
    assert.throws(() => parseJSON(source), error => error.offset === offset, JSON.stringify(source));
  }
});
test('JSON accepts standard primitives, escaped strings and nesting', () => {
  for (const source of ['null', 'true', '-0', '-0.5e-30', '"a\\n\\u4e2d\\\\\\\""', ' [1, 2, {"a": false}]\r\n']) {
    const formatted = formatJSON(parseJSON(source).tree);
    assert.deepEqual(JSON.parse(formatted), JSON.parse(source));
  }
});
test('diff recognizes line insertions, removals, trailing newline and identical inputs', () => {
  assert.deepEqual(diffLines('a\nb', 'a\nc').map(x => x.type), ['equal', 'delete', 'insert']);
  assert.deepEqual(diffLines('', 'new').map(x => x.type), ['insert']);
  assert.deepEqual(diffLines('a\n', 'a').map(x => x.type), ['equal', 'delete']);
  assert.equal(diffLines('same', 'same').filter(x => x.type !== 'equal').length, 0);
  assert.equal(diffLines(' a \t', 'a', true).filter(x => x.type !== 'equal').length, 0);
  assert.equal(diffLines(' a', 'a').filter(x => x.type !== 'equal').length, 2);
  assert.equal(diffLines('a\r\nb', 'a\nb').filter(x => x.type !== 'equal').length, 0);
});
test('diff inline changes preserve Unicode and both inputs', () => {
  const a = '你好🙂 hello world', b = '你好🙃 hello there';
  const parts = inlineDiff(a, b);
  assert.equal(parts.map(x => x.left ?? '').join(''), a);
  assert.equal(parts.map(x => x.right ?? '').join(''), b);
  assert.ok(parts.some(x => x.type === 'insert'));
  assert.ok(parts.some(x => x.type === 'delete'));
});
test('diff line operations reconstruct both inputs across generated cases', () => {
  let state = 12345;
  const random = () => ((state = (state * 1664525 + 1013904223) >>> 0) % 9).toString();
  for (let n = 0; n < 100; n++) {
    const a = Array.from({length: n % 21}, random), b = Array.from({length: (n * 3) % 24}, random);
    const operations = diffLines(a.join('\n'), b.join('\n'));
    assert.deepEqual(operations.filter(x => x.left !== undefined).map(x => x.left), a);
    assert.deepEqual(operations.filter(x => x.right !== undefined).map(x => x.right), b);
  }
  assert.throws(() => diffLines('x\n'.repeat(2001), 'x'), /Line limit/);
});
