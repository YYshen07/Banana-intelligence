// Shared text heuristics for the content script. No dependencies.
(() => {
  const HAN = /[\u3400-\u4dbf\u4e00-\u9fff]/g;
  const KANA = /[\u3040-\u30ff]/g;
  const HANGUL = /[\uac00-\ud7af]/g;
  const LETTER = /\p{L}/gu;
  const count = (text, re) => (text.match(re) || []).length;

  function stats(text) {
    return { han: count(text, HAN), kana: count(text, KANA), hangul: count(text, HANGUL), letters: count(text, LETTER) };
  }

  // Mostly Han characters and not Japanese / Korean.
  function isChinese(text) {
    const s = stats(text);
    return s.letters > 0 && s.han * 2 >= s.letters && (s.kana + s.hangul) * 10 < s.han;
  }

  // Fixed rule (same as the app): Chinese source -> English, anything else -> Simplified Chinese.
  function targetFor(sample) {
    return isChinese(sample) ? "en" : "zh-Hans";
  }

  // Worth translating: enough letters, and not already in the target language.
  function shouldTranslate(text, target) {
    const s = stats(text);
    const cjk = s.han + s.kana + s.hangul;
    if (cjk > 0 ? s.letters < 2 : s.letters < 3) return false;
    return target === "en" ? isChinese(text) : !isChinese(text);
  }

  // Prose, not UI chrome: skips labels, badges, identifiers, e-mail addresses, dates and other short fragments.
  // level: "heading" (one real word is enough), "text" (paragraph-like tags), "strict" (anything else: links, cells, bare divs),
  // "chrome" (navigation, sidebars, footers: full sentences only).
  const MIN_WORDS = { heading: 1, text: 2, strict: 4, chrome: 8 };
  const MIN_CJK = { heading: 2, text: 4, strict: 6, chrome: 12 };
  function isProse(text, level = "strict") {
    const s = stats(text);
    const dense = text.replace(/\s/g, "").length;
    if (!dense || s.letters * 2 < dense) return false;
    const cjk = s.han + s.kana + s.hangul;
    if (cjk * 2 >= s.letters) return cjk >= MIN_CJK[level];
    const words = text.split(" ").filter((token) => /^[("“]?[\p{L}'’-]{2,}[.,:;!?)"”]*$/u.test(token));
    if (level === "heading" && words.length === 1) return s.letters >= 4 && words[0].length === text.length;
    return words.length >= MIN_WORDS[level];
  }

  const normalize = (text) => text.replace(/\s+/g, " ").trim();

  // Greedy packing: batches of at most `budget` characters / `maxItems` segments.
  function pack(items, budget, maxItems, lengthOf) {
    const batches = [];
    let current = [];
    let size = 0;
    for (const item of items) {
      const length = lengthOf(item);
      if (current.length && (size + length > budget || current.length >= maxItems)) {
        batches.push(current);
        current = [];
        size = 0;
      }
      current.push(item);
      size += length;
    }
    if (current.length) batches.push(current);
    return batches;
  }

  globalThis.BananaLang = { stats, isChinese, targetFor, shouldTranslate, isProse, normalize, pack };
})();
