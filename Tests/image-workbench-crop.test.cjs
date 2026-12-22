const assert = require('node:assert/strict');
const {test} = require('node:test');
const fs = require('node:fs');
const vm = require('node:vm');
const ImageEngine = require('../WebTools/image-workbench/engine.js');

// Exercise the actual preview event handlers without a browser or native bridge.
const elements = new Map();
const element = selector => {
  if (!elements.has(selector)) elements.set(selector, {
    style: {}, dataset: {}, hidden: true, width: 1200, height: 800,
    classList: {add() {}, remove() {}},
    setAttribute() {}, addEventListener() {}, setPointerCapture() {}, replaceChildren() {},
    getBoundingClientRect() { return {left: 0, top: 0, width: 600, height: 400}; }
  });
  return elements.get(selector);
};
const context = vm.createContext({
  ImageEngine,
  document: {querySelector: element, querySelectorAll: () => []},
  window: {addEventListener() {}},
  ResizeObserver: class { observe() {} }
});
vm.runInContext(fs.readFileSync(require.resolve('../WebTools/image-workbench/app.js'), 'utf8'), context);
vm.runInContext(`
  preview = () => {};
  items = [{image: {width: 1200, height: 800}}];
  current = 'grid';
  options.grid.ratio = 'custom';
  options.grid.cropWidth = 600;
  options.grid.cropHeight = 400;
`, context);
const run = source => vm.runInContext(source, context);
const rect = () => JSON.parse(run('JSON.stringify(ImageEngine.selection(items[0].image, preparedOptions()))'));
const cropBefore = run('JSON.stringify(options.crop)');
run('updateCropBox()');
assert.equal(element('#cropBox').hidden, false);
assert.equal(element('#cropBox').dataset.tool, 'grid');

function drag(handle, dx, dy) {
  const event = {pointerId: 1, button: 0, clientX: 0, clientY: 0,
    target: {dataset: {cropHandle: handle}}, preventDefault() {}};
  element('#cropBox').onpointerdown(event);
  element('#cropBox').onpointermove({...event, clientX: dx, clientY: dy});
  element('#cropBox').onpointerup(event);
}

assert.deepEqual(rect(), {x: 300, y: 200, w: 600, h: 400});
drag('', 50, 25);
assert.deepEqual(rect(), {x: 400, y: 250, w: 600, h: 400});
drag('se', -50, -25);
assert.deepEqual(rect(), {x: 400, y: 250, w: 500, h: 350});
assert.equal(element('#cropWidth').value, 500);
assert.equal(element('#cropHeight').value, 350);
drag('nw', 25, 25);
assert.deepEqual(rect(), {x: 450, y: 300, w: 450, h: 300});
drag('ne', 25, -25);
assert.deepEqual(rect(), {x: 450, y: 250, w: 500, h: 350});
drag('sw', -25, 25);
assert.deepEqual(rect(), {x: 400, y: 250, w: 550, h: 400});
drag('', 2000, 2000);
assert.deepEqual(rect(), {x: 650, y: 400, w: 550, h: 400});
element('#cropBox').onkeydown({key: 'ArrowLeft', preventDefault() {}});
element('#cropBox').onkeydown({key: 'ArrowUp', shiftKey: true, preventDefault() {}});
assert.deepEqual(rect(), {x: 649, y: 390, w: 550, h: 400});
assert.equal(run('JSON.stringify(options.crop)'), cropBefore);

run("options.grid = defaults(); options.grid.ratio = '1'");
drag('se', -100, -50);
assert.deepEqual(rect(), {x: 200, y: 0, w: 650, h: 650});
assert.equal(run('JSON.stringify(options.crop)'), cropBefore);
run("current = 'crop'; updateCropBox()");
assert.equal(element('#cropBox').dataset.tool, 'crop');
drag('se', -100, -50);
assert.deepEqual(rect(), {x: 200, y: 0, w: 650, h: 650});
run('compare = true; updateCropBox()');
assert.equal(element('#cropBox').hidden, true);
console.log('Crop and grid preview interaction checks passed');

