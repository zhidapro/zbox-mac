// The parser checks grammar. All three transforms operate on the original spelling of tokens.
const SQL = (() => {
  const words = list => new Set(list.trim().split(/\s+/));
  const keywords = words(`
    ABS ACTION ADD ALL ALTER AND ANY ARE ARRAY AS ASC ASSERTION AT AUTHORIZATION AVG BEGIN
    BETWEEN BIGINT BINARY BIT BLOB BOOLEAN BOTH BY CALL CASCADE CASCADED CASE CAST CEIL CHAR
    CHARACTER CHARACTER_LENGTH CHECK CLOB CLOSE COALESCE COLLATE COLLATION COLUMN COMMIT
    CONNECT CONSTRAINT CONSTRAINTS CONTINUE CONVERT CORR COUNT CREATE CROSS CUBE CUME_DIST
    CURRENT CURRENT_DATE CURRENT_ROW CURRENT_TIME CURRENT_TIMESTAMP CURRENT_USER CURSOR
    CYCLE DATE DAY DEALLOCATE DEC DECIMAL DECLARE DEFAULT DELETE DENSE_RANK DESC DESCRIBE
    DISTINCT DOUBLE DROP EACH ELSE END ESCAPE EXCEPT EXEC EXECUTE EXISTS EXPLAIN EXTERNAL
    EXTRACT FALSE FETCH FILTER FIRST FIRST_VALUE FLOAT FLOOR FOLLOWING FOR FOREIGN FROM FULL
    FUNCTION GENERATED GLOBAL GRANT GROUP GROUPING GROUPS HAVING HOUR IDENTITY IN INDEX
    INDICATOR INNER INOUT INSERT INT INTEGER INTERSECT INTERVAL INTO IS ISOLATION JOIN
    LAG LANGUAGE LARGE LAST LAST_VALUE LATERAL LEAD LEADING LEFT LIKE LIMIT LOCAL LOCALTIME
    LOCALTIMESTAMP LOWER MATCH MATCHED MAX MERGE MIN MINUTE MONTH NATIONAL NATURAL NCHAR
    NEXT NO NONE NOT NTH_VALUE NTILE NULL NULLIF NULLS NUMERIC OCTET_LENGTH OF OFFSET ON
    ONLY OPEN OPTION OR ORDER OUT OUTER OVER OVERLAPS PARTITION PERCENT_RANK POSITION
    PRECISION PRECEDING PREPARE PRIMARY PROCEDURE RANGE RANK READ REAL RECURSIVE REFERENCES
    RELEASE RESTRICT RETURN RETURNS REVOKE RIGHT ROLLBACK ROLLUP ROW ROWS ROW_NUMBER
    SAVEPOINT SCHEMA SECOND SELECT SESSION_USER SET SETS SMALLINT SOME START SUBSTRING SUM
    SYMMETRIC SYSTEM_USER TABLE TEMPORARY THEN TIME TIMESTAMP TO TRAILING TRANSACTION
    TRIGGER TRIM TRUE TRUNCATE UNBOUNDED UNION UNIQUE UNKNOWN UPDATE UPPER USER USING VALUE
    VALUES VARCHAR VARYING VIEW WHEN WHERE WINDOW WITH WITHIN WITHOUT WORK WRITE YEAR ZONE
  `);
  const clauses = words('SELECT FROM WHERE HAVING GROUP ORDER WINDOW UNION INTERSECT EXCEPT VALUES SET RETURNING FETCH OFFSET LIMIT WITH');
  const joinPrefixes = words('INNER LEFT RIGHT FULL CROSS NATURAL');
  const comparisonOperators = words('= <> != < > <= >= ||');
  const binaryOperators = words('= <> != < > <= >= + - * / % ||');
  const maxInput = 512000;
  const maxOutput = 4000000;

  function tokenize(text) {
    // A quoted string, quoted identifier or prefixed literal is always a single token.
    const pattern = /\s+|--[^\r\n]*|\/\*|(?:[nNxXbB]|[uU]&)?'(?:''|[^'])*(?:'|$)|(?:[uU]&)?"(?:""|[^"])*(?:"|$)|[\p{L}_][\p{L}\p{M}\p{N}_$]*|(?:\d+(?:\.\d*)?|\.\d+)(?:[Ee][+-]?\d+)?|<>|!=|>=|<=|\|\||::|./gsuy;
    const tokens = [];
    let match;
    while ((match = pattern.exec(text))) {
      let raw = match[0], type = 'symbol';
      if (raw === '/*') {
        let depth = 1;
        const delimiter = /\/\*|\*\//g;
        delimiter.lastIndex = pattern.lastIndex;
        let next;
        while (depth && (next = delimiter.exec(text))) depth += next[0] === '/*' ? 1 : -1;
        pattern.lastIndex = depth ? text.length : delimiter.lastIndex;
        raw = text.slice(match.index, pattern.lastIndex);
        type = 'comment';
      } else if (raw.startsWith('--')) type = 'comment';
      else if (/^\s/u.test(raw)) type = 'space';
      else if (/^(?:[nxb]|u&)?'/i.test(raw)) type = 'string';
      else if (/^(?:u&)?"/i.test(raw)) type = 'identifier';
      else if (/^[\d.]/.test(raw) && raw !== '.') type = 'number';
      else if (/^[\p{L}_]/u.test(raw)) type = keywords.has(raw.toUpperCase()) ? 'keyword' : 'identifier';
      tokens.push({raw, type, start: match.index, key: type === 'keyword' ? raw.toUpperCase() : ''});
    }
    return tokens;
  }

  function locateError(error, text, tokens) {
    const message = String(error.message || error).replace(/^sql parser error: /i, '');
    const location = message.match(/ at Line: (\d+), Column: (\d+)$/i);
    let start = text.length;
    if (location) {
      const lines = text.split('\n');
      const row = Math.min(Number(location[1]), lines.length) - 1;
      start = lines.slice(0, row).reduce((n, line) => n + line.length + 1, 0)
        + Array.from(lines[row]).slice(0, Number(location[2]) - 1).join('').length;
    }
    // The grammar sometimes reports its lookahead location after consuming the offending word.
    const found = message.match(/found: (.+?) at Line:/i)?.[1];
    const token = found && tokens.filter(t => t.start <= start && t.raw === found).at(-1);
    if (token) start = token.start;
    return Object.assign(new Error(message.replace(/ at Line: \d+, Column: \d+$/i, '')), {
      start, end: token ? start + token.raw.length : Math.min(start + 1, text.length)
    });
  }

  function endsOperand(token) {
    return token && (['identifier','number','string'].includes(token.type) ||
      token.raw === ')' || ['END','NULL','TRUE','FALSE','CURRENT_DATE','CURRENT_TIMESTAMP'].includes(token.key));
  }

  function format(tokens, mode, casing, indent) {
    const unit = indent === 'tab' ? '\t' : ' '.repeat(Number(indent));
    let pending = '', prev, length = 0, previousBinary = false, removedComment = false;
    const output = [], frames = [{list: false, query: false, clause: ''}];
    let queryDepth = 0;
    for (const t of tokens) {
      const {raw, key, type} = t;
      if (type === 'space') { pending += raw; continue; }
      if (type === 'comment' && mode === 'clean') {
        // Keep a separator in a/**/b and preserve a line break between SQL string fragments.
        removedComment = true;
        pending += /[\r\n]/.test(raw) ? '\n' : ' ';
        continue;
      }
      const hasNewline = /[\r\n]/.test(pending);
      let gap = pending ? ' ' : '';
      const lineComment = prev?.raw.startsWith('--');
      const continuedString = t.continuesLiteral;
      const punctuation = [',', ';', ')'].includes(raw) || prev?.raw === '(';
      if (punctuation) gap = '';
      if (mode === 'compact' && (prev?.raw === ',' ||
          comparisonOperators.has(raw) && prev?.type !== 'symbol' ||
          comparisonOperators.has(prev?.raw) && type !== 'symbol')) gap = '';
      if (mode === 'clean') {
        // Drop the empty line left by a standalone comment; keep the next line's indentation.
        const lastBreak = pending.lastIndexOf('\n');
        gap = !removedComment ? pending : lastBreak < 0 ? ' ' : pending.slice(lastBreak);
      }
      const binary = binaryOperators.has(raw) && endsOperand(prev);
      let frame = frames.at(-1);
      const nested = !prev || prev.raw === '(';
      if (mode === 'format') {
        let level = queryDepth;
        let newLine = false;
        if (binary || previousBinary) gap = ' ';
        if (raw === ')' && frames.length > 1) {
          const closed = frames.pop();
          if (closed.query) { level = --queryDepth; newLine = true; }
          frame = frames.at(-1);
        } else if (frames.length > 1 && nested && (key === 'SELECT' || key === 'WITH')) {
          frame.query = true; level = ++queryDepth; newLine = true;
        }
        if (clauses.has(key) || joinPrefixes.has(key) || key === 'JOIN') {
          frame.list = key === 'SELECT' || key === 'SET';
          frame.clause = key;
          const sameJoin = key === 'JOIN' && (joinPrefixes.has(prev?.key) || prev?.key === 'OUTER') ||
            joinPrefixes.has(key) && prev?.key === 'NATURAL';
          newLine ||= !sameJoin && !(key === 'FROM' && prev?.key === 'DISTINCT');
        } else if (frame.list && (prev?.key === 'SELECT' && !['DISTINCT','ALL'].includes(key) ||
                  prev?.raw === ',' || ['ALL','DISTINCT'].includes(prev?.key))) {
          newLine = true; level++;
        } else if (['WHERE','HAVING','JOIN'].includes(frame.clause) && ['AND','OR','ON'].includes(key)) {
          newLine = true; level++;
        }
        if (prev?.raw === ';' || lineComment || (type === 'comment' && hasNewline)) newLine = true;
        if (newLine) gap = '\n' + unit.repeat(level);
        if (raw === '(') frames.push({list: false, query: false, clause: ''});
      }
      if ((lineComment || continuedString) && !/[\r\n]/.test(gap)) gap = '\n';
      if (!prev) gap = '';
      const spelling = mode === 'format' && key && casing !== 'keep'
        ? (casing === 'upper' ? key : key.toLowerCase()) : raw;
      length += gap.length + spelling.length;
      if (length > maxOutput) throw new RangeError('output_limit');
      output.push(gap, spelling);
      prev = t; previousBinary = binary; pending = ''; removedComment = false;
    }
    return output.join('');
  }

  function grammarInput(text, tokens) {
    let previous, changes = [], copied = 0, needsOperand = false, afterModifier = false;
    const modifierGroups = [];
    for (const token of tokens) {
      if (token.type === 'space' || token.type === 'comment') continue;
      // The ANSI parser accepts some clause keywords as unquoted operands.
      if (needsOperand && ['FROM','WHERE','GROUP','HAVING','ORDER'].includes(token.key)) {
        throw Object.assign(new Error('Expected an expression, found: ' + token.raw), {
          start: token.start, end: token.start + token.raw.length
        });
      }
      if (previous?.raw.startsWith("'") && token.raw.startsWith("'")) {
        const close = previous.start + previous.raw.length - 1;
        const boundary = text.slice(close, token.start + 1);
        if (/[\r\n]/.test(boundary)) {
          token.continuesLiteral = true;
          changes.push(text.slice(copied, close), boundary.replace(/[^\r\n]/gu, ' '));
          copied = token.start + 1;
        }
      }
      // Require a left operand before treating a wildcard or a name like
      // t.like as an operator. TOP (10) and DISTINCT ON (id) can precede *.
      needsOperand = token.raw === '*' ? !afterModifier && endsOperand(previous)
        : binaryOperators.has(token.raw) ||
          (['AND','OR','LIKE'].includes(token.key) && endsOperand(previous)) ||
          (token.key === 'LIKE' && previous?.key === 'NOT');
      const followsTop = /^TOP$/i.test(previous?.raw);
      if (token.raw === '(') modifierGroups.push(followsTop || previous?.key === 'ON');
      afterModifier = token.raw === ')' ? modifierGroups.pop()
        : (followsTop && token.type === 'number') || (afterModifier && /^(PERCENT|WITH|TIES)$/i.test(token.raw));
      previous = token;
    }
    return changes.length ? changes.join('') + text.slice(copied) : text;
  }

  function process(text, mode, casing = 'keep', indent = '2') {
    if (text.length > maxInput) throw new RangeError('input_limit');
    const tokens = tokenize(text);
    try { validateSQL(grammarInput(text, tokens)); }
    catch (error) { throw error.start == null ? locateError(error, text, tokens) : error; }
    return format(tokens, mode, casing, indent);
  }
  return {tokenize, process, maxInput};
})();
