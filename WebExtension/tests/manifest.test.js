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

test("scripts injected into web pages stay under 24 KB", () => {
  const injected = chrome.content_scripts.flatMap((entry) => [...entry.js, ...entry.css]);
  const bytes = injected.reduce((sum, file) => sum + fs.statSync(path.join(root, file)).size, 0);
  assert.ok(bytes < 24 * 1024, `injected size is ${bytes} bytes`);
});

test("no third-party or remote code", () => {
  for (const file of ["background.js", "content.js", "lang.js"]) {
    const source = fs.readFileSync(path.join(root, file), "utf8");
    assert.ok(!/(?:import\s[^"']*|require\()["']/.test(source), `${file} imports a module`);
    assert.ok(!/https?:\/\/(?!www\.w3\.org)[^"'\s]+\.(js|mjs)/.test(source), `${file} loads remote code`);
  }
});

test("packaged scripts are ASCII-only and still parse (Safari reads them with a legacy encoding)", () => {
  const { execFileSync } = require("node:child_process");
  const os = require("node:os");
  const out = fs.mkdtempSync(path.join(os.tmpdir(), "banana-pkg-"));
  try {
    execFileSync(path.join(root, "../scripts/package-extension.sh"), ["safari", out]);
    for (const file of ["background.js", "content.js", "lang.js"]) {
      const packaged = fs.readFileSync(path.join(out, file));
      assert.ok(packaged.every((byte) => byte < 0x80), `${file} contains non-ASCII bytes`);
      const source = fs.readFileSync(path.join(root, file), "utf8");
      assert.notEqual(packaged.toString("latin1"), source, `${file} should have had characters to escape`);
      new Function(packaged.toString("latin1"));
    }
  } finally {
    fs.rmSync(out, { recursive: true, force: true });
  }
});
