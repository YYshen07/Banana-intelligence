// Bilingual PDF reader: pdf.js page on the left, translated paragraphs on the right.
// pdf.js is only ever loaded by this page, never injected into web pages.
import * as pdfjs from "./pdfjs/pdf.min.mjs";

pdfjs.GlobalWorkerOptions.workerSrc = new URL("./pdfjs/pdf.worker.min.mjs", import.meta.url).href;

const api = globalThis.browser ?? globalThis.chrome;
const { targetFor, shouldTranslate, pack } = globalThis.BananaLang;
const { paragraphs } = globalThis.BananaPDF;

const BATCH_CHARS = 2000;
const BATCH_ITEMS = 30;
const MAX_CONCURRENT = 3;

const pagesEl = document.getElementById("pages");
const statusEl = document.getElementById("status");
const toggleEl = document.getElementById("toggle");
const src = new URLSearchParams(location.search).get("src") || "";

let pdf = null;
let target = null;
let showTranslation = true;
let running = 0;
let halted = false;
const queue = [];
const cache = new Map();

function fail(title, detail) {
  pagesEl.replaceChildren();
  const box = document.createElement("div");
  box.className = "message";
  const strong = document.createElement("strong");
  strong.textContent = title;
  box.append(strong, detail);
  pagesEl.append(box);
  statusEl.textContent = "";
}

// ---- translation queue ----------------------------------------------------

function pump() {
  if (halted || !showTranslation) return;
  const free = MAX_CONCURRENT - running;
  if (free <= 0 || !queue.length) return;
  const batches = pack(queue.splice(0), BATCH_CHARS, BATCH_ITEMS, (node) => node.dataset.source.length);
  for (const batch of batches.slice(0, free)) translate(batch);
  for (const batch of batches.slice(free)) queue.push(...batch);
}

async function translate(batch) {
  running++;
  let response;
  try {
    response = await api.runtime.sendMessage({ type: "translateBatch", texts: batch.map((node) => node.dataset.source), target });
  } catch (error) {
    response = { ok: false, error: { code: "host_unavailable", message: String(error?.message || error) } };
  }
  running--;
  if (response?.ok && response.translations?.length === batch.length) {
    batch.forEach((node, index) => {
      cache.set(node.dataset.source, response.translations[index]);
      node.className = "";
      node.textContent = response.translations[index];
    });
    statusEl.textContent = "";
  } else {
    const error = response?.error || { code: "unknown", message: "翻译失败" };
    for (const node of batch) {
      node.className = "error";
      node.textContent = "⚠︎ " + error.message;
    }
    if (["host_unavailable", "engine_unavailable", "invalid_configuration"].includes(error.code)) {
      halted = true;
      statusEl.textContent = error.message;
      for (const node of queue.splice(0)) {
        node.className = "error";
        node.textContent = "⚠︎ " + error.message;
      }
      return;
    }
  }
  pump();
}

// ---- pages ------------------------------------------------------------------

async function renderPage(section) {
  if (section.dataset.state) return;
  section.dataset.state = "rendering";
  const number = Number(section.dataset.page);
  const page = await pdf.getPage(number);
  const sheet = section.querySelector(".sheet");
  const base = page.getViewport({ scale: 1 });
  const cssWidth = Math.max(sheet.clientWidth, 320);
  const ratio = Math.min(globalThis.devicePixelRatio || 1, 2);
  const viewport = page.getViewport({ scale: (cssWidth / base.width) * ratio });
  const canvas = sheet.querySelector("canvas");
  canvas.width = Math.floor(viewport.width);
  canvas.height = Math.floor(viewport.height);
  sheet.style.aspectRatio = "";
  const [, content] = await Promise.all([
    page.render({ canvasContext: canvas.getContext("2d"), viewport, canvas }).promise,
    page.getTextContent(),
  ]);
  section.dataset.state = "done";
  fillTranslation(section, paragraphs(content.items));
}

