// Bilingual page translation: appends the translation under each paragraph. No dependencies, no build step.
(() => {
  if (globalThis.__bananaContent) return;
  globalThis.__bananaContent = true;

  const api = globalThis.browser ?? globalThis.chrome;
  const { targetFor, shouldTranslate, normalize, pack } = globalThis.BananaLang;

  const BLOCKS = "p,li,h1,h2,h3,h4,h5,h6,td,th,blockquote,dd,dt,figcaption,summary,caption,div,section,article";
  const BLOCK_CHILD =
    "p,li,ul,ol,h1,h2,h3,h4,h5,h6,table,tr,td,th,blockquote,dl,dd,dt,figure,figcaption,pre,div,section,article,header,footer,nav,main,aside,form,details,summary,hr,address,fieldset";
  const SKIP =
    "code,pre,script,style,noscript,textarea,input,select,button,math,svg,canvas,video,audio,iframe,[contenteditable=''],[contenteditable='true'],[translate='no'],.notranslate,.banana-tr,.banana-toast,.banana-fab";
  const MARK = "data-banana";
  const BATCH_CHARS = 2000;
  const BATCH_ITEMS = 40;
  const MAX_CONCURRENT = 3;

  let active = false;
  let target = "zh-Hans";
  let running = 0;
  let flushTimer = 0;
  let scanTimer = 0;
  let viewObserver = null;
  let domObserver = null;
  let hotkey = null;
  const queue = [];
  const cache = new Map();
  const texts = new WeakMap();
  const pendingRoots = new Set();

  // ---- extraction -------------------------------------------------------

  function isCandidate(el) {
    if (el.hasAttribute(MARK) || el.closest(SKIP)) return false;
    if (el.querySelector(BLOCK_CHILD)) return false; // leaf blocks only
    const text = normalize(el.textContent || "");
    if (!shouldTranslate(text, target)) return false;
    texts.set(el, text);
    return true;
  }

  function scan(root) {
    if (!active || !root.isConnected) return;
    const found = root.matches?.(BLOCKS) ? [root] : [];
    for (const el of root.querySelectorAll(BLOCKS)) found.push(el);
    for (const el of found) {
      if (!isCandidate(el)) continue;
      el.setAttribute(MARK, "seen");
      viewObserver.observe(el);
    }
  }

  // ---- rendering --------------------------------------------------------

  function slotFor(el) {
    let slot = el.querySelector(":scope > .banana-tr");
    if (!slot) {
      slot = document.createElement("span");
      slot.className = "banana-tr banana-loading";
      slot.lang = target === "en" ? "en" : "zh-CN";
      slot.setAttribute("translate", "no");
      el.appendChild(slot);
    }
    return slot;
  }

  function show(el, translation) {
    const slot = slotFor(el);
    slot.classList.remove("banana-loading", "banana-error");
    slot.textContent = translation;
    el.setAttribute(MARK, "done");
  }

  function showError(el, message) {
    const slot = slotFor(el);
    slot.classList.remove("banana-loading");
    slot.classList.add("banana-error");
    slot.textContent = message;
    el.setAttribute(MARK, "error");
  }

  function toast(message) {
    document.querySelector(".banana-toast")?.remove();
    const node = document.createElement("div");
    node.className = "banana-toast";
    node.textContent = message;
    document.documentElement.appendChild(node);
    setTimeout(() => node.remove(), 6000);
  }

  // ---- translation queue ------------------------------------------------

  function enqueue(el) {
    const text = texts.get(el);
    if (!text) return;
    const hit = cache.get(text);
    if (hit !== undefined) return show(el, hit);
    slotFor(el);
    el.setAttribute(MARK, "queued");
    queue.push(el);
    if (!flushTimer) flushTimer = setTimeout(flush, 60);
  }

  function flush() {
    flushTimer = 0;
    if (!active) return;
    const free = MAX_CONCURRENT - running;
    if (free <= 0 || !queue.length) return;
    const batches = pack(queue.splice(0), BATCH_CHARS, BATCH_ITEMS, (el) => texts.get(el).length);
    for (const batch of batches.slice(0, free)) translate(batch);
    for (const batch of batches.slice(free)) queue.push(...batch);
  }

  async function translate(batch) {
    running++;
    const generation = session;
    let response;
    try {
      response = await api.runtime.sendMessage({ type: "translateBatch", texts: batch.map((el) => texts.get(el)), target });
    } catch (error) {
      response = { ok: false, error: { code: "host_unavailable", message: String(error?.message || error) } };
    }
    running--;
    if (!active || generation !== session) return;
    if (response?.ok && response.translations?.length === batch.length) {
      batch.forEach((el, index) => {
        cache.set(texts.get(el), response.translations[index]);
        if (el.isConnected) show(el, response.translations[index]);
      });
      flush();
      return;
    }
    const error = response?.error || { code: "unknown", message: "翻译失败" };
    batch.forEach((el) => el.isConnected && showError(el, "⚠︎ " + error.message));
    if (["host_unavailable", "engine_unavailable", "invalid_configuration"].includes(error.code)) {
      // Nothing will work until the user fixes the setup: stop asking.
      for (const el of queue.splice(0)) showError(el, "⚠︎ " + error.message);
      toast("Banana Intelligence：" + error.message);
      return;
    }
    flush();
  }

  // ---- lifecycle --------------------------------------------------------

  let session = 0;

  function start() {
    active = true;
    session++;
    target = targetFor((document.body?.innerText || "").slice(0, 4000));
    viewObserver = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          viewObserver.unobserve(entry.target);
          enqueue(entry.target);
        }
      },
      { rootMargin: "100% 0px" } // viewport plus one screen above and below
    );
    domObserver = new MutationObserver((mutations) => {
      for (const mutation of mutations) {
        for (const node of mutation.addedNodes) {
          if (node.nodeType !== 1 || /\bbanana-(tr|toast|fab)\b/.test(node.className)) continue;
          pendingRoots.add(node);
        }
      }
      if (pendingRoots.size && !scanTimer) {
        scanTimer = setTimeout(() => {
          scanTimer = 0;
          const roots = [...pendingRoots];
          pendingRoots.clear();
          roots.forEach(scan);
        }, 300);
      }
    });
    scan(document.body);
    domObserver.observe(document.body, { childList: true, subtree: true });
  }

  function stop() {
    active = false;
    session++;
    viewObserver?.disconnect();
    domObserver?.disconnect();
    clearTimeout(flushTimer);
    clearTimeout(scanTimer);
    flushTimer = scanTimer = 0;
    queue.length = 0;
    pendingRoots.clear();
    document.querySelectorAll(".banana-tr,.banana-toast").forEach((node) => node.remove());
    document.querySelectorAll(`[${MARK}]`).forEach((el) => el.removeAttribute(MARK));
  }

  function toggle() {
    if (document.contentType === "application/pdf") return { pdf: true };
    active ? stop() : start();
    fab?.classList.toggle("banana-on", active);
    return { active };
  }

  // Peeled banana with a bite (same shape as the app icon); colors come from inject.css.
  const BANANA_SVG =
    '<svg viewBox="150 140 724 750" aria-hidden="true"><defs><mask id="banana-fab-bite"><rect x="0" y="0" width="1024" height="1024" fill="#fff"/>' +
    '<circle cx="628" cy="772" r="92"/><circle cx="596" cy="860" r="48"/></mask></defs><g transform="translate(0 1024) scale(1 -1)">' +
    '<path class="banana-peel" d="M418 540C330 560 236 500 196 372C290 400 360 440 440 400ZM606 540C694 560 788 500 828 372C734 400 664 440 584 400Z"/>' +
    '<rect class="banana-flesh" x="430" y="420" width="164" height="450" rx="82" mask="url(#banana-fab-bite)"/>' +
    '<path class="banana-peel" d="M414 520C410 380 440 240 486 178Q512 150 538 178C584 240 614 380 610 520Z"/>' +
    '<path class="banana-front" d="M440 548Q512 572 584 548C590 440 556 340 512 300C468 340 434 440 440 548Z"/></g></svg>';

  // Floating button on the right edge: one click translates the page, another restores it.
  let fab = null;
  function userToggle() {
    if (toggle().pdf) api.runtime.sendMessage({ type: "openPdf" }).catch(() => {});
  }
  function addFab() {
    if (fab || window.top !== window || !document.body || document.contentType === "application/pdf") return;
    fab = document.createElement("button");
    fab.type = "button";
    fab.className = "banana-fab";
    fab.innerHTML = BANANA_SVG;
    fab.setAttribute("aria-label", "翻译此页面");
    fab.title = "Banana Intelligence：翻译此页面（再点一次恢复）";
    fab.setAttribute("translate", "no");
    fab.addEventListener("click", userToggle);
    document.documentElement.appendChild(fab);
  }
  addFab();

  api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (message?.type === "toggle") sendResponse(toggle());
  });

  // In-page shortcut, configured in the app's settings (default ⌥A).
  api.runtime
    .sendMessage({ type: "config" })
    .then((response) => {
      if (response?.ok && response.hotkey) hotkey = response.hotkey;
    })
    .catch(() => {});

  addEventListener(
    "keydown",
    (event) => {
      if (!hotkey || event.repeat || event.code !== hotkey.code) return;
      if (event.altKey !== hotkey.alt || event.ctrlKey !== hotkey.ctrl || event.metaKey !== hotkey.meta || event.shiftKey !== hotkey.shift) return;
      event.preventDefault();
      event.stopPropagation();
      userToggle();
    },
    true
  );
})();
