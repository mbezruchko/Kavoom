import { test } from "node:test";
import assert from "node:assert/strict";
import { harness, flush } from "./harness.mjs";

test("a method nobody handles is answered as Chrome answers one it doesn't know", () => {
  const h = harness();
  const id = h.command("Storage.getUsageAndQuota", {});
  assert.deepEqual(h.answerFor(id).error, { code: -32601, message: "'Storage.getUsageAndQuota' wasn't found" });
});

test("a domain whose flag is off is unknown, even for methods the translator has", () => {
  const h = harness({ domains: { runtime: false } });
  h.translator.attach("page-1");
  const id = h.command("Runtime.enable");
  assert.equal(h.answerFor(id).error.code, -32601);
});

test("startup calls the MVP doesn't do yet are answered here, with nothing sent to WebKit", () => {
  const h = harness();
  const before = h.toBackend.length;
  const id = h.command("Target.setAutoAttach", { autoAttach: true, flatten: true, waitForDebuggerOnStart: true });
  const script = h.command("Page.addScriptToEvaluateOnNewDocument", { source: "1" });
  assert.deepEqual(h.answerFor(id).result, {});
  assert.deepEqual(h.answerFor(script).result, { identifier: "mn-1" });
  assert.equal(h.toBackend.length, before);
});

test("commands in a child session aren't supported yet", () => {
  const h = harness();
  const id = h.command("Runtime.enable", {}, { sessionId: "child" });
  const answer = h.answerFor(id);
  assert.equal(answer.error.code, -32601);
  assert.equal(answer.sessionId, "child");
});

test("attaching has new targets wait to be set up, and turns off every domain WebKit's own interface turned on", () => {
  const h = harness();
  h.translator.attach("page-7");
  assert.deepEqual(h.toBackend[0], { id: 1, method: "Target.setPauseOnStart", params: { pauseOnStart: true } });
  const disabled = h.pageCommands("page-7").map((command) => command.inner.method);
  assert.ok(disabled.includes("Runtime.disable"));
  assert.ok(disabled.includes("Console.disable"));
  assert.ok(disabled.includes("Page.disable"));
  assert.ok(!disabled.some((method) => method.endsWith(".enable")));
});

test("a page command goes to WebKit's page target and its answer comes back to the frontend", async () => {
  const h = harness();
  h.translator.attach("page-7");
  const id = h.command("Page.enable");
  h.answerPage("Page.enable", {});
  await flush();
  assert.deepEqual(h.answerFor(id), { id, result: {} });
});

test("a WebKit error on the inner command reaches the frontend", async () => {
  const h = harness();
  h.translator.attach("page-7");
  const id = h.command("Page.reload", { ignoreCache: true });
  h.answerPage("Page.reload", null, { error: { code: -32000, message: "Nope" } });
  await flush();
  assert.deepEqual(h.answerFor(id).error, { code: -32000, message: "Nope" });
});

test("a process swap moves the page to the new target, and turns its domains on first", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.command("Page.enable");
  h.answerPage("Page.enable", {});
  h.command("Runtime.enable");
  h.answerAllPage();
  await flush();

  h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "page-9", type: "page", isProvisional: true } });
  const enabledOnNew = h.pageCommands("page-9").map((command) => command.inner.method);
  assert.deepEqual(enabledOnNew.sort(), ["Console.enable", "Page.enable", "Runtime.enable"]);

  h.targetEvent("Target.didCommitProvisionalTarget", { oldTargetId: "page-7", newTargetId: "page-9" });
  assert.equal(h.translator.pageTarget, "page-9");
  assert.equal(h.eventsNamed("Runtime.executionContextsCleared").length, 1);

  h.command("Page.reload", {});
  assert.equal(h.pageCommands().at(-1).target, "page-9");
});

test("a paused target is resumed", () => {
  const h = harness();
  h.translator.attach("page-7");
  h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "page-9", type: "page", isProvisional: true, isPaused: true } });
  assert.ok(h.toBackend.some((message) => message.method === "Target.resume" && message.params.targetId === "page-9"));
});

