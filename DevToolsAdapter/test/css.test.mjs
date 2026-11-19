import { test } from "node:test";
import assert from "node:assert/strict";
import { harness, flush } from "./harness.mjs";

const range = (startLine, startColumn, endLine, endColumn) => ({ startLine, startColumn, endLine, endColumn });

const RULE = {
  ruleId: { styleSheetId: "7", ordinal: 3 },
  selectorList: { selectors: [{ text: ".card", specificity: [0, 1, 0] }, { text: "#a", specificity: [1, 0, 0] }], text: ".card, #a", range: range(4, 0, 4, 9) },
  origin: "author",
  style: {
    styleId: { styleSheetId: "7", ordinal: 3 },
    cssProperties: [
      { name: "color", value: "red", priority: "important", text: "color: red !important;", parsedOk: true, status: "active", range: range(4, 12, 4, 34) },
      { name: "margin", value: "0", text: "/* margin: 0; */", parsedOk: true, status: "disabled", range: range(4, 35, 4, 51) },
      { name: "margin-top", value: "0px", status: "style" },
    ],
    shorthandEntries: [],
    cssText: " color: red !important; /* margin: 0; */ ",
    range: range(4, 11, 4, 52),
  },
  groupings: [
    { type: "media-rule", text: "(min-width: 400px)", sourceURL: "https://example.com/site.css", ruleId: { styleSheetId: "7", ordinal: 2 }, range: range(3, 7, 3, 25) },
    { type: "style-rule", text: ".outer" },
    { type: "layer-rule", text: "base", range: range(1, 7, 1, 11), ruleId: { styleSheetId: "7", ordinal: 1 } },
  ],
};

async function withCSS() {
  const h = harness();
  h.translator.attach("page-1");
  h.answerAllPage();
  h.command("CSS.enable");
  h.answerPage("CSS.enable", {});
  await flush();
  h.answerPage("CSS.getAllStyleSheets", { headers: [{ styleSheetId: "7", frameId: "0.1", sourceURL: "https://example.com/site.css", origin: "author", title: "", disabled: false, isInline: false, startLine: 0, startColumn: 0 }] });
  await flush();
  return h;
}

async function matched(h, rules = [{ rule: RULE, matchingSelectors: [0] }]) {
  const id = h.command("CSS.getMatchedStylesForNode", { nodeId: 5 });
  h.answerPage("CSS.getMatchedStylesForNode", { matchedCSSRules: rules, pseudoElements: [{ pseudoId: "-webkit-scrollbar", matches: [] }], inherited: [] });
  h.answerPage("CSS.getInlineStylesForNode", { inlineStyle: { styleId: { styleSheetId: "9", ordinal: 0 }, cssProperties: [{ name: "width", value: "200px", text: "width: 200px", range: range(0, 0, 0, 12) }], shorthandEntries: [], range: range(0, 0, 0, 12) } });
  await flush();
  return h.answerFor(id).result;
}

test("enabling CSS tells the frontend about the style sheets already there, once each", async () => {
  const h = await withCSS();
  h.pageEvent("CSS.styleSheetAdded", { header: { styleSheetId: "7", frameId: "0.1", sourceURL: "https://example.com/site.css", origin: "author" } });
  const added = h.eventsNamed("CSS.styleSheetAdded");
  assert.equal(added.length, 1);
  assert.equal(added[0].params.header.origin, "regular");
  assert.equal(added[0].params.header.isMutable, false);
});

test("a matched rule comes in CDP's shape, with its at-rules in order and their types", async () => {
  const h = await withCSS();
  const result = await matched(h);
  const rule = result.matchedCSSRules[0].rule;
  assert.equal(rule.origin, "regular");
  assert.equal(rule.styleSheetId, "7");
  assert.deepEqual(rule.selectorList.selectors[1].specificity, { a: 1, b: 0, c: 0 });
  assert.deepEqual(rule.selectorList.selectors[0].range, range(4, 0, 4, 9));
  assert.deepEqual(rule.ruleTypes, ["MediaRule", "StyleRule", "LayerRule"]);
  assert.deepEqual(rule.media, [{ text: "(min-width: 400px)", range: range(3, 7, 3, 25), styleSheetId: "7", source: "mediaRule", sourceURL: "https://example.com/site.css" }]);
  assert.deepEqual(rule.nestingSelectors, [".outer"]);
  assert.equal(rule.layers[0].text, "base");
  const [color, margin, longhand] = rule.style.cssProperties;
  assert.equal(color.important, true);
  assert.equal(margin.disabled, true);
  assert.equal(longhand.range, undefined);
  assert.equal(result.inlineStyle.cssProperties[0].name, "width");
  assert.equal(result.pseudoElements[0].pseudoType, "scrollbar");
});

