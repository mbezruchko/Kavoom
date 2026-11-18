import { test } from "node:test";
import assert from "node:assert/strict";
import { harness, flush } from "./harness.mjs";

async function withRuntime(options) {
  const h = harness(options);
  h.translator.attach("page-7");
  h.command("Page.enable");
  h.command("Runtime.enable");
  h.command("Log.enable");
  h.answerAllPage();
  await flush();
  h.pageEvent("Page.frameNavigated", { frame: { id: "0.1", loaderId: "1", url: "https://example.com/", securityOrigin: "https://example.com", mimeType: "text/html" } });
  h.pageEvent("Runtime.executionContextCreated", { context: { id: 3, type: "normal", name: "", frameId: "0.1" } });
  return h;
}

test("Runtime.enable turns on WebKit's Runtime and Console for the page", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.command("Runtime.enable");
  const sent = h.pageCommands().map((command) => command.inner.method);
  assert.ok(sent.includes("Runtime.enable"));
  assert.ok(sent.includes("Console.enable"));
});

test("an execution context gets CDP's shape, with the frame's origin", async () => {
  const h = await withRuntime();
  const [created] = h.eventsNamed("Runtime.executionContextCreated");
  assert.deepEqual(created.params.context, {
    id: 3, origin: "https://example.com", name: "", uniqueId: "page-7:3",
    auxData: { isDefault: true, type: "default", frameId: "0.1" },
  });
});

test("contexts aren't reported before the frontend turns Runtime on", async () => {
  const h = harness();
  h.translator.attach("page-7");
  h.pageEvent("Runtime.executionContextCreated", { context: { id: 3, type: "normal", name: "", frameId: "0.1" } });
  assert.equal(h.eventsNamed("Runtime.executionContextCreated").length, 0);
});

test("a main-frame navigation clears the contexts", async () => {
  const h = await withRuntime();
  h.pageEvent("Page.frameNavigated", { frame: { id: "0.1", loaderId: "2", url: "https://example.com/b", securityOrigin: "https://example.com", mimeType: "text/html" } });
  assert.equal(h.eventsNamed("Runtime.executionContextsCleared").length, 2);
  assert.equal(h.eventsNamed("Page.frameNavigated").at(-1).params.type, "Navigation");
});

test("Runtime.evaluate is passed on with WebKit's names and comes back with CDP's", async () => {
  const h = await withRuntime();
  const id = h.command("Runtime.evaluate", { expression: "1 + 1", contextId: 3, objectGroup: "console", includeCommandLineAPI: true, silent: true, returnByValue: false, generatePreview: true, userGesture: true, replMode: true });
  const sent = h.answerPage("Runtime.evaluate", { result: { type: "number", value: 2, description: "2" }, wasThrown: false });
  assert.deepEqual(sent.params, { expression: "1 + 1", contextId: 3, objectGroup: "console", includeCommandLineAPI: true,
    doNotPauseOnExceptionsAndMuteConsole: true, generatePreview: true, emulateUserGesture: true });
  await flush();
  assert.deepEqual(h.answerFor(id).result, { result: { type: "number", value: 2, description: "2" } });
});

test("a thrown evaluation becomes exceptionDetails", async () => {
  const h = await withRuntime();
  const id = h.command("Runtime.evaluate", { expression: "x" });
  h.answerPage("Runtime.evaluate", { result: { type: "object", subtype: "error", className: "ReferenceError", description: "ReferenceError: Can't find variable: x", objectId: "o1" }, wasThrown: true });
  await flush();
  const result = h.answerFor(id).result;
  assert.equal(result.exceptionDetails.text, "Uncaught");
  assert.equal(result.exceptionDetails.exception.description, "ReferenceError: Can't find variable: x");
});

test("eager evaluation (no side effects promised) never runs in WebKit", async () => {
  const h = await withRuntime();
  const before = h.pageCommands().length;
  const id = h.command("Runtime.evaluate", { expression: "alert(1)", throwOnSideEffect: true });
  await flush();
  assert.equal(h.pageCommands().length, before);
  assert.equal(h.answerFor(id).error.code, -32000);
});

test("awaitPromise waits for a promise result", async () => {
  const h = await withRuntime();
  const id = h.command("Runtime.evaluate", { expression: "fetch('/')", awaitPromise: true });
  h.answerPage("Runtime.evaluate", { result: { type: "object", className: "Promise", objectId: "p1", description: "Promise" }, wasThrown: false });
  await flush();
  const awaited = h.answerPage("Runtime.awaitPromise", { result: { type: "string", value: "done" }, wasThrown: false });
  assert.equal(awaited.params.promiseObjectId, "p1");
  await flush();
  assert.deepEqual(h.answerFor(id).result.result, { type: "string", value: "done" });
});

