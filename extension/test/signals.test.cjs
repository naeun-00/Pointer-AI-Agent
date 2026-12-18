const test = require("node:test");
const assert = require("node:assert/strict");
const { SignalDetector, detectTabCompare, similar } = require("../content/signals.js");
const { redact, clean, safeUrl, isExcludedHost } = require("../content/privacy.js");

const A = { id: "a", text: "요금제 A는 월 9,900원이고 데이터 10GB를 제공합니다." };
const B = { id: "b", text: "요금제 B는 월 14,900원이고 데이터가 무제한입니다." };

test("dwell triggers after the cursor rests on a block", () => {
  const d = new SignalDetector();
  assert.equal(d.move(100, 100, 0, A), null);
  assert.equal(d.tick(2000), null);
  const r = d.tick(5000);
  assert.ok(r && r.trigger);
  assert.equal(r.signal.type, "dwell");
  assert.equal(d.tick(9000), null, "fires once per rest");
});

test("small jitter keeps the dwell anchor", () => {
  const d = new SignalDetector();
  d.move(100, 100, 0, A);
  d.move(110, 108, 1000, A);
  assert.ok(d.tick(4600)?.trigger);
});

test("going back and forth between two blocks triggers compare", () => {
  const d = new SignalDetector();
  let t = 0;
  let result = null;
  const pos = { a: [100, 100], b: [100, 400] };
  for (const blk of [A, B, A, B, A]) {
    const [x, y] = pos[blk.id];
    d.move(x, y, (t += 10), blk);
    result = d.move(x + 1, y, (t += 700), blk) || result;
  }
  assert.ok(result && result.trigger, "compare should trigger");
  assert.equal(result.signal.type, "compare");
  assert.deepEqual([result.signal.a, result.signal.b].sort(), [A.text, B.text].sort());
  assert.ok(result.signal.switches >= 4);
});

test("visiting three different blocks is not a comparison", () => {
  const d = new SignalDetector();
  const C = { id: "c", text: "다른 문단의 내용이 여기에 있습니다." };
  let t = 0;
  let result = null;
  for (const blk of [A, B, C, A, B, C]) {
    d.move(0, 0, (t += 10), blk);
    const r = d.move(1, 0, (t += 700), blk);
    if (r && r.signal.type === "compare") result = r;
  }
  assert.equal(result, null);
});

test("selecting the same passage three times triggers repeated_selection", () => {
  const d = new SignalDetector();
  assert.equal(d.select("데이터 무제한", 0), null);
  assert.equal(d.select("데이터가 무제한입니다", 5000), null);
  const r = d.select("데이터 무제한", 9000);
  assert.ok(r && r.trigger);
  assert.equal(r.signal.type, "repeated_selection");
  assert.equal(r.signal.count, 3);
});

test("selections outside the window don't count", () => {
  const d = new SignalDetector();
  d.select("같은 문장", 0);
  d.select("같은 문장", 100_000);
  assert.equal(d.select("같은 문장", 200_000), null);
});

test("rewriting the same sentence triggers repeated_edit; plain typing does not", () => {
  const d = new SignalDetector();
  d.edit("f1", "안녕하세요, 회의", 0);
  assert.equal(d.flushEdits(2000), null);
  d.edit("f1", "안녕하세요, 회의 일정을 잡고 싶어요", 3000);
  assert.equal(d.flushEdits(5000), null, "appending is not a rewrite");
  d.edit("f1", "안녕하세요, 미팅 일정을 잡고 싶어요", 6000);
  assert.equal(d.flushEdits(8000), null);
  d.edit("f1", "안녕하세요, 다음 주에 미팅 가능하실까요", 9000);
  const r = d.flushEdits(11000);
  assert.ok(r && r.trigger);
  assert.equal(r.signal.type, "repeated_edit");
  assert.equal(r.signal.versions.length, 3);
  assert.equal(r.signal.versions[2], "안녕하세요, 다음 주에 미팅 가능하실까요");
});

test("context carries recent signals", () => {
  const d = new SignalDetector();
  d.move(0, 0, 0, A);
  d.move(300, 300, 2500, null); // closes a 2.5s dwell as context
  d.select("x y z", 3000);
  d.select("x y z", 4000);
  const r = d.select("x y z", 5000);
  assert.deepEqual(r.context.map((s) => s.type), ["dwell", "repeated_selection"]);
});

test("tab compare needs alternation between exactly two tabs", () => {
  const v = (ids) => ids.map((tabId, i) => ({ tabId, t: i * 1000 }));
  assert.deepEqual(detectTabCompare(v([1, 2, 1, 2, 1]), 5000), { a: 1, b: 2, switches: 4 });
  assert.equal(detectTabCompare(v([1, 2, 3, 1, 2]), 5000), null);
  assert.equal(detectTabCompare(v([1, 2, 1]), 3000), null);
});

test("similar()", () => {
  assert.ok(similar("데이터 무제한", "요금제 B는 데이터 무제한"));
  assert.ok(!similar("사과", "바나나"));
});

test("privacy helpers", () => {
  assert.equal(redact("메일 kim@example.com 전화 010-1234-5678"), "메일 [이메일] 전화 [번호]");
  assert.equal(clean("  a \n  b  "), "a b");
  assert.equal(clean("x".repeat(2000)).length, 1201);
  assert.equal(safeUrl("https://ex.com/p/q?token=abc#frag"), "https://ex.com/p/q");
  assert.ok(isExcludedHost("mail.google.com", ["google.com"]));
  assert.ok(!isExcludedHost("notgoogle.com", ["google.com"]));
});