test("editing a style finds WebKit's style id by the range it was reported with", async () => {
  const h = await withCSS();
  await matched(h);
  const id = h.command("CSS.setStyleTexts", { edits: [{ styleSheetId: "7", range: range(4, 11, 4, 52), text: " color: blue; " }] });
  await flush();
  const sent = h.answerPage("CSS.setStyleText", { style: { styleId: { styleSheetId: "7", ordinal: 3 }, cssProperties: [{ name: "color", value: "blue" }], shorthandEntries: [], range: range(4, 11, 4, 25) } });
  assert.deepEqual(sent.params, { styleId: { styleSheetId: "7", ordinal: 3 }, text: " color: blue; " });
  await flush();
  assert.equal(h.answerFor(id).result.styles[0].cssProperties[0].value, "blue");
});

test("a style whose range moved since is looked for again in its sheet", async () => {
  const h = await withCSS();
  await matched(h);
  const id = h.command("CSS.setStyleTexts", { edits: [{ styleSheetId: "7", range: range(6, 11, 6, 40), text: "color: green;" }] });
  await flush();
  h.answerPage("CSS.getStyleSheet", { styleSheet: { styleSheetId: "7", rules: [{ ...RULE, ruleId: { styleSheetId: "7", ordinal: 5 }, style: { ...RULE.style, styleId: { styleSheetId: "7", ordinal: 5 }, range: range(6, 11, 6, 40) } }] } });
  await flush();
  const sent = h.answerPage("CSS.setStyleText", { style: { cssProperties: [], shorthandEntries: [] } });
  assert.deepEqual(sent.params.styleId, { styleSheetId: "7", ordinal: 5 });
  await flush();
  assert.ok(h.answerFor(id).result.styles);
});

test("an inline style is its sheet's only style", async () => {
  const h = await withCSS();
  h.command("CSS.setStyleTexts", { edits: [{ styleSheetId: "9", range: range(0, 0, 0, 30), text: "width: 260px;" }] });
  await flush();
  h.answerPage("CSS.getStyleSheet", { styleSheet: { styleSheetId: "9", rules: [] } });
  await flush();
  assert.deepEqual(h.answerPage("CSS.setStyleText", { style: { cssProperties: [], shorthandEntries: [] } }).params.styleId, { styleSheetId: "9", ordinal: 0 });
});

test("a selector edit finds the rule by its selector range", async () => {
  const h = await withCSS();
  await matched(h);
  const id = h.command("CSS.setRuleSelector", { styleSheetId: "7", range: range(4, 0, 4, 9), selector: ".card.big" });
  await flush();
  const sent = h.answerPage("CSS.setRuleSelector", { rule: { ...RULE, selectorList: { selectors: [{ text: ".card.big", specificity: [0, 2, 0] }], text: ".card.big", range: range(4, 0, 4, 9) } } });
  assert.deepEqual(sent.params, { ruleId: { styleSheetId: "7", ordinal: 3 }, selector: ".card.big" });
  await flush();
  assert.equal(h.answerFor(id).result.selectorList.text, ".card.big");
});

test("a media query edit goes to WebKit's grouping header", async () => {
  const h = await withCSS();
  await matched(h);
  const id = h.command("CSS.setMediaText", { styleSheetId: "7", range: range(3, 7, 3, 25), text: "(min-width: 300px)" });
  await flush();
  const sent = h.answerPage("CSS.setGroupingHeaderText", { grouping: { type: "media-rule", text: "(min-width: 300px)", ruleId: { styleSheetId: "7", ordinal: 2 }, range: range(3, 7, 3, 25) } });
  assert.deepEqual(sent.params, { ruleId: { styleSheetId: "7", ordinal: 2 }, headerText: "(min-width: 300px)" });
  await flush();
  assert.equal(h.answerFor(id).result.media.text, "(min-width: 300px)");
});

