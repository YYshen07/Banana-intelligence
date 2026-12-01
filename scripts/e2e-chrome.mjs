#!/usr/bin/env node
// End-to-end check of the Chrome extension against the real native host, in headless Chrome.
// Usage: node scripts/e2e-chrome.mjs /path/to/Banana.app
// Zero dependencies: drives Chrome over the DevTools pipe.
import { spawn, execFileSync } from "node:child_process";
import fs from "node:fs";
import http from "node:http";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const app = (process.argv[2] || "").replace(/\/$/, "");
if (!app) throw new Error("usage: e2e-chrome.mjs /path/to/Banana.app");
const chromeBinary = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const EXTENSION_ID = "ijojfbniaiefimkfjpfhboindkangfck";
const hasCJK = (text) => /[\u4e00-\u9fff]/.test(text);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

function assert(condition, message) {
  if (!condition) throw new Error("ASSERTION FAILED: " + message);
  console.log("  ✓ " + message);
}

// ---- fixtures ---------------------------------------------------------------

const PAGE = `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Fixture</title></head><body>
<h1 id="title">Liquid Glass design language</h1>
<p id="p1">Liquid Glass is a translucent material that reflects and refracts its surroundings.</p>
<p id="p2">It dynamically transforms to help bring greater focus to <a href="#x">content</a> and <b>controls</b>.</p>
<pre id="code">let answer = compute(the, value)</pre>
<p id="zh">这一段已经是中文，不需要再翻译。</p>
<ul><li id="li1">Fast on-device translation with a small local model.</li></ul>
<p id="num">42</p>
<div style="height:6000px"></div>
<p id="far">This paragraph is far below the fold and should be translated lazily.</p>
</body></html>`;

// A tiny valid one-page PDF with real text (Helvetica, WinAnsi).
function makePDF(lines) {
  const content =
    "BT /F1 12 Tf 72 720 Td 14 TL\n" + lines.map((line) => `(${line.replace(/[()\\]/g, "\\$&")}) Tj T*`).join("\n") + "\nET";
  const objects = [
    "<< /Type /Catalog /Pages 2 0 R >>",
    "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
    `<< /Length ${content.length} >>\nstream\n${content}\nendstream`,
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
  ];
  let pdf = "%PDF-1.4\n";
  const offsets = [];
  objects.forEach((body, index) => {
    offsets.push(pdf.length);
    pdf += `${index + 1} 0 obj\n${body}\nendobj\n`;
  });
  const xref = pdf.length;
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  for (const offset of offsets) pdf += String(offset).padStart(10, "0") + " 00000 n \n";
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(pdf, "latin1");
}
const PDF = makePDF([
  "Machine translation with small local models",
  "",
  "Large language models can translate between many languages. This short",
  "document checks that the bilingual reader extracts text from the page,",
  "merges wrapped lines into paragraphs and shows the translation next to it.",
]);

// ---- Chrome over the DevTools pipe --------------------------------------------

class Chrome {
  constructor(proc) {
    this.proc = proc;
    this.nextId = 1;
    this.pending = new Map();
    this.buffer = Buffer.alloc(0);
    proc.stdio[4].on("data", (chunk) => {
      this.buffer = Buffer.concat([this.buffer, chunk]);
      let end;
      while ((end = this.buffer.indexOf(0)) >= 0) {
        const message = JSON.parse(this.buffer.subarray(0, end).toString());
        this.buffer = this.buffer.subarray(end + 1);
        const entry = message.id && this.pending.get(message.id);
        if (!entry) continue;
        this.pending.delete(message.id);
        message.error ? entry.reject(new Error(`${entry.method}: ${message.error.message}`)) : entry.resolve(message.result);
      }
    });
  }
  send(method, params = {}, sessionId) {
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject, method });
      this.proc.stdio[3].write(JSON.stringify({ id, method, params, sessionId }) + "\0");
    });
  }
  async evaluate(sessionId, expression) {
    const result = await this.send("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true }, sessionId);
    if (result.exceptionDetails) throw new Error("evaluate failed: " + JSON.stringify(result.exceptionDetails).slice(0, 400));
    return result.result.value;
  }
  async waitFor(sessionId, expression, label, timeoutMs = 60000) {
    const deadline = Date.now() + timeoutMs;
    for (;;) {
      const value = await this.evaluate(sessionId, expression).catch(() => undefined);
      if (value) return value;
      if (Date.now() > deadline) throw new Error("timed out waiting for: " + label);
      await sleep(150);
    }
  }
  async attach(targetId) {
    return (await this.send("Target.attachToTarget", { targetId, flatten: true })).sessionId;
  }
  async serviceWorker() {
    const deadline = Date.now() + 15000;
    for (;;) {
      const { targetInfos } = await this.send("Target.getTargets");
      const worker = targetInfos.find((t) => t.type === "service_worker" && t.url.startsWith(`chrome-extension://${EXTENSION_ID}/`));
      if (worker) return this.attach(worker.targetId);
      if (Date.now() > deadline) throw new Error("extension service worker not found");
      await sleep(200);
    }
  }
}

