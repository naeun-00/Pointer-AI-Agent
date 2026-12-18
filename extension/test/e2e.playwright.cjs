// Manual end-to-end check: loads the unpacked extension in Chromium against a
// mock backend on :8787 and a test page on :8788, hovers back and forth between
// two passages and saves a screenshot of the bubble. Run: node test/e2e.playwright.cjs
const http = require("http");
const path = require("path");
const { chromium } = require("playwright");
const EXT = path.resolve(__dirname, "..");
const requests = [];
const api = http.createServer((req, res) => {
  let body = "";
  req.on("data", (c) => (body += c));
  req.on("end", () => {
    if (req.url === "/v1/infer") {
      requests.push({ auth: req.headers.authorization, body: JSON.parse(body) });
      res.setHeader("content-type", "application/json");
      res.end(JSON.stringify({ show: true, intent: "요금제 비교", kind: "compare", title: "핵심 차이",
        body: "B는 월 5,000원 더 비싸지만 데이터가 무제한이에요. 한 달 10GB 넘게 쓰면 B가 유리해요.", suggestions: [] }));
    } else res.end("ok");
  });
}).listen(8787);
const page = http.createServer((req, res) => {
  res.setHeader("content-type", "text/html; charset=utf-8");
  res.end(`<!doctype html><html lang="ko"><head><title>요금제 비교</title></head><body style="font:16px sans-serif;padding:40px;max-width:700px">
  <h1>요금제 선택</h1>
  <p id="a" style="margin:40px 0;padding:20px;background:#f3f3f8">요금제 A는 월 9,900원이고 데이터 10GB를 제공합니다. 통화는 무제한입니다.</p>
  <p id="b" style="margin:40px 0;padding:20px;background:#f3f3f8">요금제 B는 월 14,900원이고 데이터가 무제한입니다. 문의 help@example.com</p>
  <input type="password" id="pw" value="secret123"></body></html>`);
}).listen(8788);

(async () => {
  const ctx = await chromium.launchPersistentContext(path.join(require("os").tmpdir(), "pointer-e2e-profile"), {
    headless: true, channel: "chromium",
    args: [`--disable-extensions-except=${EXT}`, `--load-extension=${EXT}`],
    viewport: { width: 1000, height: 700 }, deviceScaleFactor: 2,
  });
  let [sw] = ctx.serviceWorkers();
  if (!sw) sw = await ctx.waitForEvent("serviceworker");
  await new Promise((r) => setTimeout(r, 1500));
  await sw.evaluate(() => chrome.storage.local.set({ enabled: true, serverUrl: "http://localhost:8787", clientToken: "tok", showPill: true, excludedHosts: [] }));
  const p = await ctx.newPage();
  await p.goto("http://localhost:8788/");
  await p.waitForTimeout(800);
  const boxA = await p.locator("#a").boundingBox();
  const boxB = await p.locator("#b").boundingBox();
  for (let i = 0; i < 6; i++) {
    const b = i % 2 ? boxB : boxA;
    await p.mouse.move(b.x + 120, b.y + 25, { steps: 4 });
    await p.waitForTimeout(250);
    await p.mouse.move(b.x + 124, b.y + 27);
    await p.waitForTimeout(500);
    await p.mouse.move(b.x + 126, b.y + 28);
    await p.waitForTimeout(100);
  }
  await p.waitForTimeout(1500);
  await p.screenshot({ path: path.join(require("os").tmpdir(), "pointer-bubble.png") });
  console.log("requests:", JSON.stringify(requests, null, 1).slice(0, 1500));
  // toggle off via storage, confirm pill state
  await sw.evaluate(() => chrome.storage.local.set({ enabled: false }));
  await p.waitForTimeout(400);
  await p.screenshot({ path: path.join(require("os").tmpdir(), "pointer-off.png") });
  await ctx.close(); api.close(); page.close();
})().catch((e) => { console.error(e); process.exit(1); });