test("a new rule with declarations is added, then given them", async () => {
  const h = await withCSS();
  const id = h.command("CSS.addRule", { styleSheetId: "8", ruleText: "#target { text-transform: uppercase; }", location: range(0, 0, 0, 0) });
  assert.deepEqual(h.answerPage("CSS.addRule", { rule: { ...RULE, origin: "inspector", ruleId: { styleSheetId: "8", ordinal: 0 }, style: { styleId: { styleSheetId: "8", ordinal: 0 }, cssProperties: [], shorthandEntries: [] } } }).params,
    { styleSheetId: "8", selector: "#target" });
  await flush();
  assert.equal(h.answerPage("CSS.setStyleText", { style: { cssProperties: [{ name: "text-transform", value: "uppercase" }], shorthandEntries: [] } }).params.text, "text-transform: uppercase;");
  await flush();
  assert.equal(h.answerFor(id).result.rule.origin, "inspector");
});

test("forced pseudo-classes are the ones WebKit can force", async () => {
  const h = await withCSS();
  h.command("CSS.forcePseudoState", { nodeId: 5, forcedPseudoClasses: ["hover", "focus-visible", "target-current"] });
  await flush();
  assert.deepEqual(h.pageCommands().at(-1).inner.params, { nodeId: 5, forcedPseudoClasses: ["hover", "focus-visible"] });
});

test("a process swap brings the new page's style sheets", async () => {
  const h = await withCSS();
  h.targetEvent("Target.didCommitProvisionalTarget", { oldTargetId: "page-1", newTargetId: "page-2" });
  assert.ok(h.pageCommands("page-2").some((command) => command.inner.method === "CSS.getAllStyleSheets"));
});

test("computed style updates name the nodes whose attributes or inline style changed", async () => {
  const h = await withCSS();
  h.command("CSS.trackComputedStyleUpdates", { propertiesToTrack: [{ name: "display", value: "grid" }] });
  h.pageEvent("DOM.attributeModified", { nodeId: 12, name: "class", value: "grid" });
  h.pageEvent("DOM.inlineStyleInvalidated", { nodeIds: [13] });
  const id = h.command("CSS.takeComputedStyleUpdates");
  await flush();
  assert.deepEqual(h.answerFor(id).result.nodeIds, [12, 13]);
  const again = h.command("CSS.takeComputedStyleUpdates");
  await flush();
  assert.deepEqual(h.answerFor(again).result.nodeIds, []);
});

test("grid overlays the frontend no longer lists are hidden", async () => {
  const h = await withCSS();
  h.command("Overlay.setShowGridOverlays", { gridNodeHighlightConfigs: [{ nodeId: 4, gridHighlightConfig: { gridBorderColor: { r: 1, g: 2, b: 3, a: 1 }, showLineNames: true } }] });
  const shown = h.pageCommands().find((command) => command.inner.method === "DOM.showGridOverlay").inner.params;
  assert.equal(shown.nodeId, 4);
  assert.deepEqual(shown.gridOverlayConfig.gridColor, { r: 1, g: 2, b: 3, a: 1 });
  h.command("Overlay.setShowGridOverlays", { gridNodeHighlightConfigs: [] });
  assert.deepEqual(h.pageCommands().at(-1).inner, { id: h.pageCommands().at(-1).inner.id, method: "DOM.hideGridOverlay", params: { nodeId: 4 } });
});

test("with the CSS flag off, CSS is unknown and overlays are answered as before", () => {
  const h = harness({ domains: { css: false } });
  h.translator.attach("page-1");
  assert.equal(h.answerFor(h.command("CSS.enable")).error.code, -32601);
  assert.deepEqual(h.answerFor(h.command("Overlay.setShowGridOverlays", { gridNodeHighlightConfigs: [] })).result, {});
});
