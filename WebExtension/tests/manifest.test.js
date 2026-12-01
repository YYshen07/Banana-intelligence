const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
const fs = require("node:fs");
const path = require("node:path");

const root = path.join(__dirname, "..");
const read = (name) => JSON.parse(fs.readFileSync(path.join(root, name), "utf8"));
const chrome = read("manifest.chrome.json");
const safari = read("manifest.safari.json");
const swift = fs.readFileSync(path.join(root, "../Packages/BananaCore/Sources/BananaCore/Bridge/ChromeHostManifest.swift"), "utf8");

test("the Chrome extension ID derived from `key` matches the ID the native host allows", () => {
  const digest = crypto.createHash("sha256").update(Buffer.from(chrome.key, "base64")).digest("hex").slice(0, 32);
  const id = [...digest].map((c) => String.fromCharCode(97 + parseInt(c, 16))).join("");
  assert.equal(swift.match(/extensionID = "([a-p]{32})"/)[1], id);
});

test("the native host name is the same on both sides", () => {
  const host = swift.match(/hostName = "([^"]+)"/)[1];
  assert.ok(fs.readFileSync(path.join(root, "background.js"), "utf8").includes(`const HOST = "${host}"`));
});

test("both browsers ship the same content scripts and permissions", () => {
  assert.deepEqual(chrome.content_scripts, safari.content_scripts);
  assert.deepEqual(chrome.permissions, safari.permissions);
  assert.equal(chrome.version, safari.version);
  assert.equal(chrome.manifest_version, 3);
  assert.equal(safari.manifest_version, 3);
});

test("every file referenced by the manifests exists", () => {
  for (const manifest of [chrome, safari]) {
    const files = [
      ...manifest.content_scripts.flatMap((entry) => [...entry.js, ...entry.css]),
      ...Object.values(manifest.icons),
      ...Object.values(manifest.action.default_icon),
      manifest.background.service_worker ?? manifest.background.scripts[0],
    ];
    for (const file of files) assert.ok(fs.existsSync(path.join(root, file)), `${file} is missing`);
  }
});

test("scripts injected into web pages stay under 20 KB and pdf.js is never injected", () => {
  const injected = chrome.content_scripts.flatMap((entry) => [...entry.js, ...entry.css]);
  const bytes = injected.reduce((sum, file) => sum + fs.statSync(path.join(root, file)).size, 0);
  assert.ok(bytes < 20 * 1024, `injected size is ${bytes} bytes`);
  assert.ok(!injected.some((file) => file.includes("pdf")));
});

test("no third-party code outside the vendored pdf.js directory", () => {
  for (const file of ["background.js", "content.js", "lang.js", "pdf/viewer.js", "pdf/paragraphs.js"]) {
    const source = fs.readFileSync(path.join(root, file), "utf8");
    const imports = [...source.matchAll(/(?:import\s[^"']*|require\()["']([^"']+)["']/g)].map((m) => m[1]);
    for (const spec of imports) assert.ok(spec.startsWith("./pdfjs/"), `${file} imports ${spec}`);
    assert.ok(!/https?:\/\/(?!www\.w3\.org)[^"'\s]+\.(js|mjs)/.test(source), `${file} loads remote code`);
  }
});
