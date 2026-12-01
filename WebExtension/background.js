// Background script (Chrome MV3 service worker / Safari background page).
// Owns the native connection; never sees API keys and never calls a translation API itself.
const api = globalThis.browser ?? globalThis.chrome;
const HOST = "com.yanyu.banana_intelligence";
const IS_SAFARI = api.runtime.getURL("").startsWith("safari-web-extension:");
const REQUEST_TIMEOUT_MS = 200000;

let port = null;
let nextId = 1;
const pending = new Map();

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

async function toggleTab(tab) {
  if (!tab?.id) return;
  try {
    await api.tabs.sendMessage(tab.id, { type: "toggle" });
  } catch {
    // Tab was open before the extension loaded: inject on demand, then retry.
    try {
      await api.scripting.insertCSS({ target: { tabId: tab.id }, files: ["inject.css"] });
      await api.scripting.executeScript({ target: { tabId: tab.id }, files: ["lang.js", "content.js"] });
      await api.tabs.sendMessage(tab.id, { type: "toggle" });
    } catch {
      return; // Restricted page (browser UI, extension gallery…).
    }
  }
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

api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  if (message?.type !== "translateBatch") return false;
  sendNative({ type: "translateBatch", texts: message.texts, target: message.target }).then(sendResponse);
  return true;
});
