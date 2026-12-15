const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const html = fs.readFileSync(require("node:path").join(__dirname, "..", "block-blast.html"), "utf8");
const start = html.indexOf("/* ===== Tunable scoring and animation timings ===== */");
const end = html.indexOf("/* ===== AD CONFIG: paste your links / snippets here ===== */", start);
assert.ok(start >= 0 && end > start, "Scoring config/functions must exist in block-blast.html");
const source = html.slice(start, end) + "\n;({SCORE, comboPoints, movePoints, advanceCombo})";
const api = vm.runInNewContext(source, { document: { documentElement: { style: { setProperty() {} } } } });

// Current approved balanced scoring: 1 point per placed cell, line base
// 10/25/45/70, and +5 for each combo level above level 1.
assert.equal(api.comboPoints(0), 0);
assert.equal(api.comboPoints(1), 0);
assert.equal(api.comboPoints(2), 5);
assert.equal(api.comboPoints(5), 20);
assert.equal(api.comboPoints(10), 45);
assert.equal(api.comboPoints(20), 95);

assert.equal(api.movePoints(4, 0, 5), 4, "no clear awards placement points only");
assert.equal(api.movePoints(4, 1, 5), 34, "4 cells, 1 line, combo 5");
assert.equal(api.movePoints(4, 2, 5), 49, "4 cells, 2 lines, combo 5");
assert.equal(api.movePoints(4, 3, 5), 69, "4 cells, 3 lines, combo 5");
assert.equal(api.movePoints(4, 4, 5), 94, "4 cells, 4+ lines, combo 5");

let combo = { streak: 5, miss: 0 };
combo = api.advanceCombo(combo.streak, combo.miss, 0);
assert.deepEqual({ ...combo }, { streak: 5, miss: 1 }, "first miss preserves streak");
combo = api.advanceCombo(combo.streak, combo.miss, 0);
assert.deepEqual({ ...combo }, { streak: 5, miss: 2 }, "second miss preserves streak");
combo = api.advanceCombo(combo.streak, combo.miss, 0);
assert.deepEqual({ ...combo }, { streak: 0, miss: 0 }, "third miss resets streak");
combo = api.advanceCombo(5, 2, 1);
assert.deepEqual({ ...combo }, { streak: 6, miss: 0 }, "a clear increments streak and resets misses");

console.log("Gameplay scoring regression tests passed.");