test("events from a target that isn't the page are ignored", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.command("Page.enable");
  h.answerPage("Page.enable", {});
  await flush();
  h.pageEvent("Page.loadEventFired", { timestamp: 1 }, "page-3");
  assert.equal(h.eventsNamed("Page.loadEventFired").length, 0);
  h.pageEvent("Page.loadEventFired", { timestamp: 2 });
  assert.equal(h.eventsNamed("Page.loadEventFired").length, 1);
});

test("the resource tree comes back in CDP's shape", async () => {
  const h = harness();
  h.translator.attach("page-7");
  const id = h.command("Page.getResourceTree");
  h.answerPage("Page.getResourceTree", { frameTree: {
    frame: { id: "0.1", loaderId: "0.5", url: "https://example.com/", securityOrigin: "https://example.com", mimeType: "text/html" },
    resources: [{ url: "https://example.com/a.css", type: "StyleSheet", mimeType: "text/css" }],
    childFrames: [{ frame: { id: "0.2", parentId: "0.1", loaderId: "0.6", url: "http://ads.example/", securityOrigin: "http://ads.example", mimeType: "text/html" }, resources: [] }],
  } });
  await flush();
  const tree = h.answerFor(id).result.frameTree;
  assert.equal(tree.frame.id, "0.1");
  assert.equal(tree.frame.secureContextType, "Secure");
  assert.equal(tree.resources[0].type, "Stylesheet");
  assert.equal(tree.childFrames[0].frame.parentId, "0.1");
  assert.equal(tree.childFrames[0].frame.secureContextType, "InsecureScheme");
});

test("Page.navigate goes through the page's own location", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.command("Page.navigate", { url: "https://example.org/" });
  const sent = h.pageCommands().at(-1).inner;
  assert.equal(sent.method, "Runtime.evaluate");
  assert.equal(sent.params.expression, 'location.href = "https://example.org/"');
});

test("attaching again after a crash turns the frontend's domains back on and resends the page", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.command("Page.enable");
  h.command("Runtime.enable");
  h.answerAllPage();
  await flush();

  h.translator.attach("page-12");
  const sent = h.pageCommands("page-12").map((command) => command.inner.method);
  const firstEnable = sent.findIndex((method) => method.endsWith(".enable"));
  assert.ok(firstEnable > sent.lastIndexOf("Runtime.disable"), "turned off before on");
  for (const method of ["Page.enable", "Runtime.enable", "Console.enable", "Page.getResourceTree"]) assert.ok(sent.includes(method), method);
  assert.equal(h.eventsNamed("Runtime.executionContextsCleared").length, 1);

  h.answerPage("Page.getResourceTree", { frameTree: { frame: { id: "0.1", loaderId: "9", url: "https://example.com/", securityOrigin: "https://example.com", mimeType: "text/html" }, resources: [] } }, { target: "page-12" });
  await flush();
  assert.equal(h.eventsNamed("Page.frameNavigated").at(-1).params.frame.url, "https://example.com/");
});

test("attached before WebKit had a page, the translator takes the first page target and sets it up", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.command("Page.enable");
  h.command("Runtime.enable");
  h.answerAllPage();
  await flush();
  h.translator.attach(null);
  h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "page-20", type: "page", isProvisional: false } });
  assert.equal(h.translator.pageTarget, "page-20");
  const sent = h.pageCommands("page-20").map((command) => command.inner.method);
  assert.ok(sent.includes("Runtime.enable") && sent.includes("Page.enable"));
});

test("attaching again to the same page does nothing", () => {
  const h = harness();
  h.translator.attach("page-7");
  const sent = h.toBackend.length;
  h.translator.attach("page-7");
  assert.equal(h.toBackend.length, sent);
});

test("a new connection to the same target sets the page up again", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.command("Runtime.enable");
  h.answerAllPage();
  await flush();
  const before = h.pageCommands("page-7").length;
  h.translator.attach("page-7", { fresh: true });
  const again = h.pageCommands("page-7").slice(before).map((command) => command.inner.method);
  assert.ok(again.includes("Runtime.disable") && again.includes("Runtime.enable"));
});

const missingTarget = { code: -32000, message: "Missing target for given targetId" };

