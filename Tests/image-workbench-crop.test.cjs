const assert = require('node:assert/strict');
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