test('batch rename expands only template tags, keeping the original name literal', () => {
  run("current = 'rename'; options.rename.template = '{原名}_{序号}_{日期}_{时间}_{原名}'");
  const nameFor = run('nameFor');
  const time = new Date(2026, 0, 2, 3, 4, 5);
  for (const base of ['A.B', '$&', '$$', "$'", '原图{序号}{日期}{时间}']) {
    const item = {file: {name: base + '.PNG'}};
    assert.equal(nameFor(item, 1, time), base + '_02_20260102_030405_' + base + '.PNG');
  }
});

function input(key, value, valid = true) {
  const type = typeof value === 'string' ? 'select-one' : 'number';
  element('#controls').oninput({target: {dataset: {key}, type, value, validity: {valid}}});
}

test('switching compression to quality ignores an invalid hidden target', () => {
  run("current = 'compress'; options.compress = defaults()");
  input('mode', 'target');
  input('target', 0, false);
  assert.throws(() => run('preparedOptions()'), /invalid_arguments/);
  input('mode', 'quality');
  assert.equal(run('preparedOptions().quality'), 80);
});

test('switching resize to percentage ignores invalid hidden pixel dimensions', () => {
  run("current = 'resize'; options.resize = defaults()");
  input('width', -1, false);
  assert.throws(() => run('preparedOptions()'), /invalid_arguments/);
  input('resizeMode', 'percent');
  assert.equal(run('preparedOptions().percent'), 80);
});

test('locked dimensions never show zero for a valid one-pixel side', () => {
  run("current = 'resize'; options.resize = defaults(); items[0].image = {width: 100, height: 10}");
  input('width', 1);
  assert.equal(Number(element('#height').value), 1);
  run('items[0].image = {width: 10, height: 100}');
  input('height', 1);
  assert.equal(Number(element('#width').value), 1);
});

test('locked batch resize uses the last edited side for preview and worker output', async () => {
  let response;
  const worker = vm.createContext({
    postMessage(result) { response = result; },
    OffscreenCanvas: class {
      getContext() { return {drawImage() {}}; }
      async convertToBlob({type}) { return {type}; }
    }
  });
  worker.self = worker;
  for (const script of ['image-worker.js', 'engine.js']) {
    vm.runInContext(fs.readFileSync(require.resolve('../WebTools/image-workbench/' + script), 'utf8'), worker);
  }
  const engine = vm.runInContext('ImageEngine', worker);
  async function check(width, height, expected) {
    const settings = run('preparedOptions()');
    const image = {width, height, close() {}};
    const preview = engine.renderSingle(image, 'resize', settings);
    assert.deepEqual([preview.width, preview.height], expected);
    await worker.onmessage({data:{tool:'resize', files:[{type:'image/png'}], images:[image], settings}});
    assert.equal(response.error, undefined);
    const [result] = response.results;
    assert.deepEqual([result.width, result.height], expected);
  }
  run("current = 'resize'; options.resize = defaults(); items[0].image = {width: 500, height: 1000}");
  input('height', 399);
  assert.equal(Number(element('#width').value), 200);
  await check(500, 1000, [200, 399]);
  run('items[0].image = {width: 1200, height: 600}; controls()');
  assert.equal(run('opt("width")'), 798);
  await check(1200, 600, [798, 399]);
  run('items[0].image = {width: 10, height: 100}; controls()');
  input('height', 1);
  await check(10, 100, [1, 1]);
  input('width', 30);
  await check(500, 1000, [30, 60]);
  run('items[0].image = {width: 8, height: 256}; controls()');
  input('width', 1080);
  await check(8, 256, [8, 256]);
  input('height', -1, false);
  assert.throws(() => run('preparedOptions()'), /invalid_arguments/);
});
