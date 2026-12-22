/* Pure local editor operations. JSON numbers and object members never pass through JSON.parse. */
(() => {
  'use strict';
  class JSONIssue extends Error {
    constructor(message, offset) { super(message); this.offset = offset; }
  }
  function parseJSON(source) {
    if (source.length > 2_000_000) throw new JSONIssue('Input limit: 2,000,000 characters / 输入上限 200 万字符', 0);
    let offset = 0, nodes = 0;
    const duplicates = [];
    const skip = () => { while (/[ \t\n\r]/.test(source[offset] || '\0')) offset++; };
    const fail = message => { throw new JSONIssue(message, offset); };
    function string() {
      const start = offset++;
      while (offset < source.length) {
        const code = source.charCodeAt(offset);
        if (code < 32) fail('Control character in string / 字符串包含控制字符');
        offset++;
        if (code === 34) return {type: 'string', raw: source.slice(start, offset), start};
        if (code === 92) {
          const escape = source[offset];
          if (escape === 'u') {
            offset++;
            for (let i = 0; i < 4; i++, offset++) {
              if (!/[0-9a-fA-F]/.test(source[offset] || '')) fail('Invalid Unicode escape / Unicode 转义无效');
            }
          } else {
            if (!escape || !'"\\/bfnrt'.includes(escape)) fail('Invalid escape / 转义无效');
            offset++;
          }
        }
      }
      fail('Unterminated string / 字符串未闭合');
    }
    function value(depth) {
      skip(); const start = offset;
      if (++nodes > 50_000) fail('Structure limit: 50,000 values / 结构超过 5 万个值');
      if (depth > 256) fail('Nesting limit: 256 / 嵌套超过 256 层');
      const ch = source[offset];
      if (ch === '"') return string();
      if (ch === '{' || ch === '[') {
        const object = ch === '{', close = object ? '}' : ']'; offset++; skip();
        const children = [], keys = new Set();
        if (source[offset] === close) { offset++; return {type: object ? 'object' : 'array', children, start}; }
        while (offset < source.length) {
          let key;
          if (object) {
            if (source[offset] !== '"') fail('Expected quoted key / 属性名必须用双引号');
            key = string(); const decoded = JSON.parse(key.raw);
            if (keys.has(decoded)) duplicates.push({key: decoded, offset: key.start});
            keys.add(decoded); skip();
            if (source[offset++] !== ':') { offset--; fail('Expected colon / 缺少冒号'); }
          }
          const child = value(depth + 1); children.push({key, value: child}); skip();
          if (source[offset] === close) { offset++; return {type: object ? 'object' : 'array', children, start}; }
          if (source[offset++] !== ',') { offset--; fail('Expected comma or closing bracket / 缺少逗号或闭合括号'); }
          skip();
        }
        fail('Unclosed bracket / 括号未闭合');
      }
      const tail = source.slice(offset);
      const match = /^(?:-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?|true|false|null)/.exec(tail);
      if (!match) fail('Expected JSON value / 需要标准 JSON 值');
      offset += match[0].length;
      return {type: match[0] === 'null' ? 'null' : /^(true|false)$/.test(match[0]) ? 'boolean' : 'number', raw: match[0], start};
    }
    const tree = value(0); skip();
    if (offset !== source.length) fail('Unexpected trailing content / 末尾包含多余内容');
    return {tree, duplicates};
  }
  function formatJSON(tree, indent = '  ', compact = false, depth = 0) {
    if (tree.raw !== undefined) return tree.raw;
    const object = tree.type === 'object', left = object ? '{' : '[', right = object ? '}' : ']';
    if (!tree.children.length) return left + right;
    const children = tree.children.map(child => (child.key ? child.key.raw + (compact ? ':' : ': ') : '') + formatJSON(child.value, indent, compact, depth + 1));
    const output = compact ? left + children.join(',') + right : left + '\n' + children.map(text => indent.repeat(depth + 1) + text).join(',\n') + '\n' + indent.repeat(depth) + right;
    if (output.length > 4_000_000) throw new JSONIssue('Formatted output limit: 4,000,000 characters / 格式化结果超过 400 万字符', tree.start);
    return output;
  }
  function diffSequence(left, right, maxCells, leftKeys = left, rightKeys = right) {
    if ((left.length + 1) * (right.length + 1) > maxCells) throw new Error('Comparison size limit exceeded / 比对规模超限，请缩短文本');
    const width = right.length + 1, matrix = new Uint16Array((left.length + 1) * width);
    for (let i = left.length - 1; i >= 0; i--) {
      for (let j = right.length - 1; j >= 0; j--) matrix[i * width + j] = leftKeys[i] === rightKeys[j] ? 1 + matrix[(i + 1) * width + j + 1] : Math.max(matrix[(i + 1) * width + j], matrix[i * width + j + 1]);
    }
    let i = 0, j = 0; const result = [];
    while (i < left.length || j < right.length) {
      if (i < left.length && j < right.length && leftKeys[i] === rightKeys[j]) { result.push({type: 'equal', left: left[i++], right: right[j++]}); }
      else if (i < left.length && (j === right.length || matrix[(i + 1) * width + j] >= matrix[i * width + j + 1])) result.push({type: 'delete', left: left[i++]});
      else result.push({type: 'insert', right: right[j++]});
    }
    return result;
  }
  // Strip matching edges before allocating an LCS matrix. Keep both originals
  // on equal line operations (whitespace-insensitive equality can differ).
  function matchingEdges(a, b) {
    let start = 0, end = 0;
    while (start < a.length && start < b.length && a[start] === b[start]) start++;
    while (end < a.length - start && end < b.length - start &&
           a[a.length - 1 - end] === b[b.length - 1 - end]) end++;
    if (end) {
      // A repeated suffix can match an earlier unmatched token. Leave such
      // ties to the original LCS so the boundaries of merge buttons stay stable.
      const tail = new Set(a.slice(a.length - end));
      for (const tokens of [a, b]) {
        for (let i = start; i < tokens.length - end; i++) {
          if (tail.has(tokens[i])) return {start, end: 0};
        }
      }
    }
    return {start, end};
  }
  function diffLines(left, right, ignoreWhitespace = false) {
    if (left.length + right.length > 200_000) throw new Error('Input limit: 200,000 characters / 输入合计上限 20 万字符');
    const split = text => text === '' ? [] : text.replace(/\r\n?/g, '\n').split('\n');
    const a = split(left), b = split(right);
    if (a.length > 2000 || b.length > 2000) throw new Error('Line limit: 2,000 per side / 每侧上限 2000 行');
    // Normalize and intern each line once. The LCS inner loop compares integer
    // IDs while the output and merge operations still use the original lines.
    const ids = new Map();
    const key = line => {
      const text = ignoreWhitespace ? line.replace(/\s/g, '') : line;
      if (!ids.has(text)) ids.set(text, ids.size);
      return ids.get(text);
    };
    const aKeys = a.map(key), bKeys = b.map(key);
    const {start, end} = matchingEdges(aKeys, bKeys);
    const leftMiddle = a.slice(start, a.length - end), rightMiddle = b.slice(start, b.length - end);
    const leftKeys = aKeys.slice(start, a.length - end), rightKeys = bKeys.slice(start, b.length - end);
    let middle;
    if (leftMiddle.length * rightMiddle.length >= 65_536) {
      const keys = new Set(leftKeys);
      if (!rightKeys.some(id => keys.has(id))) {
        middle = leftMiddle.map(left => ({type: 'delete', left})).concat(rightMiddle.map(right => ({type: 'insert', right})));
      }
    }
    const equalLine = (left, right) => ({type: 'equal', left, right});
    return a.slice(0, start).map((line, i) => equalLine(line, b[i])).concat(
      middle ?? diffSequence(leftMiddle, rightMiddle, 4_004_001, leftKeys, rightKeys),
      a.slice(a.length - end).map((line, i) => equalLine(line, b[b.length - end + i])));
  }
  function inlineDiff(left, right, budget) {
    const a = Array.from(left), b = Array.from(right);
    const {start, end} = matchingEdges(a, b);
    const leftMiddle = a.slice(start, a.length - end), rightMiddle = b.slice(start, b.length - end);
    const result = [];
    if (start) result.push({type: 'equal', left: a.slice(0, start).join(''), right: b.slice(0, start).join('')});
    const cells = (leftMiddle.length + 1) * (rightMiddle.length + 1);
    // Without a common character, the LCS is empty and a replacement is exact.
    const alphabet = cells > 8192 && cells <= 250_000 ? new Set(leftMiddle) : null;
    if (cells <= 250_000 && (!alphabet || rightMiddle.some(char => alphabet.has(char)))) {
      if (budget) {
        if (cells > budget.remaining) return null;
        budget.remaining -= cells;
      }
      for (const op of diffSequence(leftMiddle, rightMiddle, 250_000)) result.push(op);
    } else {
      if (leftMiddle.length) result.push({type: 'delete', left: leftMiddle.join('')});
      if (rightMiddle.length) result.push({type: 'insert', right: rightMiddle.join('')});
    }
    if (end) result.push({type: 'equal', left: a.slice(-end).join(''), right: b.slice(-end).join('')});
    return result;
  }
  function diffWorkerSource() {
    return [diffSequence, matchingEdges, diffLines].map(fn => fn.toString()).join('\n') +
      '\nonmessage = ({data}) => { try { postMessage({ops: diffLines(...data)}) } catch (e) { postMessage({error: e.message}) } };';
  }
  const api = {parseJSON, formatJSON, diffLines, inlineDiff, diffWorkerSource};
  if (typeof module !== 'undefined') module.exports = api;
  globalThis.ToolboxEditors = api;
})();