test("unserializable numbers and bigints use unserializableValue", async () => {
  const h = await withRuntime();
  const id = h.command("Runtime.evaluate", { expression: "NaN" });
  h.answerPage("Runtime.evaluate", { result: { type: "number", description: "NaN" }, wasThrown: false });
  const big = h.command("Runtime.evaluate", { expression: "1n" });
  h.answerPage("Runtime.evaluate", { result: { type: "bigint", description: "1n" }, wasThrown: false });
  await flush();
  assert.deepEqual(h.answerFor(id).result.result, { type: "number", description: "NaN", unserializableValue: "NaN" });
  assert.deepEqual(h.answerFor(big).result.result, { type: "bigint", description: "1n", unserializableValue: "1n" });
});

test("callFunctionOn with no object runs against the context's global object", async () => {
  const h = await withRuntime();
  const id = h.command("Runtime.callFunctionOn", { functionDeclaration: "function(){ return 1 }", executionContextId: 3, returnByValue: true });
  const global = h.answerPage("Runtime.evaluate", { result: { type: "object", objectId: "g1" }, wasThrown: false });
  assert.equal(global.params.contextId, 3);
  await flush();
  const call = h.answerPage("Runtime.callFunctionOn", { result: { type: "number", value: 1 }, wasThrown: false });
  assert.equal(call.params.objectId, "g1");
  assert.equal(call.params.returnByValue, true);
  await flush();
  assert.deepEqual(h.answerFor(id).result.result, { type: "number", value: 1 });
});

test("getProperties keeps CDP's descriptor fields and filters accessors when asked", async () => {
  const h = await withRuntime();
  const id = h.command("Runtime.getProperties", { objectId: "o1", ownProperties: true, accessorPropertiesOnly: true });
  h.answerPage("Runtime.getProperties", {
    properties: [
      { name: "a", value: { type: "number", value: 1 }, writable: true, configurable: true, enumerable: true, isOwn: true },
      { name: "b", get: { type: "function", objectId: "f1" }, configurable: true, enumerable: false, isOwn: true },
    ],
    internalProperties: [{ name: "[[Prototype]]", value: { type: "object", objectId: "p" } }],
  });
  await flush();
  const result = h.answerFor(id).result;
  assert.deepEqual(result.result.map((property) => property.name), ["b"]);
  assert.equal(result.internalProperties[0].name, "[[Prototype]]");
});

test("console.log becomes Runtime.consoleAPICalled, with 0-based stack positions", async () => {
  const h = await withRuntime();
  h.pageEvent("Console.messageAdded", { message: {
    source: "console-api", level: "warning", type: "log", text: "hi", timestamp: 1795000000,
    parameters: [{ type: "string", value: "hi" }, { type: "number", value: 2, description: "2" }],
    stackTrace: { callFrames: [{ functionName: "f", url: "https://example.com/a.js", scriptId: "9", lineNumber: 10, columnNumber: 5 }] },
  } });
  const [called] = h.eventsNamed("Runtime.consoleAPICalled");
  assert.equal(called.params.type, "warning");
  assert.equal(called.params.args.length, 2);
  assert.equal(called.params.executionContextId, 3);
  assert.equal(called.params.timestamp, 1795000000000);
  assert.deepEqual(called.params.stackTrace.callFrames[0], { functionName: "f", scriptId: "9", url: "https://example.com/a.js", lineNumber: 9, columnNumber: 4 });
});

test("console.time's end and console.clear keep their meaning", async () => {
  const h = await withRuntime();
  h.pageEvent("Console.messageAdded", { message: { source: "console-api", level: "debug", type: "timing", text: "t: 1ms" } });
  h.pageEvent("Console.messageAdded", { message: { source: "console-api", level: "log", type: "clear", text: "" } });
  assert.deepEqual(h.eventsNamed("Runtime.consoleAPICalled").map((event) => event.params.type), ["timeEnd", "clear"]);
});

test("an uncaught error becomes Runtime.exceptionThrown", async () => {
  const h = await withRuntime();
  h.pageEvent("Console.messageAdded", { message: { source: "javascript", level: "error", type: "log", text: "TypeError: x is not a function", url: "https://example.com/a.js", line: 3, column: 7 } });
  const [thrown] = h.eventsNamed("Runtime.exceptionThrown");
  assert.equal(thrown.params.exceptionDetails.text, "TypeError: x is not a function");
  assert.equal(thrown.params.exceptionDetails.lineNumber, 2);
  assert.equal(thrown.params.exceptionDetails.columnNumber, 6);
  assert.equal(thrown.params.exceptionDetails.url, "https://example.com/a.js");
});

test("other sources become Log.entryAdded", async () => {
  const h = await withRuntime();
  h.pageEvent("Console.messageAdded", { message: { source: "network", level: "error", type: "log", text: "Failed to load resource", url: "https://example.com/x.png", networkRequestId: "12" } });
  const [entry] = h.eventsNamed("Log.entryAdded");
  assert.deepEqual(entry.params.entry.source, "network");
  assert.deepEqual(entry.params.entry.level, "error");
  assert.equal(entry.params.entry.networkRequestId, "12");
});

