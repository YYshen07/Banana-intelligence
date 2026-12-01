// Rebuilds paragraphs from pdf.js text items (stream order, so multi-column pages stay in reading order).
(() => {
  const CJK = /[\u2e80-\u9fff\uac00-\ud7af\uf900-\ufaff\uff00-\uffef]/;
  const SENTENCE_END = /[.!?。！？:：;；…"”')）\]]\s*$/;
  const LIST_ITEM = /^\s*([•·▪◦■□\-–—*]|\(?\d{1,3}[.)]|\[\d{1,3}\]|[a-zA-Z][.)])\s/;

  function join(head, tail) {
    if (!head) return tail;
    const last = head[head.length - 1];
    const first = tail[0];
    // "trans-" + "lation" -> "translation"
    if (last === "-" && /\p{L}/u.test(head[head.length - 2] || "") && /\p{Ll}/u.test(first)) return head.slice(0, -1) + tail;
    if (CJK.test(last) || CJK.test(first) || last === " ") return head + tail;
    return head + " " + tail;
  }

  // Groups items into visual lines.
  function lines(items) {
    const result = [];
    let line = null;
    for (const item of items) {
      const text = item.str || "";
      if (!text.trim()) continue;
      const x = item.transform[4];
      const y = item.transform[5];
      const height = item.height || Math.abs(item.transform[3]) || 10;
      const sameLine =
        line && Math.abs(y - line.y) <= Math.max(height, line.height) * 0.5 && x >= line.right - Math.max(height, line.height) * 2;
      if (sameLine) {
        const gap = x - line.right;
        const needsSpace = gap > line.height * 0.18 && !line.text.endsWith(" ") && !text.startsWith(" ") && !(CJK.test(line.text.slice(-1)) && CJK.test(text[0]));
        line.text += (needsSpace ? " " : "") + text;
        line.right = Math.max(line.right, x + (item.width || 0));
        line.height = Math.max(line.height, height);
      } else {
        line = { text, left: x, right: x + (item.width || 0), y, height };
        result.push(line);
      }
    }
    for (const entry of result) entry.text = entry.text.replace(/\s+/g, " ").trim();
    return result.filter((entry) => entry.text);
  }

  function startsNewParagraph(paragraph, previous, next) {
    const height = Math.max(previous.height, next.height);
    const drop = previous.y - next.y;
    if (drop < -height * 0.5) return true; // jumped up: new column or block
    if (drop > height * 1.9) return true; // blank space between blocks
    if (Math.abs(previous.height - next.height) > height * 0.15) return true; // heading / caption
    if (LIST_ITEM.test(next.text)) return true;
    const ended = SENTENCE_END.test(previous.text);
    if (ended && previous.right < paragraph.right - height * 2) return true; // short last line
    if (ended && next.left > paragraph.left + height * 0.8) return true; // first-line indent
    return false;
  }

  function paragraphs(items) {
    const result = [];
    let paragraph = null;
    let previous = null;
    for (const line of lines(items)) {
      if (!paragraph || startsNewParagraph(paragraph, previous, line)) {
        paragraph = { text: line.text, left: line.left, right: line.right };
        result.push(paragraph);
      } else {
        paragraph.text = join(paragraph.text, line.text);
        paragraph.left = Math.min(paragraph.left, line.left);
        paragraph.right = Math.max(paragraph.right, line.right);
      }
      previous = line;
    }
    return result.map((entry) => entry.text);
  }

  globalThis.BananaPDF = { paragraphs, lines, join };
})();
