// Background script (Chrome MV3 service worker / Safari background page).
// Owns the native connection; never sees API keys and never calls a translation API itself.
const api = globalThis.browser ?? globalThis.chrome;
const HOST = "com.yanyu.banana_intelligence";
const IS_SAFARI = api.runtime.getURL("").startsWith("safari-web-extension:");
const REQUEST_TIMEOUT_MS = 200000;
const CONFIG_TTL_MS = 60000;

let port = null;
let nextId = 1;
const pending = new Map();
let cachedConfig = null;

const failure = (code, message) => ({ ok: false, error: { code, message } });

function settle(id, response) {
  const entry = pending.get(id);
  if (!entry) return;
  pending.delete(id);
  clearTimeout(entry.timer);
  entry.resolve(response);
}

function connect() {
  port = api.runtime.connectNative(HOST);
  port.onMessage.addListener((message) => settle(message.id, message));
  port.onDisconnect.addListener(() => {
    const reason = api.runtime.lastError?.message || "Native host disconnected";
    port = null;
    for (const id of [...pending.keys()]) {
      settle(id, failure("host_unavailable", `无法连接 Banana Intelligence（${reason}）。请确认 App 已安装并至少启动过一次。`));
    }
  });
}

// Chrome: one long-lived stdio port. Safari: one request per message through the app extension.
function sendNative(message) {
  const id = nextId++;
  const payload = { ...message, id };
  if (IS_SAFARI) {
    return api.runtime
      .sendNativeMessage(HOST, payload)
      .then((response) => response ?? failure("host_unavailable", "Banana Intelligence 没有响应"))
      .catch((error) => failure("host_unavailable", String(error?.message || error)));
  }
  return new Promise((resolve) => {
    const timer = setTimeout(() => settle(id, failure("timeout", "翻译超时")), REQUEST_TIMEOUT_MS);
    pending.set(id, { resolve, timer });
    try {
      if (!port) connect();
      port.postMessage(payload);
    } catch (error) {
      settle(id, failure("host_unavailable", String(error?.message || error)));
    }
  });
}

async function getConfig() {
  if (cachedConfig && Date.now() - cachedConfig.at < CONFIG_TTL_MS) return cachedConfig.value;
  const response = await sendNative({ type: "config" });
  if (response.ok) cachedConfig = { at: Date.now(), value: response };
  return response;
}

const isPdfUrl = (url) => /^(https?|file):/i.test(url || "") && /\.pdf($|[?#])/i.test(url);
const viewerUrl = (src) => api.runtime.getURL("pdf/viewer.html") + "?src=" + encodeURIComponent(src);
const isViewer = (url) => (url || "").startsWith(api.runtime.getURL("pdf/viewer.html"));

async function toggleTab(tab) {
  if (!tab?.id) return;
  if (isViewer(tab.url)) {
    api.runtime.sendMessage({ type: "viewer-toggle", tabId: tab.id }).catch(() => {});
    return;
  }
  if (isPdfUrl(tab.url)) {
    api.tabs.update(tab.id, { url: viewerUrl(tab.url) });
    return;
  }
  let reply;
  try {
    reply = await api.tabs.sendMessage(tab.id, { type: "toggle" });
  } catch {
    // Tab was open before the extension loaded: inject on demand, then retry.
    try {
      await api.scripting.insertCSS({ target: { tabId: tab.id }, files: ["inject.css"] });
      await api.scripting.executeScript({ target: { tabId: tab.id }, files: ["lang.js", "content.js"] });
      reply = await api.tabs.sendMessage(tab.id, { type: "toggle" });
    } catch {
      return; // Restricted page (browser UI, extension gallery…).
    }
  }
  // PDFs served without a .pdf suffix: the content script detects them by content type.
  if (reply?.pdf && tab.url) api.tabs.update(tab.id, { url: viewerUrl(tab.url) });
}

api.action.onClicked.addListener(toggleTab);

api.runtime.onInstalled.addListener(() => {
  api.contextMenus.create(
    { id: "banana-toggle", title: "翻译此页面（双语对照）", contexts: ["page"] },
    () => void api.runtime.lastError
  );
});
api.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId === "banana-toggle") toggleTab(tab);
});

api.runtime.onMessage.addListener((message, sender, sendResponse) => {
  switch (message?.type) {
    case "translateBatch":
      sendNative({ type: "translateBatch", texts: message.texts, target: message.target }).then(sendResponse);
      return true;
    case "config":
      getConfig().then(sendResponse);
      return true;
    case "openPdf":
      if (sender.tab?.id && sender.tab.url) api.tabs.update(sender.tab.id, { url: viewerUrl(sender.tab.url) });
      return false;
    default:
      return false;
  }
});
