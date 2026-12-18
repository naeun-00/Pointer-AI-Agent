const $ = (id) => document.getElementById(id);
const KEYS = ["enabled", "serverUrl", "clientToken", "showPill", "excludedHosts"];
const ERRORS = {
  not_configured: "설정에서 서버 주소와 접속 토큰을 입력해 주세요.",
  network: "서버에 연결하지 못했어요.",
  http_401: "접속 토큰이 맞지 않아요.",
  http_429: "요청이 많아 잠시 쉬고 있어요.",
};

async function load() {
  const cfg = await chrome.storage.local.get(KEYS);
  $("enabled").checked = !!cfg.enabled;
  $("serverUrl").value = cfg.serverUrl || "";
  $("clientToken").value = cfg.clientToken || "";
  $("showPill").checked = cfg.showPill !== false;
  $("excludedHosts").value = (cfg.excludedHosts || []).join("\n");
  if (!cfg.serverUrl || !cfg.clientToken) $("settings").open = true;
  const { lastStatus } = await chrome.storage.session.get("lastStatus");
  renderState(cfg.enabled, lastStatus);
}

function renderState(enabled, status) {
  let text = enabled ? "켜짐: 커서 옆에서 필요할 때만 말을 걸어요." : "꺼짐: 아무것도 수집하지 않아요.";
  if (enabled && status && !status.ok && ERRORS[status.error]) text = ERRORS[status.error] || text;
  $("state").textContent = text;
}

$("enabled").addEventListener("change", async (e) => {
  await chrome.storage.local.set({ enabled: e.target.checked });
  renderState(e.target.checked);
});

$("save").addEventListener("click", async () => {
  const serverUrl = $("serverUrl").value.trim().replace(/\/+$/, "");
  let origin;
  try {
    origin = new URL(serverUrl).origin;
  } catch {
    $("saved").textContent = "서버 주소가 올바르지 않아요.";
    return;
  }
  // Ask for access to the backend origin only (not every site).
  if (origin.startsWith("https://")) {
    const granted = await chrome.permissions.request({ origins: [origin + "/*"] });
    if (!granted) {
      $("saved").textContent = "서버 접근 권한이 필요해요.";
      return;
    }
  }
  await chrome.storage.local.set({
    serverUrl,
    clientToken: $("clientToken").value.trim(),
    showPill: $("showPill").checked,
    excludedHosts: $("excludedHosts")
      .value.split("\n")
      .map((s) => s.trim().toLowerCase())
      .filter(Boolean),
  });
  $("saved").textContent = "저장했어요.";
});

load();
