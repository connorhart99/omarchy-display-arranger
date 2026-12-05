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

// 2. snapPosition magnetic edge + center snap
const pair = [
  { name: "DP-1", enabled: true, primary: true, x: 0, y: 0, width: 1920, height: 1080, scale: 1, transform: 0 },
  { name: "HDMI-A-1", enabled: true, primary: false, x: 1920, y: -420, width: 1920, height: 1080, scale: 1, transform: 1 }
];
const snapped = Model.snapPosition(pair, "HDMI-A-1", 1960, -400, 140);
assert.strictEqual(snapped.x, 1920);
assert.strictEqual(snapped.y, -420);
assert.strictEqual(snapped.guides.length, 2);

// 3. resolveDropLayout prevents overlap and snaps floating monitor flush
const overlapping = [
  { name: "DP-1", enabled: true, primary: true, x: 0, y: 0, width: 1920, height: 1080, scale: 1, transform: 0 },
  { name: "HDMI-A-1", enabled: true, primary: false, x: 1500, y: -300, width: 1920, height: 1080, scale: 1, transform: 1 }
];
const resolved = Model.resolveDropLayout(overlapping, "HDMI-A-1");
assert.strictEqual(resolved[1].x, 1920);

const floating = [
  { name: "DP-1", enabled: true, primary: true, x: 0, y: 0, width: 1920, height: 1080, scale: 1, transform: 0 },
  { name: "HDMI-A-1", enabled: true, primary: false, x: -2000, y: 0, width: 1920, height: 1080, scale: 1, transform: 1 }
];
const resolvedLeft = Model.resolveDropLayout(floating, "HDMI-A-1");
assert.strictEqual(resolvedLeft[1].x, -1080);

// 4. normalizeOrigin puts primary at (0, 0)
const shifted = [
  { name: "HDMI-A-1", enabled: true, primary: false, x: 1920, y: -420, width: 1920, height: 1080, scale: 1, transform: 1 },
  { name: "DP-1", enabled: true, primary: true, x: 3000, y: 0, width: 1920, height: 1080, scale: 1, transform: 0 }
];
const norm = Model.normalizeOrigin(shifted);
assert.strictEqual(norm[1].x, 0);
assert.strictEqual(norm[1].y, 0);
assert.strictEqual(norm[0].x, -1080);
assert.strictEqual(norm[0].y, -420);

// 5. sanitizeText neutralizes markup-shaped input
assert.strictEqual(
  Model.sanitizeText('<img src="https://example.invalid/x">BenQ'),
  'img src="https://example.invalid/x"BenQ'
);

// 6. parseModeOptions deduplicates and sorts descending
const modes = Model.parseModeOptions(
  ["1920x1080@60.00Hz", "1920x1080@144.00Hz", "1920x1080@59.94Hz", "1280x720@60.00Hz"],
  1920,
  1080,
  60
);
assert.strictEqual(modes[0].value, "1920x1080@144.00");
assert.strictEqual(modes[0].label, "1920×1080 @ 144 Hz");
assert.strictEqual(modes[1].value, "1920x1080@60.00");

console.log("All Model.js tests passed!");
