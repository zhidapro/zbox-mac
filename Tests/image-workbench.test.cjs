const assert = require('node:assert/strict');
const {test} = require('node:test');
const E = require('../WebTools/image-workbench/engine.js');
assert.deepEqual(E.cropRect(1200, 800, 1, .5, .5), {x:200,y:0,w:800,h:800});
assert.deepEqual(E.cropRect(1200, 800, 1, 1, .5), {x:400,y:0,w:800,h:800});
assert.deepEqual(E.cropRect(7, 5, 0), {x:0,y:0,w:7,h:5});
global.document = {createElement(){return {width:0,height:0,getContext(){return {drawImage(...args){this.args=args}}}}}};
let pieces=E.split({width:7,height:5});
assert.equal(pieces.length, 9);
assert.equal(pieces.reduce((sum, p) => sum + p.width * p.height, 0), 35);
assert.deepEqual(pieces.map(p=>p.width), [2,2,3,2,2,3,2,2,3]);
assert.deepEqual(pieces.map(p=>p.height), [1,1,1,2,2,2,2,2,2]);
assert.throws(()=>E.canvas(0,1), /image_too_large/);
assert.deepEqual([E.canvas(7680,4320).width, E.canvas(7680,4320).height], [7680,4320]);
assert.throws(()=>E.canvas(9000,9000), /image_too_large/);
console.log('Image geometry checks passed');

test('batch shrinking rounds each resulting side to at least one pixel', () => {
  for (const [image, settings, expected] of [
    [{width: 32, height: 32}, {resizeMode: 'percent', percent: 1}, [1, 1]],
    [{width: 800, height: 10}, {resizeMode: 'pixels', width: 80, lock: true}, [80, 1]],
    [{width: 800, height: 10}, {resizeMode: 'pixels', width: 8, lock: true}, [8, 1]],
    [{width: 10, height: 100}, {resizeMode: 'pixels', width: 200, height: 1}, [10, 1]]
  ]) {
    const result = E.renderSingle(image, 'resize', settings);
    assert.deepEqual([result.width, result.height], expected);
  }
});
