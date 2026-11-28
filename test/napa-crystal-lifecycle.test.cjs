const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

test('home glass creates no canvas or wallpaper request on the login page', () => {
  const source = fs.readFileSync(path.join(__dirname, '../public/scripts/napa-crystal.js'), 'utf8');
  const card = { querySelectorAll: () => [] };
  const pageStyles = { classList: { contains: () => false } };
  const window = { addEventListener() {} };
  const observers = class { observe() {} };
  let canvasCount = 0;
  let wallpaperCount = 0;
  let frame;
  vm.runInNewContext(source, {
    window,
    document: {
      documentElement: { dataset: {} },
      body: pageStyles,
      querySelectorAll: () => [card],
      addEventListener() {},
      createElement() { canvasCount += 1; }
    },
    Image: class { constructor() { wallpaperCount += 1; } },
    IntersectionObserver: observers,
    MutationObserver: observers,
    ResizeObserver: observers,
    matchMedia: () => ({ matches: false, addEventListener() {} }),
    requestAnimationFrame(callback) { frame = callback; return 1; }
  });
  window.NapaCrystal.refresh();
  frame();
  assert.equal(canvasCount, 0);
  assert.equal(wallpaperCount, 0);
  assert.equal(window.NapaCrystal.status().canvases, 0);
});
