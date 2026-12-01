// Bilingual page translation: inserts the translation after each paragraph. No dependencies, no build step.
(() => {
  if (globalThis.__bananaContent) return;
  globalThis.__bananaContent = true;

  const api = globalThis.browser ?? globalThis.chrome;
  const { targetFor, shouldTranslate, isProse, normalize, pack } = globalThis.BananaLang;

  // Never read or touched.
  const HARD_SKIP =
    "script,style,noscript,template,textarea,input,select,option,button,label,pre,math,canvas,video,audio,iframe,object,embed," +
    "[role='button'],[role='tab'],[role='menuitem'],[role='option'],[contenteditable=''],[contenteditable='true'],[translate='no']," +
    ".notranslate,.banana-tr,.banana-toast,.banana-fab";
  // Ignored inside a paragraph without splitting it.
  const NEUTRAL = "svg,img,picture,wbr,[aria-hidden='true']";
  const CODE = "code,kbd,samp,var";
  // Page chrome: only full sentences are translated here, so a menu is never half translated.
  const CHROME =
    "nav,footer,aside,[role='navigation'],[role='menu'],[role='menubar'],[role='listbox'],[role='toolbar'],[role='tablist'],[role='tree']";
  const HEADING = "h1,h2,h3,h4,h5,h6,[role='heading']";
  const TEXT = "p,li,blockquote,dd,figcaption";
  const BLOCK_TAGS =
    "p,li,ul,ol,h1,h2,h3,h4,h5,h6,table,tr,td,th,blockquote,dl,dd,dt,figure,figcaption,pre,div,section,article,header,footer,nav,main,aside,form,details,summary,hr,address,fieldset";
  const BATCH_CHARS = 2000;
  const BATCH_ITEMS = 40;
  const MAX_CONCURRENT = 3;
  const FATAL = ["host_unavailable", "engine_unavailable", "invalid_configuration"];

  let active = false;
  let target = "zh-Hans";
  let session = 0;
  let warned = false;
  let running = 0;
  let flushTimer = 0;
  let scanTimer = 0;
  let viewObserver = null;
  let domObserver = null;
  let seen = new WeakSet(); // first node of every paragraph already picked up
  let units = new WeakMap(); // block element -> its paragraphs
  const queue = [];
  const cache = new Map();
  const pendingRoots = new Set();

  // ---- extraction -------------------------------------------------------
  // A paragraph ("unit") is a run of text and inline nodes inside a block. Blocks may mix runs with child blocks.

  // true: inline content, false: a block to descend into, null: not rendered.
  function isInline(el) {
    const display = getComputedStyle(el).display;
    if (display === "none") return null;
    return (display.startsWith("inline") || display === "contents") && !el.querySelector(BLOCK_TAGS);
  }

  function collect(block) {
    let run = [];
    let afterBreak = false;
    const flush = () => {
      if (run.length) addUnit(block, run);
      run = [];
    };
    for (const node of block.childNodes) {
      if (node.nodeType === 3) {
        if (!node.nodeValue.trim() && !run.length) continue;
        if (node.nodeValue.trim()) afterBreak = false;
        run.push(node);
        continue;
      }
      if (node.nodeType !== 1 || node.matches(NEUTRAL)) continue;
      if (node.tagName === "BR") {
        if (afterBreak) flush(); // <br><br> separates paragraphs
        afterBreak = true;
        continue;
      }
      afterBreak = false;
      if (node.matches(HARD_SKIP)) {
        flush();
        continue;
      }
      const inline = isInline(node);
      if (inline === null) continue;
      if (inline) run.push(node);
      else {
        flush();
        collect(node);
      }
    }
    flush();
  }

  const wordCount = (text) => (text.match(/[\p{L}\p{N}]+/gu) || []).length;

  // Menus and metadata rows ("past | comments | ask", "523 points by x | 288 comments"): several short links, little else.
  function isLinkCluster(run) {
    const links = run.flatMap((node) => (node.nodeType !== 1 ? [] : node.matches("a") ? [node] : [...node.querySelectorAll("a")]));
    if (links.length < 2 || links.some((link) => wordCount(link.textContent) >= 4)) return false;
    const linked = links.reduce((sum, link) => sum + wordCount(link.textContent), 0);
    return wordCount(run.map((node) => node.textContent).join(" ")) - linked < 4;
  }

  function levelFor(block, run) {
    if (block.closest(CHROME)) return "chrome";
    if (block.closest(HEADING)) return "heading";
    if (block.closest("a")) return "strict";
    const texty = run.filter((node) => node.textContent.trim());
    if (texty.length === 1 && texty[0].nodeType === 1 && texty[0].matches("a")) return "strict"; // a bare link
    return block.closest(TEXT) ? "text" : "strict";
  }

  function addUnit(block, run) {
    while (run.length && !run[run.length - 1].textContent.trim()) run.pop();
    if (!run.length || seen.has(run[0])) return;
    const text = normalize(run.map((node) => node.textContent).join(""));
    const prose = normalize(run.map((node) => (node.nodeType === 1 && node.matches(CODE) ? "" : node.textContent)).join(""));
    if (!shouldTranslate(text, target) || !isProse(prose, levelFor(block, run)) || isLinkCluster(run)) return;
    const box = block.getBoundingClientRect();
    if (box.width < 8 || box.height < 8) return; // hidden or screen-reader-only
    if (block.checkVisibility?.({ visibilityProperty: true, opacityProperty: true }) === false) return; // closed menus, hidden tabs
    seen.add(run[0]);
    const only = run.length === 1 && run[0].nodeType === 1 ? run[0] : null;
    const unit = { block, nodes: run, first: run[0], last: run[run.length - 1], only, text, slot: null };
    // Frameworks re-render text in place: forget paragraphs whose nodes are gone.
    const kept = (units.get(block) || []).filter((old) => old.first.isConnected || (drop(old), (old.dead = true), false));
    kept.push(unit);
    units.set(block, kept);
    viewObserver.observe(block);
  }

  // Virtual lists and live updates rewrite text in place: a translation must not outlive its source text.
  function revalidate(block) {
    const list = units.get(block);
    if (!list) return;
    const fresh = list.filter((unit) => {
      const current = unit.nodes.every((node) => node.isConnected)
        ? normalize(unit.nodes.map((node) => (node === unit.only ? ownText(node, unit.slot) : node.textContent)).join(""))
        : null;
      if (current === unit.text) return true;
      drop(unit);
      unit.dead = true; // a pending reply must not bring it back
      seen.delete(unit.first);
      return false;
    });
    units.set(block, fresh);
  }
  const ownText = (el, slot) => (slot?.parentNode === el ? [...el.childNodes].filter((n) => n !== slot).map((n) => n.textContent).join("") : el.textContent);

  function scan(root) {
    if (!active || !root.isConnected || root.closest(HARD_SKIP)) return;
    let block = root;
    while (block !== document.body && block.parentElement && isInline(block) !== false) block = block.parentElement;
    revalidate(block);
    collect(block);
  }

  // ---- rendering --------------------------------------------------------

  function slotFor(unit) {
    if (unit.slot?.isConnected) return unit.slot;
    const slot = document.createElement("span");
    slot.className = "banana-tr banana-loading";
    slot.lang = target === "en" ? "en" : "zh-CN";
    slot.setAttribute("translate", "no");
    // In a flex / grid row a sibling would become its own column: keep the translation inside the text element.
    const row = /flex|grid/.test(getComputedStyle(unit.block).display);
    if (row && unit.only) unit.only.appendChild(slot);
    else unit.last.after(slot);
    unit.slot = slot;
    return slot;
  }

  // Failures never leave markers in the page; the user gets one toast instead.
  function drop(unit) {
    unit.slot?.remove();
    unit.slot = null;
  }

  function show(unit, translation) {
    if (unit.dead || !unit.last.isConnected) return;
    const clean = normalize(translation || "");
    if (!clean || clean === unit.text) return drop(unit); // nothing to add
    const slot = slotFor(unit);
    slot.classList.remove("banana-loading");
    slot.textContent = clean;
  }

  function toast(message) {
    document.querySelector(".banana-toast")?.remove();
    const node = document.createElement("div");
    node.className = "banana-toast";
    node.textContent = message;
    document.documentElement.appendChild(node);
    setTimeout(() => node.remove(), 6000);
  }

  function syncFab() {
    fab?.classList.toggle("banana-on", active);
    fab?.classList.toggle("banana-busy", active && (running > 0 || queue.length > 0));
  }

  // ---- translation queue ------------------------------------------------

  function enqueue(unit) {
    if (unit.dead || unit.slot || !unit.last.isConnected) return;
    const hit = cache.get(unit.text);
    if (hit !== undefined) return show(unit, hit);
    slotFor(unit);
    queue.push(unit);
    if (!flushTimer) flushTimer = setTimeout(flush, 60);
    syncFab();
  }

  function flush() {
    flushTimer = 0;
    if (!active) return;
    const free = MAX_CONCURRENT - running;
    if (free > 0 && queue.length) {
      const batches = pack(queue.splice(0), BATCH_CHARS, BATCH_ITEMS, (unit) => unit.text.length);
      for (const batch of batches.slice(0, free)) translate(batch);
      for (const batch of batches.slice(free)) queue.push(...batch);
    }
    syncFab();
  }

  async function translate(batch) {
    running++;
    const generation = session;
    let response;
    try {
      response = await api.runtime.sendMessage({ type: "translateBatch", texts: batch.map((unit) => unit.text), target });
    } catch (error) {
      response = { ok: false, error: { code: "host_unavailable", message: String(error?.message || error) } };
    }
    response ??= { ok: false, error: { code: "host_unavailable", message: "扩展后台没有响应，请重新启动浏览器后再试" } };
    running--;
    if (!active || generation !== session) return;
    if (response.ok && response.translations?.length === batch.length) {
      batch.forEach((unit, index) => {
        cache.set(unit.text, response.translations[index]);
        show(unit, response.translations[index]);
      });
      return flush();
    }
    const error = response.error || { code: "unknown", message: "翻译失败" };
    batch.forEach(drop);
    if (FATAL.includes(error.code)) {
      // Nothing will work until the user fixes the setup: restore the page and say why once.
      stop();
      toast("Banana Intelligence：" + error.message);
      return;
    }
    if (!warned) toast("Banana Intelligence：部分段落翻译失败（" + error.message + "）");
    warned = true;
    flush();
  }

  // ---- lifecycle --------------------------------------------------------

  function onMutations(mutations) {
    for (const mutation of mutations) {
      const changed = mutation.type === "characterData" ? [mutation.target] : [...mutation.addedNodes, ...mutation.removedNodes.length ? [mutation.target] : []];
      for (const node of changed) {
        const el = node.nodeType === 1 ? node : node.nodeType === 3 ? node.parentElement : null;
        if (el && !el.closest(".banana-tr,.banana-toast,.banana-fab")) pendingRoots.add(el);
      }
    }
    if (!pendingRoots.size || scanTimer) return;
    scanTimer = setTimeout(() => {
      scanTimer = 0;
      const roots = [...pendingRoots];
      pendingRoots.clear();
      roots.forEach(scan);
    }, 300);
  }

  function start() {
    active = true;
    warned = false;
    session++;
    target = targetFor((document.body?.innerText || "").slice(0, 4000));
    viewObserver = new IntersectionObserver(
      (entries) => {
        for (const entry of entries) {
          if (!entry.isIntersecting) continue;
          viewObserver.unobserve(entry.target);
          (units.get(entry.target) || []).forEach(enqueue);
        }
      },
      { rootMargin: "100% 0px" } // viewport plus one screen above and below
    );
    domObserver = new MutationObserver(onMutations);
    collect(document.body);
    domObserver.observe(document.body, { childList: true, characterData: true, subtree: true });
    syncFab();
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
    seen = new WeakSet();
    units = new WeakMap();
    document.querySelectorAll(".banana-tr,.banana-toast").forEach((node) => node.remove());
    syncFab();
  }

  function toggle() {
    active ? stop() : start();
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

  // Floating button on the right edge: one click translates the page, another restores it. Drag it up or down to move it.
  let fab = null;
  function placeFab(ratio) {
    if (typeof ratio === "number") fab.style.top = Math.min(0.9, Math.max(0.05, ratio)) * 100 + "%";
  }
  function addFab() {
    if (fab || window.top !== window || !document.body || !/html/i.test(document.contentType)) return;
    fab = document.createElement("button");
    fab.type = "button";
    fab.className = "banana-fab";
    fab.innerHTML = BANANA_SVG;
    fab.setAttribute("aria-label", "翻译此页面");
    fab.title = "Banana Intelligence：翻译此页面（再点一次恢复，可上下拖动）";
    fab.setAttribute("translate", "no");
    let grab = null;
    let dragged = false;
    fab.addEventListener("pointerdown", (event) => {
      grab = { y: event.clientY, top: fab.getBoundingClientRect().top };
      dragged = false;
      fab.setPointerCapture(event.pointerId);
    });
    fab.addEventListener("pointermove", (event) => {
      if (!grab || (!dragged && Math.abs(event.clientY - grab.y) < 5)) return;
      dragged = true;
      placeFab((grab.top + event.clientY - grab.y) / window.innerHeight);
    });
    fab.addEventListener("pointerup", () => {
      grab = null;
      if (dragged) api.storage?.local.set({ fabTop: fab.getBoundingClientRect().top / window.innerHeight });
    });
    fab.addEventListener("click", () => (dragged ? (dragged = false) : toggle()));
    document.documentElement.appendChild(fab);
    api.storage?.local.get("fabTop").then((saved) => placeFab(saved?.fabTop), () => {});
  }
  addFab();

  api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
    if (message?.type === "toggle") sendResponse(toggle());
  });
})();