test("a repeated message is sent again, for the frontend to fold", async () => {
  const h = await withRuntime();
  h.pageEvent("Console.messageAdded", { message: { source: "console-api", level: "log", type: "log", text: "again" } });
  h.pageEvent("Console.messageRepeatCountUpdated", { count: 2, timestamp: 1 });
  assert.equal(h.eventsNamed("Runtime.consoleAPICalled").length, 2);
});

test("with the console flag off, messages aren't passed on", async () => {
  const h = await withRuntime({ domains: { console: false } });
  h.pageEvent("Console.messageAdded", { message: { source: "console-api", level: "log", type: "log", text: "x" } });
  assert.equal(h.eventsNamed("Runtime.consoleAPICalled").length, 0);
});

test("clearing the console clears WebKit's messages", async () => {
  const h = await withRuntime();
  h.command("Runtime.discardConsoleEntries");
  assert.equal(h.pageCommands().at(-1).inner.method, "Console.clearMessages");
});

test("compileScript reports a syntax error from WebKit's parser", async () => {
  const h = await withRuntime();
  const ok = h.command("Runtime.compileScript", { expression: "1 +", sourceURL: "", persistScript: false });
  h.answerPage("Runtime.parse", { result: "recoverable", message: "Unexpected end of script", range: { startOffset: 3, endOffset: 3 } });
  await flush();
  assert.equal(h.answerFor(ok).result.exceptionDetails.text, "Unexpected end of script");
});

test("WebKit's internal worlds aren't listed; user worlds are, as isolated", async () => {
  const h = await withRuntime();
  h.pageEvent("Runtime.executionContextCreated", { context: { id: 8, type: "internal", name: "inspector", frameId: "0.1" } });
  h.pageEvent("Runtime.executionContextCreated", { context: { id: 9, type: "user", name: "mn-dark", frameId: "0.1" } });
  const contexts = h.eventsNamed("Runtime.executionContextCreated").map((event) => event.params.context);
  assert.deepEqual(contexts.map((context) => context.id), [3, 9]);
  assert.deepEqual(contexts[1].auxData, { isDefault: false, type: "isolated", frameId: "0.1" });
  assert.equal(contexts[1].name, "mn-dark");
});

test("the storage key is the frame's origin", async () => {
  const h = await withRuntime();
  const id = h.command("Storage.getStorageKey", { frameId: "0.1" });
  await flush();
  assert.deepEqual(h.answerFor(id).result, { storageKey: "https://example.com/" });
});

test("arrays and maps say their size the way CDP does, in previews too", async () => {
  const h = await withRuntime();
  h.pageEvent("Console.messageAdded", { message: { source: "console-api", level: "log", type: "log", text: "x", parameters: [
    { type: "object", subtype: "array", description: "Array", size: 2, objectId: "a1" },
    { type: "object", description: "Object", objectId: "o1", preview: { type: "object", description: "Object", lossless: true, properties: [
      { name: "b", type: "object", subtype: "array", valuePreview: { type: "object", subtype: "array", description: "Array", lossless: true, size: 2, properties: [] } },
    ] } },
  ] } });
  const [called] = h.eventsNamed("Runtime.consoleAPICalled");
  assert.equal(called.params.args[0].description, "Array(2)");
  const property = called.params.args[1].preview.properties[0];
  assert.equal(property.value, "Array(2)");
  assert.equal(property.valuePreview.description, "Array(2)");
});

test("an awaited evaluation by value waits on the promise first, then takes its value", async () => {
  const h = harness();
  h.translator.attach("page-1");
  const id = h.command("Runtime.evaluate", { expression: "fetch('/')", awaitPromise: true, returnByValue: true });
  const sent = h.answerPage("Runtime.evaluate", { result: { type: "object", className: "Promise", objectId: "p1", description: "Promise" }, wasThrown: false });
  assert.equal(sent.params.returnByValue, undefined);
  await flush();
  const awaited = h.answerPage("Runtime.awaitPromise", { result: { type: "string", value: "done" }, wasThrown: false });
  assert.deepEqual(awaited.params, { promiseObjectId: "p1", returnByValue: true, generatePreview: false });
  await flush();
  assert.equal(h.answerFor(id).result.result.value, "done");
});

test("an awaited evaluation of something that isn't a promise still comes back by value", async () => {
  const h = harness();
  h.translator.attach("page-1");
  const id = h.command("Runtime.evaluate", { expression: "({a: 1})", awaitPromise: true, returnByValue: true });
  h.answerPage("Runtime.evaluate", { result: { type: "object", className: "Object", objectId: "o1", description: "Object" }, wasThrown: false });
  await flush();
  h.answerPage("Runtime.callFunctionOn", { result: { type: "object", value: { a: 1 } }, wasThrown: false });
  await flush();
  assert.deepEqual(h.answerFor(id).result.result.value, { a: 1 });
});
