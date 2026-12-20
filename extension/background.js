/*
 * Pointer AI service worker.
 * - Holds the server URL and client token (never the Claude API key).
 * - Relays inference requests from content scripts to the backend.
 * - Detects switching back and forth between two tabs.
 */
importScripts("content/signals.js", "content/privacy.js");
const { detectTabCompare } = self.PointerSignals;
const { clean } = self.PointerPrivacy;

const DEFAULTS = {
  enabled: false,
  serverUrl: "http://localhost:8787",
  clientToken: "",
  showPill: true,
  excludedHosts: [],
};
const MIN_INTERVAL_MS = 4000; // per tab, across all triggers
const lastCall = new Map(); // tabId -> time
let tabVisits = []; // [{tabId, t}]
let lastTabCompareAt = 0;

chrome.runtime.onInstalled.addListener(async () => {
  const cur = await chrome.storage.local.get(Object.keys(DEFAULTS));
  const missing = Object.fromEntries(Object.entries(DEFAULTS).filter(([k]) => cur[k] === undefined));
  if (Object.keys(missing).length) await chrome.storage.local.set(missing);
  updateBadge((await chrome.storage.local.get("enabled")).enabled);
});

function updateBadge(enabled) {
  chrome.action.setBadgeText({ text: enabled ? "ON" : "" });
  chrome.action.setBadgeBackgroundColor({ color: "#6d5efc" });
}

chrome.storage.onChanged.addListener((changes, area) => {
  if (area === "local" && changes.enabled) {
    updateBadge(changes.enabled.newValue);
    if (!changes.enabled.newValue) tabVisits = [];
  }
});

chrome.commands.onCommand.addListener(async (cmd) => {
  if (cmd === "toggle-pointer") {
    const { enabled } = await chrome.storage.local.get("enabled");
    await chrome.storage.local.set({ enabled: !enabled });
  }
});

async function callServer(payload) {
  const { serverUrl, clientToken } = await chrome.storage.local.get(["serverUrl", "clientToken"]);
  if (!serverUrl || !clientToken) return { ok: false, error: "not_configured" };
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 35_000);
  try {
    const res = await fetch(new URL("/v1/infer", serverUrl), {
      method: "POST",
      headers: { "content-type": "application/json", authorization: `Bearer ${clientToken}` },
      body: JSON.stringify(payload),
      signal: ctrl.signal,
    });
    if (!res.ok) return { ok: false, error: `http_${res.status}` };
    return { ok: true, result: await res.json() };
  } catch (e) {
    return { ok: false, error: "network" };
  } finally {
    clearTimeout(timer);
  }
}

async function setStatus(status) {
  await chrome.storage.session.set({ lastStatus: { ...status, at: Date.now() } });
}

chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  if (msg?.type !== "pointer:infer") return false;
  (async () => {
    const { enabled } = await chrome.storage.local.get("enabled");
    const tabId = sender.tab?.id ?? -1;
    if (!enabled) return reply({ ok: false, error: "disabled" });
    if (Date.now() - (lastCall.get(tabId) || 0) < MIN_INTERVAL_MS) return reply({ ok: false, error: "throttled" });
    lastCall.set(tabId, Date.now());
    const res = await callServer(msg.payload);
    await setStatus({ ok: res.ok, error: res.error, show: res.result?.show });
    reply(res);
  })();
  return true; // async reply
});

// ---------- tab back-and-forth ----------
async function excerptOf(tabId) {
  try {
    const r = await chrome.tabs.sendMessage(tabId, { type: "pointer:excerpt" });
    return r?.excerpt ? clean(r.excerpt) : undefined;
  } catch {
    return undefined; // no content script (e.g. chrome:// page)
  }
}

chrome.tabs.onActivated.addListener(async ({ tabId }) => {
  const { enabled } = await chrome.storage.local.get("enabled");
  if (!enabled) return;
  const t = Date.now();
  tabVisits.push({ tabId, t });
  tabVisits = tabVisits.slice(-10);
  const hit = detectTabCompare(tabVisits, t);
  if (!hit || t - lastTabCompareAt < 120_000) return;
  lastTabCompareAt = t;
  tabVisits = [];

  const [ta, tb] = await Promise.all([chrome.tabs.get(hit.a), chrome.tabs.get(hit.b)].map((p) => p.catch(() => null)));
  if (!ta || !tb) return;
  const [ea, eb] = await Promise.all([excerptOf(ta.id), excerptOf(tb.id)]);
  const tab = (t, excerpt) => ({ title: clean(t.title || "", 280), ...(excerpt ? { excerpt } : {}) });
  chrome.tabs.sendMessage(tabId, { type: "pointer:thinking", on: true }).catch(() => {});
  const res = await callServer({
    page: { url: "", title: "두 탭 비교" },
    locale: (navigator.language || "ko").slice(0, 10),
    signals: [{ type: "tab_compare", a: tab(ta, ea), b: tab(tb, eb), switches: hit.switches }],
  });
  chrome.tabs.sendMessage(tabId, { type: "pointer:thinking", on: false }).catch(() => {});
  await setStatus({ ok: res.ok, error: res.error, show: res.result?.show });
  if (res.ok && res.result?.show) {
    chrome.tabs.sendMessage(tabId, { type: "pointer:show", result: res.result }).catch(() => {});
  }
});