test("a command that meets its target being replaced goes again to the new one, in the new page's main world", async () => {
  const h = harness();
  h.translator.attach("page-1");
  const id = h.command("Runtime.evaluate", { expression: "document.title", contextId: 4 });
  h.answerPage("Runtime.evaluate", null, { error: missingTarget });
  await flush();
  assert.equal(h.answerFor(id), undefined, "it waits for the next target");
  h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "page-2", type: "page", isProvisional: true } });
  h.targetEvent("Target.didCommitProvisionalTarget", { oldTargetId: "page-1", newTargetId: "page-2" });
  await flush();
  const again = h.pageCommands("page-2").filter((command) => command.inner.method === "Runtime.evaluate");
  assert.equal(again.length, 1);
  assert.deepEqual(again[0].inner.params, { expression: "document.title" });
  h.answerPage("Runtime.evaluate", { result: { type: "string", value: "New" }, wasThrown: false }, { target: "page-2" });
  await flush();
  assert.equal(h.answerFor(id).result.result.value, "New");
});

test("a command whose target was already replaced when the error came goes again at once", async () => {
  const h = harness();
  h.translator.attach("page-1");
  const id = h.command("Page.reload", {});
  h.targetEvent("Target.didCommitProvisionalTarget", { oldTargetId: "page-1", newTargetId: "page-2" });
  h.answerPage("Page.reload", null, { error: missingTarget, target: "page-1" });
  await flush();
  h.answerPage("Page.reload", {}, { target: "page-2" });
  await flush();
  assert.deepEqual(h.answerFor(id).result, {});
});

test("a command is sent again only once", async () => {
  const h = harness();
  h.translator.attach("page-1");
  const id = h.command("Page.reload", {});
  h.targetEvent("Target.didCommitProvisionalTarget", { oldTargetId: "page-1", newTargetId: "page-2" });
  h.answerPage("Page.reload", null, { error: missingTarget, target: "page-1" });
  await flush();
  h.answerPage("Page.reload", null, { error: missingTarget, target: "page-2" });
  await flush();
  assert.equal(h.answerFor(id).error.message, missingTarget.message);
});

test("a paused provisional page gets its domains before it's resumed", async () => {
  const h = harness();
  h.translator.attach("page-1");
  h.command("Network.enable");
  h.command("Runtime.enable");
  h.answerAllPage();
  await flush();
  const before = h.toBackend.length;
  h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "page-2", type: "page", isProvisional: true, isPaused: true } });
  const sent = h.toBackend.slice(before).map((message) => message.method === "Target.sendMessageToTarget" ? JSON.parse(message.params.message).method : message.method);
  assert.deepEqual(sent.slice(-1), ["Target.resume"]);
  assert.ok(sent.indexOf("Network.enable") >= 0 && sent.indexOf("Network.enable") < sent.indexOf("Target.resume"));
});

test("a paused worker goes on at once", () => {
  const h = harness();
  h.translator.attach("page-1");
  h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "worker-3", type: "worker", isPaused: true } });
  assert.ok(h.toBackend.some((message) => message.method === "Target.resume" && message.params.targetId === "worker-3"));
});

test("a command naming a node or object of the old target isn't sent to the new one", async () => {
  const h = harness();
  h.translator.attach("page-1");
  const removed = h.command("DOM.removeNode", { nodeId: 12 });
  const props = h.command("Runtime.getProperties", { objectId: "{\"injectedScriptId\":1,\"id\":4}" });
  h.targetEvent("Target.didCommitProvisionalTarget", { oldTargetId: "page-1", newTargetId: "page-2" });
  h.answerPage("DOM.removeNode", null, { error: missingTarget, target: "page-1" });
  h.answerPage("Runtime.getProperties", null, { error: missingTarget, target: "page-1" });
  await flush();
  assert.equal(h.pageCommands("page-2").length, 0);
  assert.equal(h.answerFor(removed).error.message, missingTarget.message);
  assert.equal(h.answerFor(props).error.message, missingTarget.message);
});

test("a paused provisional page is resumed even when setting it up throws", async () => {
  const sent = [];
  const h = harness({
    sendToBackend: (text) => {
      if (text.includes("Network.enable") && text.includes("page-2")) throw new Error("broken");
      sent.push(JSON.parse(text));
    },
  });
  h.translator.attach("page-1");
  h.command("Network.enable");
  assert.throws(() => h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "page-2", type: "page", isProvisional: true, isPaused: true } }));
  assert.ok(sent.some((message) => message.method === "Target.resume" && message.params.targetId === "page-2"));
});
