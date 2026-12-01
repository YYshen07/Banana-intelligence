const test = require("node:test");
const assert = require("node:assert/strict");
require("../pdf/paragraphs.js");
const { paragraphs, join } = globalThis.BananaPDF;

// pdf.js text item: origin bottom-left, y grows upward.
const item = (str, x, y, height = 10, width = str.length * 5) => ({ str, transform: [height, 0, 0, height, x, y], width, height });

test("wrapped lines merge into one paragraph", () => {
  const items = [
    item("Joint genotyping improves the sensitivity", 50, 700),
    item("of variant calling across many samples", 50, 688),
    item("in large cohorts.", 50, 676),
  ];
  assert.deepEqual(paragraphs(items), ["Joint genotyping improves the sensitivity of variant calling across many samples in large cohorts."]);
});

test("fragments on one baseline form a single line with sensible spacing", () => {
  const items = [item("Hello", 50, 700, 10, 25), item("world", 78, 700, 10, 25), item("!", 103, 700, 10, 3)];
  assert.deepEqual(paragraphs(items), ["Hello world!"]);
});

test("blank space, size changes and list items start new paragraphs", () => {
  const items = [
    item("1 Introduction", 50, 740, 16),
    item("Large language models are widely used", 50, 715),
    item("for machine translation.", 50, 703),
    item("We study three questions:", 50, 670),
    item("• How fast is it?", 60, 658),
    item("• How good is it?", 60, 646),
  ];
  assert.deepEqual(paragraphs(items), [
    "1 Introduction",
    "Large language models are widely used for machine translation.",
    "We study three questions:",
    "• How fast is it?",
    "• How good is it?",
  ]);
});

test("a short last line followed by an indented line splits paragraphs", () => {
  const items = [
    item("This paragraph has a full-width first line here", 50, 700, 10, 300),
    item("and ends early.", 50, 688, 10, 80),
    item("A new paragraph starts with an indent and goes", 62, 676, 10, 288),
    item("on to the next line.", 50, 664, 10, 100),
  ];
  assert.deepEqual(paragraphs(items), [
    "This paragraph has a full-width first line here and ends early.",
    "A new paragraph starts with an indent and goes on to the next line.",
  ]);
});

test("two columns stay in stream order", () => {
  const items = [
    item("Left column line one", 50, 700),
    item("continues here.", 50, 688),
    item("Right column starts", 320, 700),
    item("and continues.", 320, 688),
  ];
  assert.deepEqual(paragraphs(items), ["Left column line one continues here.", "Right column starts and continues."]);
});

test("hyphenation and CJK joins", () => {
  assert.equal(join("the model is trans-", "lating text"), "the model is translating text");
  assert.equal(join("state-of-the-", "Art"), "state-of-the- Art");
  assert.equal(join("机器学习正在改变", "世界。"), "机器学习正在改变世界。");
  const items = [item("机器学习正在改变我们", 50, 700), item("理解世界的方式。", 50, 688)];
  assert.deepEqual(paragraphs(items), ["机器学习正在改变我们理解世界的方式。"]);
});

test("whitespace-only items and empty pages", () => {
  assert.deepEqual(paragraphs([item(" ", 50, 700), item("", 60, 700)]), []);
  assert.deepEqual(paragraphs([]), []);
});
