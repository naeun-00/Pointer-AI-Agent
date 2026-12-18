/*
 * Pure behavior detector for Pointer AI: no DOM access, time is passed in,
 * so it can be unit tested. content.js feeds it events and gets back signals.
 *
 * Emitted signal shapes match server/src/schema.ts.
 */
(function (root) {
  const DEFAULTS = {
    dwellRadiusPx: 28,
    dwellMs: 1800, // recorded as context
    dwellTriggerMs: 6000,
    dwellMinChars: 30, // long enough to ask the model on its own
    settleMs: 600, // hover this long to count as "visiting" a block
    selectionWindowMs: 90_000,
    selectionRepeats: 2,
    compareWindowMs: 60_000,
    compareSwitches: 4,
    editPauseMs: 1500,
    editWindowMs: 180_000,
    editVersions: 3,
    bufferMs: 120_000,
    maxBuffer: 8,
  };

  function words(s) {
    return new Set(
      String(s)
        .toLowerCase()
        .split(/[\s.,!?;:()"'“”‘’\[\]]+/)
        .filter(Boolean),
    );
  }

  /** Same passage? containment or high word overlap. */
  function similar(a, b) {
    if (!a || !b) return false;
    if (a === b || a.includes(b) || b.includes(a)) return true;
    const wa = words(a);
    const wb = words(b);
    if (!wa.size || !wb.size) return false;
    let inter = 0;
    for (const w of wa) if (wb.has(w)) inter++;
    if (inter / Math.min(wa.size, wb.size) >= 0.6) return true;
    // Korean attaches particles to words ("데이터" vs "데이터가"), so also
    // compare character bigrams.
    const ba = bigrams(a);
    const bb = bigrams(b);
    if (ba.size < 2 || bb.size < 2) return false;
    inter = 0;
    for (const g of ba) if (bb.has(g)) inter++;
    return inter / Math.min(ba.size, bb.size) >= 0.7;
  }

  function bigrams(s) {
    const t = String(s).toLowerCase().replace(/[\s.,!?;:()"'“”‘’\[\]]+/g, "");
    const out = new Set();
    for (let i = 0; i < t.length - 1; i++) out.add(t.slice(i, i + 2));
    return out;
  }

  /** Count alternations in a visit sequence if it only involves two ids. */
  function alternation(visits) {
    const ids = [...new Set(visits.map((v) => v.id))];
    if (ids.length !== 2) return 0;
    let switches = 0;
    for (let i = 1; i < visits.length; i++) if (visits[i].id !== visits[i - 1].id) switches++;
    return switches;
  }

  class SignalDetector {
    constructor(options = {}) {
      this.o = Object.assign({}, DEFAULTS, options);
      this.buffer = []; // {at, signal}
      this.anchor = null; // dwell anchor {x, y, t, block, fired}
      this.visits = []; // {id, text, t}
      this.hover = null; // pending hover {id, text, t}
      this.selections = []; // {text, t}
      this.fields = new Map(); // id -> {versions: [{text,t}], last, lastT, label}
      this.firedKeys = new Map(); // key -> t, to avoid repeating the same trigger
    }

    _record(signal, t, trigger) {
      this.buffer.push({ at: t, signal });
      this._trim(t);
      return trigger ? { trigger: true, signal, context: this.context(t) } : null;
    }

    _trim(t) {
      this.buffer = this.buffer.filter((b) => t - b.at <= this.o.bufferMs).slice(-this.o.maxBuffer);
    }

    _once(key, t, coolMs) {
      const prev = this.firedKeys.get(key);
      if (prev !== undefined && t - prev < coolMs) return false;
      this.firedKeys.set(key, t);
      return true;
    }

    /** Recent signals, oldest first, to send along with a trigger. */
    context(t) {
      this._trim(t);
      return this.buffer.map((b) => b.signal);
    }

    /**
     * Cursor moved. `block` = {id, text} of the readable block under the cursor, or null.
     * Returns a trigger result or null.
     */
    move(x, y, t, block) {
      const o = this.o;
      let result = null;

      // Dwell: cursor stays inside a small radius.
      const a = this.anchor;
      if (!a || Math.hypot(x - a.x, y - a.y) > o.dwellRadiusPx || (block && a.block && block.id !== a.block.id)) {
        result = this._closeDwell(t);
        this.anchor = { x, y, t, block, fired: false };
      } else if (!a.block && block) {
        a.block = block; // the dwell started before the text could be read
      } else if (a.block && !a.fired && t - a.t >= o.dwellTriggerMs) {
        a.fired = true;
        if (a.block.text.length >= o.dwellMinChars && this._once("dwell:" + a.block.id, t, 180_000)) {
          result = this._record({ type: "dwell", text: a.block.text, durationMs: Math.round(t - a.t) }, t, true);
        }
      }

      // Hover visits for compare detection.
      if (block) {
        if (!this.hover || this.hover.id !== block.id) this.hover = { id: block.id, text: block.text, t };
        else if (t - this.hover.t >= o.settleMs) {
          const r = this.visit(block, t);
          this.hover.t = Infinity; // count each settle once
          result = result || r;
        }
      } else {
        this.hover = null;
      }
      return result;
    }

    /** Call on a timer so a motionless cursor still produces a dwell. */
    tick(t) {
      const a = this.anchor;
      if (a && a.block && !a.fired && t - a.t >= this.o.dwellTriggerMs) {
        a.fired = true;
        if (a.block.text.length >= this.o.dwellMinChars && this._once("dwell:" + a.block.id, t, 180_000)) {
          return this._record({ type: "dwell", text: a.block.text, durationMs: Math.round(t - a.t) }, t, true);
        }
      }
      return null;
    }

    _closeDwell(t) {
      const a = this.anchor;
      if (a && a.block && !a.fired && t - a.t >= this.o.dwellMs) {
        this._record({ type: "dwell", text: a.block.text, durationMs: Math.round(t - a.t) }, t, false);
      }
      return null;
    }

    /** A block was "visited" (hover settled or selection made inside it). */
    visit(block, t) {
      const o = this.o;
      const last = this.visits[this.visits.length - 1];
      if (last && last.id === block.id) {
        last.t = t;
        return null;
      }
      this.visits.push({ id: block.id, text: block.text, t });
      this.visits = this.visits.filter((v) => t - v.t <= o.compareWindowMs).slice(-8);
      // Look at the tail: the longest suffix that involves only two blocks.
      let start = this.visits.length - 1;
      const seen = new Set();
      for (let i = this.visits.length - 1; i >= 0; i--) {
        seen.add(this.visits[i].id);
        if (seen.size > 2) break;
        start = i;
      }
      const tail = this.visits.slice(start);
      const switches = alternation(tail);
      if (switches >= o.compareSwitches) {
        const ids = [...new Set(tail.map((v) => v.id))].sort().join("|");
        if (this._once("compare:" + ids, t, 120_000)) {
          const a = tail.find((v) => v.id === tail[0].id);
          const b = tail.find((v) => v.id !== tail[0].id);
          this.visits = [];
          return this._record({ type: "compare", a: a.text, b: b.text, switches }, t, true);
        }
      }
      return null;
    }

    /** Text selected (drag or double-click). `block` is where it happened, if known. */
    select(text, t, block) {
      const o = this.o;
      const s = String(text || "").trim();
      if (s.length < 2) return null;
      let result = block ? this.visit(block, t) : null;
      this.selections = this.selections.filter((x) => t - x.t <= o.selectionWindowMs);
      this.selections.push({ text: s, t });
      const same = this.selections.filter((x) => similar(x.text, s));
      if (same.length >= o.selectionRepeats) {
        const longest = same.reduce((m, x) => (x.text.length > m.length ? x.text : m), "");
        if (this._once("sel:" + longest.slice(0, 40), t, 120_000)) {
          this.selections = this.selections.filter((x) => !similar(x.text, s));
          result = this._record({ type: "repeated_selection", text: longest, count: same.length }, t, true);
        }
      }
      return result;
    }

    /**
     * Text field changed. Versions are snapshotted when typing pauses;
     * a rewrite = the new snapshot is not just the old one with text appended.
     */
    edit(fieldId, value, t, label) {
      let f = this.fields.get(fieldId);
      if (!f) {
        f = { versions: [], pending: null, label };
        this.fields.set(fieldId, f);
      }
      f.pending = { text: String(value), t };
      return null;
    }

    /** Commit paused edits; call on a timer and on blur. */
    flushEdits(t, force = false) {
      const o = this.o;
      for (const [id, f] of this.fields) {
        if (!f.pending || (!force && t - f.pending.t < o.editPauseMs)) continue;
        const text = f.pending.text.trim();
        f.pending = null;
        const prev = f.versions[f.versions.length - 1];
        if (!text || (prev && prev.text === text)) continue;
        if (prev && text.startsWith(prev.text)) {
          prev.text = text; // just kept typing: same version, longer
          prev.t = t;
          continue;
        }
        f.versions.push({ text, t });
        f.versions = f.versions.filter((v) => t - v.t <= o.editWindowMs).slice(-5);
        if (f.versions.length >= o.editVersions && this._once("edit:" + id, t, 90_000)) {
          const versions = f.versions.map((v) => v.text);
          f.versions = f.versions.slice(-1);
          const signal = { type: "repeated_edit", versions };
          if (f.label) signal.fieldLabel = f.label;
          return this._record(signal, t, true);
        }
      }
      return null;
    }

    /** Last text the user engaged with, used as a tab excerpt. */
    lastFocusText() {
      const last = this.visits[this.visits.length - 1];
      return last ? last.text : this.anchor && this.anchor.block ? this.anchor.block.text : "";
    }
  }

  /** Background-side: detect A↔B tab switching. visits = [{tabId, t}] oldest first. */
  function detectTabCompare(visits, t, { windowMs = 90_000, switches = 4 } = {}) {
    const recent = visits.filter((v) => t - v.t <= windowMs);
    let start = recent.length - 1;
    const seen = new Set();
    for (let i = recent.length - 1; i >= 0; i--) {
      seen.add(recent[i].tabId);
      if (seen.size > 2) break;
      start = i;
    }
    const tail = recent.slice(start).map((v) => ({ id: v.tabId }));
    const n = alternation(tail);
    if (n < switches) return null;
    const ids = [...new Set(tail.map((v) => v.id))];
    return { a: ids[0], b: ids[1], switches: n };
  }

  const api = { SignalDetector, detectTabCompare, similar, DEFAULTS };
  root.PointerSignals = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
