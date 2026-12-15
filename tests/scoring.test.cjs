const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const html = fs.readFileSync(require("node:path").join(__dirname, "..", "block-blast.html"), "utf8");
const start = html.indexOf("/* ===== Tunable scoring and animation timings ===== */");
const end = html.indexOf("/* ===== AD CONFIG: paste your links / snippets here ===== */", start);
assert.ok(start >= 0 && end > start, "Scoring config/functions must exist in block-blast.html");
const source = html.slice(start, end) + "\n;({SCORE, comboPoints, movePoints, advanceCombo})";
const api = vm.runInNewContext(source, { document: { documentElement: { style: { setProperty() {} } } } });

const expected = [250,700,1400,2400,4000,6000,8000,10000,12000,14000,15100,16200,17300,18400,19500];
expected.forEach((value, index) => assert.equal(api.comboPoints(index + 1), value, "combo level " + (index + 1)));
assert.equal(api.comboPoints(20), 25000, "combo level 20");
assert.equal(api.comboPoints(21), 26100, "combo level 21");

assert.equal(api.movePoints(4, 1, 5), 4008, "4 cells, 1 line, combo 5");
assert.equal(api.movePoints(4, 1, 6), 6008, "4 cells, 1 line, combo 6");
assert.equal(api.movePoints(4, 1, 10), 14008, "4 cells, 1 line, combo 10");
assert.equal(api.movePoints(4, 1, 11), 15108, "4 cells, 1 line, combo 11");
assert.equal(api.movePoints(4, 2, 5), 8008, "4 cells, 2 lines, combo 5");
assert.equal(api.movePoints(4, 0, 5), 8, "no clear gives placement points only");

let combo = { streak: 5, miss: 0 };
combo = api.advanceCombo(combo.streak, combo.miss, 0);
assert.deepEqual({ ...combo }, { streak: 5, miss: 1 }, "first miss preserves streak");
combo = api.advanceCombo(combo.streak, combo.miss, 0);
assert.deepEqual({ ...combo }, { streak: 5, miss: 2 }, "second miss preserves streak");
combo = api.advanceCombo(combo.streak, combo.miss, 0);
assert.deepEqual({ ...combo }, { streak: 0, miss: 0 }, "third miss resets streak");
combo = api.advanceCombo(5, 2, 1);
assert.deepEqual({ ...combo }, { streak: 6, miss: 0 }, "a clear increments streak and resets misses");

console.log("Scoring tests passed: combo levels 1-15 and 20; move totals; no-clear; 3-miss reset; clear streak increment.");