function fillTranslation(section, texts) {
  const column = section.querySelector(".translation");
  const label = column.querySelector(".page-label");
  column.replaceChildren(label);
  if (!texts.length) {
    const note = document.createElement("div");
    note.className = "note";
    note.textContent = "此页没有文本层（可能是扫描版）。可以用 Banana Intelligence 的截图翻译。";
    column.append(note);
    return;
  }
  if (!target) target = targetFor(texts.join(" ").slice(0, 4000));
  for (const text of texts) {
    const node = document.createElement("p");
    if (!shouldTranslate(text, target)) {
      // Numbers, formulas, text already in the target language: keep as is.
      node.className = "keep";
      node.textContent = text;
    } else if (cache.has(text)) {
      node.textContent = cache.get(text);
    } else {
      node.className = "loading";
      node.dataset.source = text;
      queue.push(node);
    }
    column.append(node);
  }
  pump();
}

function buildPages(count, firstViewport) {
  const observer = new IntersectionObserver(
    (entries) => {
      for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        observer.unobserve(entry.target);
        renderPage(entry.target).catch((error) => {
          entry.target.querySelector(".translation").append(String(error?.message || error));
        });
      }
    },
    { rootMargin: "100% 0px" }
  );
  for (let number = 1; number <= count; number++) {
    const section = document.createElement("section");
    section.className = "page";
    section.dataset.page = String(number);
    const sheet = document.createElement("div");
    sheet.className = "sheet";
    sheet.style.aspectRatio = `${firstViewport.width} / ${firstViewport.height}`;
    sheet.append(document.createElement("canvas"));
    const column = document.createElement("div");
    column.className = "translation";
    const label = document.createElement("div");
    label.className = "page-label";
    label.textContent = `第 ${number} / ${count} 页`;
    column.append(label);
    section.append(sheet, column);
    pagesEl.append(section);
    observer.observe(section);
  }
}

// ---- boot -------------------------------------------------------------------

function setTranslationVisible(visible) {
  showTranslation = visible;
  document.body.classList.toggle("hide-translation", !visible);
  toggleEl.textContent = visible ? "隐藏译文" : "显示译文";
  if (visible) pump();
}

toggleEl.addEventListener("click", () => setTranslationVisible(!showTranslation));
api.runtime.onMessage.addListener((message) => {
  if (message?.type !== "viewer-toggle") return;
  api.tabs.getCurrent().then((tab) => {
    if (tab?.id === message.tabId) setTranslationVisible(!showTranslation);
  });
});

async function boot() {
  let url;
  try {
    url = new URL(src);
  } catch {
    return fail("没有可打开的 PDF", "请在 PDF 标签页点击 Banana Intelligence 按钮。");
  }
  if (!["http:", "https:", "file:"].includes(url.protocol)) return fail("不支持的地址", url.protocol);
  const name = decodeURIComponent(url.pathname.split("/").pop() || "PDF");
  document.getElementById("title").textContent = name;
  document.title = `${name} · Banana Intelligence`;
  document.getElementById("original").href = url.href;
  statusEl.textContent = "正在加载…";

  let data;
  try {
    const response = await fetch(url.href, { credentials: "include" });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    data = await response.arrayBuffer();
  } catch (error) {
    const hint =
      url.protocol === "file:"
        ? "本地文件需要在浏览器的扩展管理页为 Banana Intelligence 打开「允许访问文件网址」（Safari 不支持本地 PDF）。"
        : `无法下载该 PDF（${error?.message || error}）。`;
    return fail("PDF 加载失败", hint);
  }
  try {
    pdf = await pdfjs.getDocument({
      data,
      cMapUrl: new URL("./pdfjs/cmaps/", import.meta.url).href,
      cMapPacked: true,
      standardFontDataUrl: new URL("./pdfjs/standard_fonts/", import.meta.url).href,
      wasmUrl: new URL("./pdfjs/wasm/", import.meta.url).href,
    }).promise;
  } catch (error) {
    return fail("无法解析该 PDF", String(error?.message || error));
  }
  const first = await pdf.getPage(1);
  statusEl.textContent = "";
  buildPages(pdf.numPages, first.getViewport({ scale: 1 }));
}

boot();
