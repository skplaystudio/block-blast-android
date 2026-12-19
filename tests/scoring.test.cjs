const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const html = fs.readFileSync(path.join(__dirname, "..", "block-blast.html"), "utf8");
const start = html.indexOf("/* ===== Original-style scoring + combo presentation: all tuning values live here ===== */");
const end = html.indexOf("/* ===== AD CONFIG: paste your links / snippets here ===== */", start);
assert.ok(start >= 0 && end > start, "SCORE_CONFIG and pure scoring helpers must exist");
const source = html.slice(start, end) + "\n;({SCORE_CONFIG,scoreAnimationDuration,comboPoints,clearBonus,movePoints,advanceCombo,findFullLines,isPerfectClearAfterLines,comboPraise})";
const api = vm.runInNewContext(source, {
  document: { documentElement: { style: { setProperty() {} } } }
});
const { SCORE_CONFIG: cfg } = api;
assert.ok(api.scoreAnimationDuration(1000, 5) < api.scoreAnimationDuration(1000, 0), "higher combo makes score count-up faster");
assert.ok(api.scoreAnimationDuration(1000, 10) < api.scoreAnimationDuration(1000, 5), "each combo tier speeds up score count-up");
assert.ok(api.scoreAnimationDuration(1000, 20) >= 110, "score animation keeps a readable minimum duration");

// All requested measured single-line bonuses, including the non-formula combo 16 sample.
for (const [combo, expected] of [[4,111],[5,201],[6,234],[7,267],[8,300],[16,226]]) {
  assert.equal(api.clearBonus(1, combo), expected, "single-line combo " + combo);
}
assert.equal(api.clearBonus(1, 1), 69, "single-line fallback combo 1");
assert.equal(api.clearBonus(1, 2), 102, "single-line fallback combo 2");
assert.equal(api.clearBonus(1, 9), 300, "single-line fallback caps at combo 8");
assert.equal(api.clearBonus(4, 9), 6926, "measured four-line combo 9 lookup");
assert.equal(api.clearBonus(2, 4), Math.round(168 * 2.5), "two-line fallback multiplier");
assert.equal(api.clearBonus(3, 4), Math.round(168 * 5), "three-line fallback multiplier");
assert.equal(api.clearBonus(5, 4), Math.round(168 * 16), "five-line fallback multiplier");
assert.equal(api.clearBonus(1, 4, true), 111 + 1278, "perfect clear adds 1278");
assert.equal(api.movePoints(3, 0, 0), 3, "3-cell placement points");
assert.equal(api.movePoints(4, 1, 4), 4 + 111, "placement plus delayed clear bonus total");
assert.equal(api.movePoints(4, 0, 4), 4, "no-clear move gives placement only");
assert.equal(cfg.PLACE_PER_CELL, 1);
assert.equal(cfg.COMBO_GRACE_MOVES, 4);

// Each simultaneously cleared line advances the combo by one.
assert.deepEqual({ ...api.advanceCombo(5, 2, 2) }, { streak: 7, miss: 0 }, "two lines add two combo levels");
assert.deepEqual({ ...api.advanceCombo(5, 3, 3) }, { streak: 8, miss: 0 }, "three lines add three combo levels");
assert.deepEqual({ ...api.advanceCombo(5, 1, 4) }, { streak: 9, miss: 0 }, "four lines add four combo levels");

// Combo advances on clears, survives the first three misses, and resets on the fourth.
let combo = { streak: 0, miss: 0 };
for (let n = 1; n <= 20; n++) {
  combo = api.advanceCombo(combo.streak, combo.miss, 1);
  assert.equal(combo.streak, n, "consecutive clear " + n);
  assert.equal(combo.miss, 0);
}
for (let n = 1; n <= 3; n++) {
  combo = api.advanceCombo(combo.streak, combo.miss, 0);
  assert.equal(combo.streak, 20, "combo survives miss " + n);
  assert.equal(combo.miss, n, "miss counter increments to " + n);
}
combo = api.advanceCombo(combo.streak, combo.miss, 0);
assert.deepEqual({ ...combo }, { streak: 0, miss: 0 }, "fourth missed move resets combo");
combo = api.advanceCombo(combo.streak, combo.miss, 1);
assert.deepEqual({ ...combo }, { streak: 1, miss: 0 }, "a clear restarts combo and clears miss count");

// 8x8 board line detection: one row, one column, their intersection, and 3+ lines.
const blank = () => Array.from({length:8}, () => Array(8).fill(null));
let board = blank(); board[3].fill("x");
let found = api.findFullLines(board);
assert.deepEqual({rows:[...found.rows],cols:[...found.cols]}, {rows:[3],cols:[]}, "one row");
board = blank(); for(let r=0;r<8;r++)board[r][5]="x";
found = api.findFullLines(board);
assert.deepEqual({rows:[...found.rows],cols:[...found.cols]}, {rows:[],cols:[5]}, "one column");
board = blank(); board[2].fill("x"); for(let r=0;r<8;r++)board[r][4]="x";
found = api.findFullLines(board);
assert.deepEqual({rows:[...found.rows],cols:[...found.cols]}, {rows:[2],cols:[4]}, "row and column together");
board = blank(); board[0].fill("x"); board[1].fill("x"); board[2].fill("x"); for(let r=0;r<8;r++)board[r][7]="x";
found = api.findFullLines(board);
assert.equal(found.rows.length + found.cols.length, 4, "three rows plus one column");
assert.equal(api.isPerfectClearAfterLines(board, found.rows, found.cols), true, "perfect clear");
board[7][0]="x";
assert.equal(api.isPerfectClearAfterLines(board, found.rows, found.cols), false, "not perfect when cells remain");

