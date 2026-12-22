const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.join(__dirname,'../WebTools/sql');
const context = vm.createContext({TextDecoder,TextEncoder,atob,console});
for (const name of ['vendor/sqlparser-bytes.js','vendor/sqlparser.js','engine.js']) {
  vm.runInContext(fs.readFileSync(path.join(root,name),'utf8'),context,{filename:name});
}
const sql = vm.runInContext('SQL',context);

test('preserve original spelling, case and punctuation inside strings and quoted identifiers', () => {
  const query = 'SeLeCt "from", \'it\'\'s -- /* */\' AS MixedCase from t;';
  for (const [casing,select,from] of [['keep','SeLeCt','from'],['upper','SELECT','FROM'],['lower','select','from']]) {
    for (const indent of ['2','4','8','tab']) {
      const result = sql.process(query,'format',casing,indent);
      assert.ok(result.startsWith(select+'\n'+(indent==='tab'?'\t':' '.repeat(Number(indent)))+'"from",'));
      assert.ok(result.includes("'it''s -- /* */'"));
      assert.ok(result.includes('MixedCase\n'+from+' t;'));
    }
  }
});

test('preserve token boundaries, comments in compact mode and literal bodies in all modes', () => {
  const text = "select/* remove */1, 'x  y\n--inside', \"/*id*/\" -- keep\nfrom t where a - -1 > 3;";
  const compact = sql.process(text,'compact');
  assert.equal(sql.process('SELECT a, b FROM t WHERE val >= 1;', 'compact'), 'SELECT a,b FROM t WHERE val>=1;');
  assert.match(compact,/-- keep\nfrom/);
  assert.ok(compact.includes('/* remove */'));
  const clean = sql.process(text,'clean');
  assert.match(clean,/select 1/);
  assert.ok(!clean.includes('remove') && !clean.includes('keep'));
  for (const output of [compact,clean,sql.process(text,'format')]) {
    assert.ok(output.includes("'x  y\n--inside'") && output.includes('"/*id*/"'));
    assert.ok(output.includes('a - -1'));
  }
  assert.match(sql.process("select 'a' /* x */\n'b';",'compact'),/\*\/\n'b'/);
  assert.equal(sql.process('-- empty\n/* comment */','clean'),'');
  assert.equal(sql.process("select 'a'\n  'b';",'compact'),"select 'a'\n'b';");
  assert.equal(sql.process("select 'a' /* x\n*/ 'b';",'clean'),"select 'a'\n 'b';");
});

test('grammar checks every statement and reports precise source ranges', () => {
  for (const mode of ['format','clean','compact']) {
    for (const query of ['select 1;\nselect a,\nfrom t;', 'select * from', 'select 1 + from t;', "select 'unterminated", 'select (1 + 2', 'update t set a =', 'select 1 /* unfinished']) {
      assert.throws(() => sql.process(query,mode), error => {
        assert.ok(Number.isInteger(error.start));
        if (query.includes('a,')) assert.equal(query.slice(error.start,error.end),'from');
        if (query.endsWith(' from')) assert.equal(error.start,query.length);
        return true;
      });
    }
  }
});

test('a missing right operand points to the original clause even across comments', () => {
  for (const mode of ['format','clean','compact']) {
    for (const expr of ['1 *', 'price *', 'COUNT(*) *', 'a AND', 'a or', 'name LIKE']) {
      const query = "SELECT '🙂' FROM t;\nSELECT " + expr + ' /* missing */\nFrOm t;';
      assert.throws(() => sql.process(query, mode), error =>
        error.start === query.indexOf('FrOm') && query.slice(error.start, error.end) === 'FrOm', query);
    }
  }
});

test('wildcards, aggregate functions, aliases and complete binary expressions remain valid', () => {
  for (const query of [
    'SELECT /* columns */ * FROM t;', 'SELECT ALL * FROM t;', 'SELECT DISTINCT * FROM t;',
    'SELECT id, * FROM t;', 'SELECT t.* FROM t;', 'SELECT COUNT(*) AS "AND" FROM t;',
    'SELECT TOP 10 * FROM t;', 'SELECT TOP (10) * FROM t;', 'SELECT DISTINCT ON ((id)) * FROM t;',
    'SELECT TOP (10) PERCENT WITH TIES * FROM t;', 'SELECT TOP 5 PERCENT * FROM t;',
    'SELECT t.like FROM t;', 'SELECT t.and FROM t;', 'SELECT t.or FROM t;',
    'SELECT x AS like FROM t;', 'SELECT y FROM like WHERE y > 0;',
    'REVOKE ALL PRIVILEGES ON TABLE * FROM admins;',
    "SELECT price * qty, x AND y, x OR y, name LIKE 'A%' FROM t;"
  ]) {
    for (const mode of ['format','clean','compact']) assert.doesNotThrow(() => sql.process(query, mode), query);
  }
});

test('nested queries, joins, windows, DDL and DML round-trip through every operation', () => {
  const text = `CREATE TABLE scores (name VARCHAR(20), score INTEGER);
    INSERT INTO scores VALUES ('Lucy', 10);
    WITH ranked AS (SELECT name, DENSE_RANK() OVER (ORDER BY score DESC) AS n FROM scores)
    SELECT r.name FROM ranked AS r LEFT JOIN scores AS s ON r.name=s.name WHERE r.n=1;
    UPDATE scores SET score=score+1 WHERE name='Lucy'; DELETE FROM scores WHERE score<5;`;
  const tokens = input => Array.from(sql.tokenize(input)).filter(t=>t.type!=='space').map(t=>t.raw);
  for (const mode of ['format','clean','compact']) {
    const out = sql.process(text,mode);
    assert.deepEqual(tokens(out),tokens(text));
    assert.equal(sql.process(out,mode),out);
  }
});