// ---- run ----------------------------------------------------------------------

const work = fs.mkdtempSync(path.join(os.tmpdir(), "banana-e2e-"));
const extensionDir = path.join(work, "extension");
const profile = path.join(work, "profile");
execFileSync(path.join(root, "scripts/package-extension.sh"), ["chrome", extensionDir]);
fs.mkdirSync(path.join(profile, "NativeMessagingHosts"), { recursive: true });
fs.writeFileSync(
  path.join(profile, "NativeMessagingHosts/com.yanyu.banana_intelligence.json"),
  JSON.stringify({
    name: "com.yanyu.banana_intelligence",
    description: "Banana Intelligence translation bridge",
    path: `${app}/Contents/MacOS/Banana`,
    type: "stdio",
    allowed_origins: [`chrome-extension://${EXTENSION_ID}/`],
  })
);

const server = http.createServer((request, response) => {
  if (request.url.startsWith("/paper")) {
    response.writeHead(200, { "Content-Type": "application/pdf" });
    response.end(PDF);
  } else {
    response.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    response.end(PAGE);
  }
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const origin = `http://127.0.0.1:${server.address().port}`;

const proc = spawn(
  chromeBinary,
  [
    "--headless=new", "--remote-debugging-pipe", "--enable-unsafe-extension-debugging", `--user-data-dir=${profile}`,
    "--no-first-run", "--no-default-browser-check", "--disable-search-engine-choice-screen", "--window-size=1200,900", "about:blank",
  ],
  { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] }
);
const chrome = new Chrome(proc);
let failed = false;
try {
  console.log("Loading the unpacked extension");
  const loaded = await chrome.send("Extensions.loadUnpacked", { path: extensionDir });
  assert(loaded.id === EXTENSION_ID, `extension ID is the fixed one (${loaded.id})`);

  console.log("Web page: bilingual translation");
  const { targetId } = await chrome.send("Target.createTarget", { url: `${origin}/article.html` });
  const page = await chrome.attach(targetId);
  await chrome.send("Runtime.enable", {}, page);
  await chrome.waitFor(page, "document.readyState === 'complete'", "page load");
  // The content script lives in an isolated world; observe its effects through the DOM only.
  assert((await chrome.evaluate(page, "document.querySelectorAll('.banana-tr').length")) === 0, "nothing is injected before the user asks");

  await sleep(1500); // let the content script fetch the shortcut from the app
  const key = { key: "å", code: "KeyA", windowsVirtualKeyCode: 65, nativeVirtualKeyCode: 0, modifiers: 1 };
  await chrome.send("Input.dispatchKeyEvent", { type: "rawKeyDown", ...key }, page);
  await chrome.send("Input.dispatchKeyEvent", { type: "keyUp", ...key }, page);
  await chrome.waitFor(page, "document.querySelector('#p1 > .banana-tr:not(.banana-loading)')", "first translation after ⌥A");
  await chrome.waitFor(page, "!document.querySelector('#li1 > .banana-tr.banana-loading, #p2 > .banana-tr.banana-loading, #title > .banana-tr.banana-loading')", "visible paragraphs translated");
  const state = await chrome.evaluate(page, `(() => {
    const tr = (id) => document.querySelector('#' + id + ' > .banana-tr');
    const text = (id) => tr(id) ? tr(id).textContent : null;
    return { title: text('title'), p1: text('p1'), p2: text('p2'), li1: text('li1'), code: text('code'), zh: text('zh'), num: text('num'), far: text('far'),
      p1Error: tr('p1').classList.contains('banana-error'), original: document.querySelector('#p2 a').textContent,
      lang: tr('p1').lang, position: tr('p1').parentElement.id };
  })()`);
  console.log("   ", JSON.stringify(state));
  assert(!state.p1Error && hasCJK(state.p1), "paragraph translated into Chinese by the native host");
  assert(hasCJK(state.title) && hasCJK(state.p2) && hasCJK(state.li1), "heading, paragraph with inline markup and list item translated");
  assert(state.position === "p1" && state.lang === "zh-CN", "translation sits inside the original paragraph block, below the source text");
  assert(state.original === "content", "original text and its links are untouched (bilingual, not replaced)");
  assert(state.code === null, "code blocks are skipped");
  assert(state.zh === null, "paragraphs already in the target language are skipped");
  assert(state.num === null, "too-short text is skipped");
  assert(state.far === null, "paragraphs far below the viewport are not translated yet (lazy)");

  await chrome.evaluate(page, "document.getElementById('far').scrollIntoView()");
  await chrome.waitFor(page, "document.querySelector('#far > .banana-tr:not(.banana-loading)')", "lazy translation after scrolling");
  assert(hasCJK(await chrome.evaluate(page, "document.querySelector('#far > .banana-tr').textContent")), "scrolling translates newly visible paragraphs");

  await chrome.evaluate(page, "(() => { const p = document.createElement('p'); p.id = 'dyn'; p.textContent = 'This paragraph was added later by a script.'; document.getElementById('far').after(p); })()");
  await chrome.waitFor(page, "document.querySelector('#dyn > .banana-tr:not(.banana-loading)')", "dynamic content translation");
  assert(true, "content added later (SPA / infinite scroll) is picked up");

  const worker = await chrome.serviceWorker();
  await chrome.evaluate(worker, `chrome.tabs.query({ url: "${origin}/*" }).then((tabs) => toggleTab(tabs[0]))`);
  await chrome.waitFor(page, "document.querySelectorAll('.banana-tr').length === 0", "translations removed");
  const leftovers = await chrome.evaluate(page, "document.querySelectorAll('[data-banana]').length");
  assert(leftovers === 0, "toolbar button toggles off: translations and markers removed, page restored");

  await chrome.evaluate(page, "window.scrollTo(0, 0)");
  assert((await chrome.evaluate(page, "document.querySelectorAll('.banana-fab').length")) === 1, "floating button is present on the page");
  const box = await chrome.evaluate(page, "(() => { const r = document.querySelector('.banana-fab').getBoundingClientRect(); return { x: r.x + 12, y: r.y + r.height / 2 }; })()");
  for (const type of ["mousePressed", "mouseReleased"]) {
    await chrome.send("Input.dispatchMouseEvent", { type, x: box.x, y: box.y, button: "left", clickCount: 1 }, page);
  }
  await chrome.waitFor(page, "document.querySelector('#p1 > .banana-tr:not(.banana-loading)')", "translation after clicking the floating button");
  assert(await chrome.evaluate(page, "document.querySelector('.banana-fab').classList.contains('banana-on') && !document.querySelector('.banana-fab .banana-tr')"), "one click on the floating button translates the page and highlights the button");
  for (const type of ["mousePressed", "mouseReleased"]) {
    await chrome.send("Input.dispatchMouseEvent", { type, x: box.x, y: box.y, button: "left", clickCount: 1 }, page);
  }
  await chrome.waitFor(page, "document.querySelectorAll('.banana-tr').length === 0", "restore after second click");
  assert(await chrome.evaluate(page, "!document.querySelector('.banana-fab').classList.contains('banana-on')"), "second click restores the page");

  console.log("PDF: bilingual reader");
  await chrome.send("Page.enable", {}, page);
  const pdfTab = await chrome.send("Target.createTarget", { url: "about:blank" });
  const pdfPage = await chrome.attach(pdfTab.targetId);
  await chrome.evaluate(worker, `chrome.tabs.query({ url: "about:blank" }).then(() => chrome.tabs.query({})).then((tabs) => toggleTab({ id: tabs[tabs.length - 1].id, url: "${origin}/paper.pdf" }))`);
  await chrome.waitFor(pdfPage, "location.href.startsWith('chrome-extension://') && location.pathname === '/pdf/viewer.html'", "PDF tab redirected to the extension reader");
  await chrome.waitFor(pdfPage, "document.querySelectorAll('.translation p').length > 0 && !document.querySelector('.translation p.loading')", "PDF paragraphs translated", 90000);
  const pdfState = await chrome.evaluate(pdfPage, `(() => ({
    pages: document.querySelectorAll('section.page').length,
    canvasWidth: document.querySelector('.sheet canvas').width,
    paragraphs: [...document.querySelectorAll('.translation p')].map((p) => ({ text: p.textContent, cls: p.className })),
    scripts: [...document.scripts].map((s) => s.src.replace(location.origin, '')),
  }))()`);
  console.log("   ", JSON.stringify(pdfState));
  assert(pdfState.pages === 1 && pdfState.canvasWidth > 300, "pdf.js rendered the page on the left");
  assert(pdfState.paragraphs.length === 2, "text layer merged into paragraphs (title + body), not one per line");
  assert(pdfState.paragraphs.every((p) => p.cls === "" && hasCJK(p.text)), "each paragraph has its translation in the side column");
  const pageScripts = await chrome.evaluate(page, "performance.getEntriesByType('resource').some((e) => e.name.includes('pdf'))");
  assert(pageScripts === false, "pdf.js is not loaded on ordinary web pages");

  await chrome.evaluate(pdfPage, "document.getElementById('toggle').click()");
  assert(await chrome.evaluate(pdfPage, "document.body.classList.contains('hide-translation')"), "reader can hide the translation column");
  console.log("\nChrome extension E2E OK");
} catch (error) {
  failed = true;
  console.error("\n" + (error?.stack || error));
} finally {
  proc.kill();
  server.close();
  await sleep(300);
  fs.rmSync(work, { recursive: true, force: true });
}
process.exit(failed ? 1 : 0);