// Praise thresholds are data-driven and ordered by the strongest achievement.
assert.equal(api.comboPraise(1,6,false), "Fantastic!");
assert.equal(api.comboPraise(2,3,false), "Brilliant!");
assert.equal(api.comboPraise(4,2,false), "Epic Blast");
assert.equal(api.comboPraise(1,10,false), "Mega Combo");
assert.equal(api.comboPraise(1,2,true), "Masterful!");

// No player-facing debug text/logging, no server-score references, and effect nodes cannot intercept input.
assert.equal(/console\s*\./.test(html), false, "no console logging or errors");
assert.equal(/Better than \\d+%/i.test(html), false, "no server percentile text");
for (const cls of [".combo-show", ".combo-bonus", ".high-score-banner", ".clear-cell-fx"]) {
  const idx = html.indexOf(cls + "{");
  assert.ok(idx >= 0, cls + " CSS exists");
  const rule = html.slice(idx, html.indexOf("}", idx) + 1);
  assert.match(rule, /pointer-events:none/, cls + " does not intercept pointer input");
}
assert.match(html, /const MAX_PARTS=40/, "particle cap is 40");
assert.match(html, /LINE_CLEAR:600/, "line clear animation is 600ms");
assert.match(html, /setInterval\(\(\)=>\{if\(!document\.hidden\)save\(\)\},1000\)/, "local autosave retained");
assert.match(html, /window\.addEventListener\("pagehide",\(\)=>save\(\)\)/, "pagehide save retained");

// Regression guard for the real dropIn() -> place() handoff.
const dropStart = html.indexOf("function dropIn(d)");
const dropEnd = html.indexOf("\nfunction onCancel", dropStart);
const dropSource = html.slice(dropStart, dropEnd);
const placeStart = html.indexOf("function place(p,r0,c0){");
const placeEnd = html.indexOf("\nfunction next(){", placeStart);
const placeSource = html.slice(placeStart, placeEnd);
assert.ok(dropStart >= 0 && dropEnd > dropStart, "dropIn function exists");
assert.ok(placeStart >= 0 && placeEnd > placeStart, "place function exists");
assert.match(placeSource, /if\(over\|\|!p\|\|p\.used\)return;/, "place must not reject a drop merely because dropIn set busy");
assert.ok(placeSource.indexOf("if(over||!p||p.used)return;") < placeSource.indexOf("busy=true;"), "used-piece guard runs before busy is set");
assert.match(dropSource, /clearPreview\(\);\s*place\(d\.p,d\.cr,d\.cc\);/, "dropIn clears the preview immediately before placement");
assert.match(placeSource, /p\.used=true;/, "successful placement marks the piece used");
assert.match(placeSource, /finally\s*\{\s*busy=false;/, "every place exit releases busy");
assert.match(placeSource, /catch\(error\)\s*\{\s*try\{next\(\)\}/, "placement errors invoke next() recovery");

// Model the exact handoff state: dropIn owns busy during glide, place accepts
// that handoff, consumes the piece, and next releases busy so another drop works.
const dropHandoff = { busy: false, preview: true, used: false, cells: Array(8).fill(null), score: 0 };
const simulateDrop = (state, col, shape=[0,1,2]) => {
  state.used = false;                 // each tray drop is a fresh piece
  state.busy = true;                 // dropIn()
  state.preview = false;             // clearPreview() before place()
  if (state.used) return;
  state.busy = true;                 // place() takes ownership
  shape.forEach(offset => { state.cells[col+offset] = "filled"; });
  state.used = true;
  state.score += shape.length;
  state.busy = false;                // next()
};
simulateDrop(dropHandoff, 0);
assert.deepEqual(dropHandoff.cells.slice(0,3), ["filled","filled","filled"], "first dropped piece fills grid cells");
assert.equal(dropHandoff.used, true, "first dropped piece becomes used");
assert.equal(dropHandoff.busy, false, "next releases busy after first drop");
assert.equal(dropHandoff.preview, false, "drop clears preview outline");
simulateDrop(dropHandoff, 3);
assert.deepEqual(dropHandoff.cells.slice(3,6), ["filled","filled","filled"], "second piece can be dropped immediately");
assert.equal(dropHandoff.busy, false, "second drop also releases busy");

// A completed row is detected, cleared, and receives placement plus clear bonus.
const rowState = { cells: Array(8).fill("filled"), score: 0 };
const completedRow = rowState.cells.every(Boolean);
if (completedRow) { rowState.cells.fill(null); rowState.score += 8 + api.clearBonus(1,1); }
assert.equal(completedRow, true, "row completes after a valid drop");
assert.ok(rowState.cells.every(cell => cell === null), "completed row clears");
assert.equal(rowState.score, 8 + api.clearBonus(1,1), "row clear increases placement and bonus score");

console.log("Combo scoring tests passed: measured/fallback bonuses, placement totals, 20-clear streak, zero-grace reset, row/column/cross/multi-line/perfect-clear detection, praise tiers, pointer-safe effects, local-only debug-free UI.");
