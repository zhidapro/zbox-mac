const {test} = require('node:test');
const assert = require('node:assert/strict');
const {diffLines, diffWorkerSource} = require('../WebTools/shared/editors.js');
const {groupChanges, mergeChange} = require('../WebTools/diff/model.js');

test('contiguous edits form one hunk with independent line boundaries', () => {
  const groups = groupChanges(diffLines('a\nold\ndeleted\nz', 'a\nnew\nz\nadded'));
  assert.deepEqual(groups, [
    {leftStart: 1, leftEnd: 3, rightStart: 1, rightEnd: 2},
    {leftStart: 4, leftEnd: 4, rightStart: 3, rightEnd: 4},
  ]);
  assert.equal(mergeChange('a\nold\ndeleted\nz', 'a\nnew\nz\nadded', groups[0], 'right'), 'a\nold\ndeleted\nz\nadded');
  assert.equal(mergeChange('a\nold\ndeleted\nz', 'a\nnew\nz\nadded', groups[0], 'left'), 'a\nnew\nz');
});
test('merge handles insertions, deletions, empty inputs, Unicode and final newlines in both directions', () => {
  for (const [left, right] of [['', 'new'], ['old', ''], ['a\n', 'a'], ['a', '\na'], ['你好🙂\n旧', '你好🙃\n新\n'], ['a\nb\nc', 'a\nc'], ['a', 'x\na\ny']]) {
    for (const target of ['left', 'right']) {
      let a = left, b = right, attempts = 0;
      while (a !== b) {
        assert.ok(attempts++ < 10);
        const group = groupChanges(diffLines(a, b))[0];
        const merged = mergeChange(a, b, group, target);
        if (target === 'left') a = merged; else b = merged;
      }
      assert.equal(a, target === 'left' ? right : left);
    }
  }
});
test('merging with ignored whitespace preserves target text outside the chosen block', () => {
  const left = ' a \nold\n z ', right = 'a\nnew\nz';
  const [group] = groupChanges(diffLines(left, right, true));
  assert.equal(mergeChange(left, right, group, 'right'), 'a\nold\nz');
  assert.equal(mergeChange(left, right, group, 'left'), ' a \nnew\n z ');
});
test('repeated single-block merges reconstruct the source across generated inputs', () => {
  let seed = 54321;
  const random = () => String((seed = (seed * 1664525 + 1013904223) >>> 0) % 7);
  for (let i = 0; i < 80; i++) {
    const source = Array.from({length: i % 17}, random).join('\n');
    let target = Array.from({length: (i * 3) % 19}, random).join('\n'), count = 0;
    while (source !== target) {
      assert.ok(count++ < 40);
      target = mergeChange(source, target, groupChanges(diffLines(source, target))[0], 'right');
    }
  }
});
test('repeated suffixes retain independently mergeable insertions', () => {
  for (const ignoreSpace of [false, true]) {
    const right = ignoreSpace ? 'B\n A\nA ' : 'B\nA\nA';
    const groups = groupChanges(diffLines('A', right, ignoreSpace));
    assert.equal(groups.length, 2);
    assert.equal(mergeChange('A', right, groups[0], 'right'), right.slice(2));
  }
});
test('large comparisons keep original lines and merge boundaries in the worker', () => {
  const left = Array.from({length: 600}, (_, i) => '  item ' + i);
  const right = left.map((line, i) => i % 2 ? line.trim() : 'edit ' + i);
  const args = [left.join('\n'), right.join('\n'), true];
  const operations = diffLines(...args);
  assert.deepEqual(operations.filter(op => op.left !== undefined).map(op => op.left), left);
  assert.deepEqual(operations.filter(op => op.right !== undefined).map(op => op.right), right);
  assert.equal(groupChanges(operations).length, 300);
  let result;
  require('node:vm').runInNewContext(diffWorkerSource() + '\nonmessage({data: args});', {
    args, postMessage: message => { result = structuredClone(message); }
  });
  assert.deepEqual(result, {ops: operations});
});
