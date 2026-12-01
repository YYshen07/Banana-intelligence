// Run with: node --test WebExtension/tests
const test = require("node:test");
const assert = require("node:assert/strict");
require("../lang.js");
const { isChinese, targetFor, shouldTranslate, normalize, pack } = globalThis.BananaLang;

test("target rule mirrors the app: Chinese -> English, everything else -> Simplified Chinese", () => {
  assert.equal(targetFor("今天天气真好，我们去公园散步。"), "en");
  assert.equal(targetFor("The quick brown fox jumps over the lazy dog."), "zh-Hans");
  assert.equal(targetFor("今日はとても良い天気ですね。散歩に行きましょう。"), "zh-Hans");
  assert.equal(targetFor("오늘 날씨가 정말 좋네요."), "zh-Hans");
  assert.equal(targetFor(""), "zh-Hans");
});

test("isChinese ignores a few Latin words and rejects Japanese", () => {
  assert.equal(isChinese("使用 MLX 框架在本地运行模型"), true);
  assert.equal(isChinese("MLX runs models locally 本地"), false);
  assert.equal(isChinese("これは日本語の文章です"), false);
});

test("paragraphs already in the target language are skipped", () => {
  assert.equal(shouldTranslate("This is an English paragraph.", "zh-Hans"), true);
  assert.equal(shouldTranslate("这一段已经是中文了。", "zh-Hans"), false);
  assert.equal(shouldTranslate("这一段需要翻译成英文。", "en"), true);
  assert.equal(shouldTranslate("Already English here.", "en"), false);
});

test("too-short or letterless text is skipped", () => {
  assert.equal(shouldTranslate("42", "zh-Hans"), false);
  assert.equal(shouldTranslate("→ 3.14 %", "zh-Hans"), false);
  assert.equal(shouldTranslate("OK", "zh-Hans"), false);
  assert.equal(shouldTranslate("Yes", "zh-Hans"), true);
  assert.equal(shouldTranslate("好", "en"), false);
  assert.equal(shouldTranslate("你好", "en"), true);
});

test("normalize collapses whitespace", () => {
  assert.equal(normalize("  a \n\t b   c "), "a b c");
});

test("pack respects the character budget and item cap, keeps order, never drops", () => {
  const items = ["a".repeat(900), "b".repeat(900), "c".repeat(900), "d".repeat(2500), "e"];
  const batches = pack(items, 2000, 40, (s) => s.length);
  assert.deepEqual(batches.map((b) => b.map((s) => s[0])), [["a", "b"], ["c"], ["d"], ["e"]]);
  assert.deepEqual(batches.flat(), items);
  assert.deepEqual(pack(["1", "2", "3", "4", "5"], 2000, 2, (s) => s.length).map((b) => b.length), [2, 2, 1]);
  assert.deepEqual(pack([], 2000, 40, (s) => s.length), []);
});
