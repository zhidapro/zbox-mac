(() => {
  'use strict';
  const split = text => text === '' ? [] : text.replace(/\r\n?/g, '\n').split('\n');
  function groupChanges(operations) {
    const groups = [];
    let left = 0, right = 0, group = null;
    for (const op of operations) {
      if (op.type === 'equal') { group = null; left++; right++; continue; }
      if (!group) { group = {leftStart: left, rightStart: right, leftEnd: left, rightEnd: right}; groups.push(group); }
      if (op.type === 'delete') group.leftEnd = ++left;
      else group.rightEnd = ++right;
    }
    return groups;
  }
  function mergeChange(left, right, group, target) {
    const source = target === 'right' ? 'left' : 'right';
    const texts = {left: split(left), right: split(right)};
    texts[target].splice(group[target + 'Start'], group[target + 'End'] - group[target + 'Start'], ...texts[source].slice(group[source + 'Start'], group[source + 'End']));
    return texts[target].join('\n');
  }
  const api = {split, groupChanges, mergeChange};
  if (typeof module !== 'undefined') module.exports = api;
  globalThis.ToolboxDiff = api;
})();
