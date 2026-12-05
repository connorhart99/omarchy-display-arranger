const assert = require("assert");
const path = require("path");
const Model = require(path.join(__dirname, "..", "Model.js"));

// 1. logicalSize with rotation and scale
assert.deepStrictEqual(
  Model.logicalSize({ width: 1920, height: 1080, scale: 1, transform: 0 }),
  { width: 1920, height: 1080 }
);
assert.deepStrictEqual(
  Model.logicalSize({ width: 1920, height: 1080, scale: 1, transform: 1 }),
  { width: 1080, height: 1920 }
);
assert.deepStrictEqual(
  Model.logicalSize({ width: 1920, height: 1080, scale: 1, transform: 2 }),
  { width: 1920, height: 1080 }
);
assert.deepStrictEqual(
  Model.logicalSize({ width: 1920, height: 1080, scale: 1, transform: 3 }),
  { width: 1080, height: 1920 }
);
assert.deepStrictEqual(
  Model.logicalSize({ width: 3840, height: 2160, scale: 2, transform: 0 }),
  { width: 1920, height: 1080 }
);

// 2. snapPosition magnetic edge + center snap AND live overlap prevention
const pair = [
  { name: "DP-1", enabled: true, primary: true, x: 0, y: 0, width: 1920, height: 1080, scale: 1, transform: 0 },
  { name: "HDMI-A-1", enabled: true, primary: false, x: 1920, y: -420, width: 1920, height: 1080, scale: 1, transform: 1 }
];
const snapped = Model.snapPosition(pair, "HDMI-A-1", 1960, -400, 140);
assert.strictEqual(snapped.x, 1920);
assert.strictEqual(snapped.y, -420);
assert.strictEqual(snapped.guides.length, 2);

// Dragging straight over top of neighbor must never produce an overlap
const midOverlap = Model.snapPosition(pair, "DP-1", 1400, 0, 140);
assert.strictEqual(
  Model.hasAnyOverlap([
    Object.assign({}, pair[0], { x: midOverlap.x, y: midOverlap.y }),
    pair[1]
  ]),
  false
);

// 3. resolveDropLayout prevents overlap and snaps floating monitor flush
const overlapping = [
  { name: "DP-1", enabled: true, primary: true, x: 0, y: 0, width: 1920, height: 1080, scale: 1, transform: 0 },
  { name: "HDMI-A-1", enabled: true, primary: false, x: -649, y: -420, width: 1920, height: 1080, scale: 1, transform: 3 }
];
const resolved = Model.resolveDropLayout(overlapping, "HDMI-A-1");
assert.strictEqual(resolved[1].x, -1080);
assert.strictEqual(Model.hasAnyOverlap(resolved), false);

// 4. normalizeOrigin resolves overlaps and puts primary at (0, 0)
const norm = Model.normalizeOrigin(overlapping);
assert.strictEqual(norm[0].x, 0);
assert.strictEqual(norm[0].y, 0);
assert.strictEqual(norm[1].x, -1080);
assert.strictEqual(Model.hasAnyOverlap(norm), false);

// 5. sanitizeText neutralizes markup-shaped input
assert.strictEqual(
  Model.sanitizeText('<img src="https://example.invalid/x">BenQ'),
  'img src="https://example.invalid/x"BenQ'
);

// 6. Separate resolution and refresh rate options
const modes = Model.parseModeOptions(
  ["1920x1080@60.00Hz", "1920x1080@144.00Hz", "1920x1080@119.98Hz", "1280x720@60.00Hz"],
  1920,
  1080,
  144.001
);
const resOpts = Model.resolutionOptionsFor(modes, 1920, 1080);
assert.strictEqual(resOpts.length, 2);
assert.strictEqual(resOpts[0].value, "1920x1080");
assert.strictEqual(resOpts[0].label, "1920×1080");

const hzOpts = Model.refreshOptionsFor(modes, 1920, 1080, 144.001);
assert.strictEqual(hzOpts.length, 3);
assert.strictEqual(hzOpts[0].value, "144.00");
assert.strictEqual(hzOpts[0].label, "144 Hz");
assert.strictEqual(hzOpts[1].label, "120 Hz");
assert.strictEqual(hzOpts[2].label, "60 Hz");

// Switching to a resolution without 144Hz falls back to highest supported rate
assert.strictEqual(Model.pickRefreshForResolution(modes, 1280, 720, 144), 60);

console.log("All Model.js tests passed!");
