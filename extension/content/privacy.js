/*
 * Privacy guards for Pointer AI.
 * Loaded as a classic content script (exposes globalThis.PointerPrivacy)
 * and as a CommonJS module in tests.
 */
(function (root) {
  const SENSITIVE_INPUT_TYPES = new Set(["password", "hidden", "email", "tel", "number", "file"]);
  const SENSITIVE_AUTOCOMPLETE = /(cc-|password|one-time-code|bday|tel|email|street|postal|address)/i;
  const SENSITIVE_NAME = /(pass|pwd|card|cvv|cvc|ssn|secret|otp|pin\b|token|account|iban|주민|비밀번호|카드|계좌)/i;

  /** True when an element (or any ancestor) must never be read. */
  function isSensitiveElement(el) {
    for (let node = el; node && node.nodeType === 1; node = node.parentElement) {
      if (node.hasAttribute("data-pointer-ignore")) return true;
      if (node.tagName === "INPUT") {
        const type = (node.getAttribute("type") || "text").toLowerCase();
        if (SENSITIVE_INPUT_TYPES.has(type)) return true;
      }
      if (node.tagName === "INPUT" || node.tagName === "TEXTAREA") {
        const ac = node.getAttribute("autocomplete") || "";
        if (SENSITIVE_AUTOCOMPLETE.test(ac)) return true;
        const id = `${node.getAttribute("name") || ""} ${node.id || ""}`;
        if (SENSITIVE_NAME.test(id)) return true;
      }
    }
    return false;
  }

  /** Masks obvious personal data before any text leaves the browser. */
  function redact(text) {
    return String(text)
      .replace(/[\w.+-]+@[\w-]+\.[\w.-]+/g, "[이메일]")
      .replace(/(?:\+?\d[\d\s-]{7,}\d)/g, "[번호]")
      .replace(/\b(?:sk|pk|ghp|xox[abp])[-_][A-Za-z0-9_-]{10,}\b/g, "[키]");
  }

  /** Trims, collapses whitespace, redacts and caps length. */
  function clean(text, max = 1200) {
    const t = redact(String(text || "").replace(/\s+/g, " ").trim());
    return t.length > max ? t.slice(0, max) + "…" : t;
  }

  /** origin + path only: query strings and fragments often carry personal data. */
  function safeUrl(href) {
    try {
      const u = new URL(href);
      return u.origin + u.pathname;
    } catch {
      return "";
    }
  }

  /** Hostname is on the user's exclusion list (exact or subdomain). */
  function isExcludedHost(hostname, excluded) {
    return (excluded || []).some((h) => {
      const d = String(h).trim().toLowerCase();
      return d && (hostname === d || hostname.endsWith("." + d));
    });
  }

  const api = { isSensitiveElement, redact, clean, safeUrl, isExcludedHost };
  root.PointerPrivacy = api;
  if (typeof module !== "undefined" && module.exports) module.exports = api;
})(typeof globalThis !== "undefined" ? globalThis : this);
