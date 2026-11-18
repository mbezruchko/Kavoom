import { test } from "node:test";
import assert from "node:assert/strict";
import { harness, flush } from "./harness.mjs";

const DOCUMENT = {
  nodeId: 1, nodeType: 9, nodeName: "#document", localName: "", nodeValue: "", childNodeCount: 2, frameId: "0.1",
  documentURL: "https://example.com/", baseURL: "https://example.com/",
  children: [
    { nodeId: 2, nodeType: 10, nodeName: "html", localName: "", nodeValue: "", publicId: "", systemId: "", frameId: "0.1" },
    { nodeId: 3, nodeType: 1, nodeName: "HTML", localName: "html", nodeValue: "", childNodeCount: 2, attributes: ["lang", "en"], frameId: "0.1" },
  ],
};

async function withDocument(options) {
  const h = harness(options);
  h.translator.attach("page-1");
  h.answerAllPage();
  const id = h.command("DOM.getDocument", {});
  h.answerPage("DOM.getDocument", { root: DOCUMENT });
  await flush();
  return { h, id };
}

test("the document comes in CDP's shape: backend ids, node names WebKit leaves empty, no frame ids on ordinary nodes", async () => {
  const { h, id } = await withDocument();
  const root = h.answerFor(id).result.root;
  assert.equal(root.backendNodeId, 1);
  assert.equal(root.frameId, undefined);
  assert.equal(root.children[1].attributes[1], "en");
  assert.equal(root.children[1].frameId, undefined);
  h.pageEvent("DOM.setChildNodes", { parentId: 3, nodes: [{ nodeId: 4, nodeType: 3, nodeName: "", localName: "", nodeValue: "hi", frameId: "0.1" }] });
  assert.equal(h.eventsNamed("DOM.setChildNodes")[0].params.nodes[0].nodeName, "#text");
});

test("a frame owner names the frame it holds", async () => {
  const { h } = await withDocument();
  h.pageEvent("DOM.childNodeInserted", { parentNodeId: 3, previousNodeId: 0, node: {
    nodeId: 9, nodeType: 1, nodeName: "IFRAME", localName: "iframe", nodeValue: "", frameId: "0.1",
    contentDocument: { nodeId: 10, nodeType: 9, nodeName: "#document", localName: "", nodeValue: "", frameId: "0.7", documentURL: "about:blank" },
  } });
  const node = h.eventsNamed("DOM.childNodeInserted")[0].params.node;
  assert.equal(node.frameId, "0.7");
  assert.equal(node.contentDocument.nodeId, 10);
});

test("DOM events wait for the frontend's document: WebKit's own interface may have asked for one before", () => {
  const h = harness();
  h.translator.attach("page-1");
  h.pageEvent("DOM.attributeModified", { nodeId: 3, name: "class", value: "x" });
  assert.equal(h.eventsNamed("DOM.attributeModified").length, 0);
});

test("mutations pass through once the frontend has the document", async () => {
  const { h } = await withDocument();
  h.pageEvent("DOM.attributeModified", { nodeId: 3, name: "class", value: "x" });
  h.pageEvent("DOM.childNodeRemoved", { parentNodeId: 1, nodeId: 2 });
  h.pageEvent("DOM.characterDataModified", { nodeId: 4, characterData: "new" });
  assert.deepEqual(h.eventsNamed("DOM.attributeModified")[0].params, { nodeId: 3, name: "class", value: "x" });
  assert.equal(h.eventsNamed("DOM.childNodeRemoved").length, 1);
  assert.equal(h.eventsNamed("DOM.characterDataModified").length, 1);
});

test("a process swap tells the frontend its document is gone", async () => {
  const { h } = await withDocument();
  h.targetEvent("Target.didCommitProvisionalTarget", { oldTargetId: "page-1", newTargetId: "page-2" });
  assert.equal(h.eventsNamed("DOM.documentUpdated").length, 1);
  h.pageEvent("DOM.attributeModified", { nodeId: 3, name: "class", value: "x" }, "page-2");
  assert.equal(h.eventsNamed("DOM.attributeModified").length, 0, "nothing until it asks again");
});

test("describeNode and pushNodesByBackendIdsToFrontend answer from the nodes the frontend was told about", async () => {
  const { h } = await withDocument();
  const described = h.command("DOM.describeNode", { backendNodeId: 3 });
  const pushed = h.command("DOM.pushNodesByBackendIdsToFrontend", { backendNodeIds: [3, 99] });
  await flush();
  assert.equal(h.answerFor(described).result.node.localName, "html");
  assert.equal(h.answerFor(described).result.node.children, undefined);
  assert.deepEqual(h.answerFor(pushed).result.nodeIds, [3, 0]);
});

test("a command naming its node by object goes through DOM.requestNode", async () => {
  const { h } = await withDocument();
  const id = h.command("DOM.getOuterHTML", { objectId: "obj-1" });
  h.answerPage("DOM.requestNode", { nodeId: 3 });
  await flush();
  assert.deepEqual(h.answerPage("DOM.getOuterHTML", { outerHTML: "<html></html>" }).params, { nodeId: 3 });
  await flush();
  assert.equal(h.answerFor(id).result.outerHTML, "<html></html>");
});

test("highlighting goes to WebKit's DOM domain with the colors it knows", async () => {
  const { h } = await withDocument();
  h.command("Overlay.highlightNode", { backendNodeId: 3, highlightConfig: { showInfo: true, contentColor: { r: 1, g: 2, b: 3, a: 0.5 }, gridHighlightConfig: {} } });
  const sent = h.pageCommands().find((command) => command.inner.method === "DOM.highlightNode").inner.params;
  assert.deepEqual(sent, { highlightConfig: { showInfo: true, contentColor: { r: 1, g: 2, b: 3, a: 0.5 } }, nodeId: 3 });
});

test("a node picked with the element picker is revealed as the picker's", async () => {
  const { h } = await withDocument();
  h.command("Overlay.setInspectMode", { mode: "searchForNode", highlightConfig: {} });
  assert.equal(h.pageCommands().find((command) => command.inner.method === "DOM.setInspectModeEnabled").inner.params.enabled, true);
  h.pageEvent("Inspector.inspect", { object: { type: "object", subtype: "node", objectId: "obj-9", className: "HTMLAnchorElement" }, hints: {} });
  h.answerPage("DOM.requestNode", { nodeId: 7 });
  await flush();
  assert.deepEqual(h.eventsNamed("Overlay.inspectNodeRequested")[0].params, { backendNodeId: 7 });
  assert.equal(h.eventsNamed("Runtime.inspectRequested").length, 0);
});

test("inspect() from the console, with no picker on, is the console's", async () => {
  const { h } = await withDocument();
  h.command("Runtime.enable");
  h.pageEvent("Inspector.inspect", { object: { type: "object", subtype: "node", objectId: "obj-9" }, hints: {} });
  assert.equal(h.eventsNamed("Runtime.inspectRequested").length, 1);
  assert.equal(h.eventsNamed("Overlay.inspectNodeRequested").length, 0);
});

test("with the DOM flag off, DOM and highlighting are unknown", () => {
  const h = harness({ domains: { dom: false } });
  h.translator.attach("page-1");
  assert.equal(h.answerFor(h.command("DOM.getDocument")).error.code, -32601);
  assert.equal(h.answerFor(h.command("Overlay.highlightNode", { nodeId: 3, highlightConfig: {} })).error.code, -32601);
});
