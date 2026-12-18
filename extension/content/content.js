/*
 * Pointer AI content script: watches cursor behavior while the toggle is on,
 * asks the background worker for an inference, and shows a small bubble next
 * to the cursor. No chat window, no input box.
 */
(() => {
  if (window.top !== window || window.__pointerAi) return;
  window.__pointerAi = true;

  const { SignalDetector } = globalThis.PointerSignals;
  const { isSensitiveElement, clean, safeUrl, isExcludedHost } = globalThis.PointerPrivacy;

  const BLOCK_SELECTOR =
    "p, li, td, th, h1, h2, h3, h4, h5, h6, blockquote, pre, dd, dt, figcaption, summary, label, [role=listitem], [role=article]";
  const MIN_BLOCK = 15;
  const MIN_GAP_MS = 8000; // between two bubbles

  const state = {
    enabled: false,
    excluded: false,
    showPill: true,
    inFlight: false,
    lastShownAt: 0,
    cursor: { x: innerWidth / 2, y: innerHeight / 2 },
    lastMoveAt: 0,
  };
  let detector = new SignalDetector();

  // ---------- element helpers ----------
  const ids = new WeakMap();
  let nextId = 1;
  const idOf = (el) => {
    if (!ids.has(el)) ids.set(el, "b" + nextId++);
    return ids.get(el);
  };

  function isOurs(el) {
    return el && host && (el === host || host.contains(el));
  }

  function blockAt(target) {
    if (!(target instanceof Element) || isOurs(target)) return null;
    if (target.closest("input, textarea, [contenteditable=''], [contenteditable=true]")) return null;
    if (isSensitiveElement(target)) return null;
    const el = target.closest(BLOCK_SELECTOR) || target;
    const text = clean(el.innerText || el.textContent || "");
    if (text.length < MIN_BLOCK) return null;
    return { id: idOf(el), text };
  }

  function editableOf(target) {
    if (!(target instanceof Element) || isOurs(target)) return null;
    const el = target.closest("textarea, input, [contenteditable]");
    if (!el) return null;
    if (el.isContentEditable === false && el.tagName !== "TEXTAREA" && el.tagName !== "INPUT") return null;
    if (el.tagName === "INPUT" && !["text", "search", "url", ""].includes((el.getAttribute("type") || "").toLowerCase()))
      return null;
    if (isSensitiveElement(el)) return null;
    return el;
  }

  function fieldLabel(el) {
    const raw =
      el.getAttribute("aria-label") ||
      el.getAttribute("placeholder") ||
      (el.id && document.querySelector(`label[for="${CSS.escape(el.id)}"]`)?.innerText) ||
      "";
    return clean(raw, 120) || undefined;
  }

  /** Keep only the part of each version that changed, plus a little context. */
  function focusVersions(versions) {
    let pre = 0;
    const min = Math.min(...versions.map((v) => v.length));
    while (pre < min && versions.every((v) => v[pre] === versions[0][pre])) pre++;
    let suf = 0;
    while (
      suf < min - pre &&
      versions.every((v) => v[v.length - 1 - suf] === versions[0][versions[0].length - 1 - suf])
    )
      suf++;
    const from = Math.max(0, pre - 150);
    return versions.map((v) => clean(v.slice(from, Math.min(v.length, v.length - suf + 150)), 800));
  }

  // ---------- inference ----------
  async function infer(trigger) {
    if (!state.enabled || state.excluded || state.inFlight) return;
    if (Date.now() - state.lastShownAt < MIN_GAP_MS) return;
    const signals = trigger.context
      .map((s) => (s.type === "repeated_edit" ? { ...s, versions: focusVersions(s.versions) } : s))
      .slice(-6);
    state.inFlight = true;
    ui.thinking(true);
    try {
      const res = await chrome.runtime.sendMessage({
        type: "pointer:infer",
        payload: {
          page: {
            url: safeUrl(location.href),
            title: clean(document.title, 280),
            lang: document.documentElement.lang || undefined,
          },
          locale: (navigator.language || "ko").slice(0, 10),
          signals,
        },
      });
      if (res && res.ok && res.result && res.result.show && state.enabled) {
        state.lastShownAt = Date.now();
        ui.show(res.result);
      }
    } catch (e) {
      // Extension reloaded or worker unavailable: stay quiet.
    } finally {
      state.inFlight = false;
      ui.thinking(false);
    }
  }

  function handle(result) {
    if (result && result.trigger) infer(result);
  }

  // ---------- event wiring ----------
  let lastMoveProcessed = 0;
  addEventListener(
    "mousemove",
    (e) => {
      state.cursor = { x: e.clientX, y: e.clientY };
      if (!state.enabled || state.excluded) return;
      const now = performance.now();
      if (now - lastMoveProcessed < 60) return;
      lastMoveProcessed = now;
      handle(detector.move(e.clientX, e.clientY, Date.now(), blockAt(e.target)));
    },
    { passive: true, capture: true },
  );

  function onSelectionDone(e) {
    if (!state.enabled || state.excluded || isOurs(e.target)) return;
    setTimeout(() => {
      const sel = getSelection();
      if (!sel || sel.isCollapsed) return;
      const node = sel.anchorNode && (sel.anchorNode.nodeType === 1 ? sel.anchorNode : sel.anchorNode.parentElement);
      if (!node || isSensitiveElement(node) || editableOf(node)) return;
      handle(detector.select(clean(sel.toString()), Date.now(), blockAt(node)));
    }, 0);
  }
  addEventListener("mouseup", onSelectionDone, true);
  addEventListener("dblclick", onSelectionDone, true);

  const fieldIds = new WeakMap();
  let nextField = 1;
  addEventListener(
    "input",
    (e) => {
      if (!state.enabled || state.excluded) return;
      const el = editableOf(e.target);
      if (!el) return;
      if (!fieldIds.has(el)) fieldIds.set(el, "f" + nextField++);
      const value = el.tagName === "TEXTAREA" || el.tagName === "INPUT" ? el.value : el.innerText;
      detector.edit(fieldIds.get(el), value, Date.now(), fieldLabel(el));
    },
    true,
  );
  addEventListener("focusout", () => state.enabled && handle(detector.flushEdits(Date.now(), true)), true);

  setInterval(() => {
    if (!state.enabled || state.excluded || document.hidden) return;
    const t = Date.now();
    handle(detector.tick(t) || detector.flushEdits(t));
  }, 500);

  addEventListener("keydown", (e) => e.key === "Escape" && ui.hide(), true);

  // ---------- messages from the background worker ----------
  chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
    if (msg?.type === "pointer:excerpt") {
      reply({ excerpt: state.enabled && !state.excluded ? detector.lastFocusText() : "" });
    } else if (msg?.type === "pointer:show" && state.enabled && !state.excluded) {
      state.lastShownAt = Date.now();
      ui.show(msg.result);
    } else if (msg?.type === "pointer:thinking") {
      ui.thinking(!!msg.on && state.enabled);
    }
  });

  // ---------- UI (shadow DOM so pages can't restyle or read it easily) ----------
  const host = document.createElement("pointer-ai-root");
  host.setAttribute("data-pointer-ignore", "");
  const shadow = host.attachShadow({ mode: "closed" });
  shadow.innerHTML = `
    <style>
      :host { all: initial; }
      .layer { position: fixed; inset: 0; pointer-events: none; z-index: 2147483647;
        font: 13px/1.5 -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", "Pretendard", "Segoe UI", sans-serif; }
      .dot { position: fixed; width: 10px; height: 10px; border-radius: 50%; background: #6d5efc;
        box-shadow: 0 0 0 0 rgba(109,94,252,.5); opacity: 0; transition: opacity .2s; animation: pulse 1.2s infinite; }
      .dot.on { opacity: 1; }
      @keyframes pulse { 0% { box-shadow: 0 0 0 0 rgba(109,94,252,.45);} 100% { box-shadow: 0 0 0 10px rgba(109,94,252,0);} }
      .bubble { position: fixed; max-width: 300px; min-width: 180px; padding: 10px 12px 10px; border-radius: 12px;
        background: #1c1c24; color: #f4f4f8; box-shadow: 0 8px 28px rgba(0,0,0,.28);
        pointer-events: auto; opacity: 0; transform: translateY(4px); transition: opacity .18s, transform .18s; }
      .bubble.on { opacity: 1; transform: none; }
      .head { display: flex; align-items: center; gap: 6px; margin-bottom: 4px; }
      .badge { font-size: 10px; letter-spacing: .02em; padding: 1px 6px; border-radius: 99px; background: #6d5efc; color: #fff; }
      .title { font-weight: 600; flex: 1; }
      .x { all: unset; cursor: pointer; opacity: .6; padding: 0 2px; font-size: 14px; }
      .x:hover { opacity: 1; }
      .body { color: #dcdce6; white-space: pre-wrap; }
      .sugs { display: flex; flex-direction: column; gap: 4px; margin-top: 8px; }
      .sug { all: unset; cursor: pointer; padding: 5px 8px; border-radius: 8px; background: rgba(255,255,255,.08); color: #fff; }
      .sug:hover { background: rgba(255,255,255,.16); }
      .hint { font-size: 11px; opacity: .55; margin-top: 6px; }
      .pill { all: unset; cursor: pointer; position: fixed; right: 16px; bottom: 16px; display: flex; align-items: center;
        gap: 6px; padding: 6px 10px; border-radius: 99px; background: rgba(24,24,32,.85); color: #fff; font-size: 12px;
        box-shadow: 0 4px 14px rgba(0,0,0,.2); opacity: .55; transition: opacity .2s; pointer-events: auto; }
      .pill:hover { opacity: 1; }
      .pill .led { width: 8px; height: 8px; border-radius: 50%; background: #777; }
      .pill.on .led { background: #4ade80; }
      .sugs:empty, .hint:empty { display: none; }
      .hidden { display: none !important; }
    </style>
    <div class="layer">
      <div class="dot"></div>
      <div class="bubble" role="status" aria-live="polite">
        <div class="head"><span class="badge"></span><span class="title"></span><button class="x" aria-label="닫기">×</button></div>
        <div class="body"></div>
        <div class="sugs"></div>
        <div class="hint"></div>
      </div>
      <button class="pill" title="Pointer AI 켜기/끄기 (Alt+Shift+P)"><span class="led"></span><span class="label">Pointer AI</span></button>
    </div>`;
  const $ = (s) => shadow.querySelector(s);
  const dot = $(".dot");
  const bubble = $(".bubble");
  const pill = $(".pill");
  const KIND_LABEL = { compare: "비교", rephrase: "표현", explain: "설명", related: "관련 정보" };
  let hideTimer = null;

  const ui = {
    thinking(on) {
      dot.style.left = state.cursor.x + 14 + "px";
      dot.style.top = state.cursor.y + 14 + "px";
      dot.classList.toggle("on", on);
    },
    show(r) {
      $(".badge").textContent = KIND_LABEL[r.kind] || "Pointer";
      $(".title").textContent = r.title || "";
      $(".body").textContent = r.body || "";
      const sugs = $(".sugs");
      sugs.textContent = "";
      (r.suggestions || []).forEach((s) => {
        const b = document.createElement("button");
        b.className = "sug";
        b.textContent = s;
        b.addEventListener("click", async () => {
          try {
            await navigator.clipboard.writeText(s);
            $(".hint").textContent = "복사했어요";
          } catch {
            $(".hint").textContent = "복사하지 못했어요";
          }
        });
        sugs.appendChild(b);
      });
      $(".hint").textContent = r.suggestions?.length ? "누르면 복사돼요" : "";
      bubble.style.visibility = "hidden";
      bubble.classList.add("on");
      const { width, height } = bubble.getBoundingClientRect();
      let x = state.cursor.x + 18;
      let y = state.cursor.y + 18;
      if (x + width > innerWidth - 8) x = Math.max(8, state.cursor.x - width - 18);
      if (y + height > innerHeight - 8) y = Math.max(8, state.cursor.y - height - 18);
      bubble.style.left = x + "px";
      bubble.style.top = y + "px";
      bubble.style.visibility = "";
      ui.armHide();
    },
    armHide() {
      clearTimeout(hideTimer);
      hideTimer = setTimeout(ui.hide, 14000);
    },
    hide() {
      clearTimeout(hideTimer);
      bubble.classList.remove("on");
    },
  };
  bubble.addEventListener("mouseenter", () => clearTimeout(hideTimer));
  bubble.addEventListener("mouseleave", ui.armHide);
  $(".x").addEventListener("click", ui.hide);
  pill.addEventListener("click", () => chrome.storage.local.set({ enabled: !state.enabled }));

  function render() {
    pill.classList.toggle("on", state.enabled);
    pill.classList.toggle("hidden", !state.showPill || state.excluded);
    $(".label").textContent = state.enabled ? "Pointer AI 켜짐" : "Pointer AI";
    if (!state.enabled) {
      ui.hide();
      ui.thinking(false);
    }
  }

  function apply(cfg) {
    const wasEnabled = state.enabled;
    state.enabled = !!cfg.enabled;
    state.showPill = cfg.showPill !== false;
    state.excluded = isExcludedHost(location.hostname, cfg.excludedHosts);
    if (wasEnabled && !state.enabled) detector = new SignalDetector(); // forget everything when turned off
    render();
  }

  chrome.storage.local.get(["enabled", "showPill", "excludedHosts"]).then((cfg) => {
    document.documentElement.appendChild(host);
    apply(cfg);
  });
  chrome.storage.onChanged.addListener((_changes, area) => {
    if (area !== "local") return;
    chrome.storage.local.get(["enabled", "showPill", "excludedHosts"]).then(apply);
  });
})();
