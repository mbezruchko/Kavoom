import { test } from "node:test";
import assert from "node:assert/strict";
import { harness, flush } from "./harness.mjs";

function withNetwork(options) {
  const h = harness(options);
  h.translator.attach("page-1");
  h.command("Network.enable");
  h.answerAllPage();
  return h;
}

const REQUEST = {
  requestId: "0.20", frameId: "0.1", loaderId: "0.2", documentURL: "https://example.com/", timestamp: 1.5, walltime: 1763500000.5, type: "Fetch",
  request: { url: "https://example.com/api", method: "POST", headers: { "Content-Type": "application/json" }, postData: "{\"a\":1}", referrerPolicy: "origin" },
  initiator: { type: "script", url: "https://example.com/app.js", lineNumber: 12, stackTrace: { callFrames: [{ functionName: "send", url: "https://example.com/app.js", scriptId: "7", lineNumber: 12, columnNumber: 5 }] } },
};

test("a request comes in CDP's shape, its post data kept for later", async () => {
  const h = withNetwork();
  h.pageEvent("Network.requestWillBeSent", REQUEST);
  const params = h.eventsNamed("Network.requestWillBeSent")[0].params;
  assert.equal(params.type, "Fetch");
  assert.equal(params.wallTime, REQUEST.walltime);
  assert.deepEqual(params.request, { url: "https://example.com/api", method: "POST", headers: { "Content-Type": "application/json" }, initialPriority: "Medium", referrerPolicy: "origin", hasPostData: true, postData: "{\"a\":1}" });
  assert.equal(params.initiator.type, "script");
  assert.equal(params.initiator.lineNumber, 11);
  assert.equal(params.initiator.stack.callFrames[0].lineNumber, 11);
  const id = h.command("Network.getRequestPostData", { requestId: "0.20" });
  await flush();
  assert.equal(h.answerFor(id).result.postData, "{\"a\":1}");
});

test("WebKit's timing (offsets after fetchStart) becomes CDP's (offsets after requestTime, -1 for none)", () => {
  const h = withNetwork();
  h.pageEvent("Network.requestWillBeSent", REQUEST);
  h.pageEvent("Network.responseReceived", { requestId: "0.20", frameId: "0.1", loaderId: "0.2", timestamp: 1.7, type: "Fetch", response: {
    url: "https://example.com/api", status: 201, statusText: "Created", headers: { "Content-Type": "application/json" }, mimeType: "application/json", source: "network",
    timing: { startTime: 1.5, fetchStart: 1.501, domainLookupStart: 2, domainLookupEnd: 10, connectStart: 10, connectEnd: 40, secureConnectionStart: 20, requestStart: 41, responseStart: 90, responseEnd: 120 },
  } });
  const response = h.eventsNamed("Network.responseReceived")[0].params.response;
  assert.equal(response.status, 201);
  assert.equal(response.securityState, "secure");
  assert.equal(response.fromDiskCache, false);
  const timing = response.timing;
  assert.equal(timing.requestTime, 1.501);
  assert.deepEqual([timing.dnsStart, timing.dnsEnd, timing.connectStart, timing.connectEnd, timing.sslStart, timing.sslEnd], [2, 10, 10, 40, 20, 40]);
  assert.deepEqual([timing.sendStart, timing.sendEnd, timing.receiveHeadersEnd], [41, 41, 90]);
  assert.equal(timing.proxyStart, -1);
});

test("a cached response with no connection has no DNS, connect or TLS times", () => {
  const h = withNetwork();
  h.pageEvent("Network.requestWillBeSent", REQUEST);
  h.pageEvent("Network.responseReceived", { requestId: "0.20", timestamp: 1.7, type: "Fetch", response: {
    url: "https://example.com/api", status: 200, headers: {}, mimeType: "text/plain", source: "disk-cache",
    timing: { startTime: 1.5, fetchStart: 1.5, domainLookupStart: -1, domainLookupEnd: -1, connectStart: -1, connectEnd: -1, secureConnectionStart: -1, requestStart: 0.5, responseStart: 3 },
  } });
  const response = h.eventsNamed("Network.responseReceived")[0].params.response;
  assert.equal(response.fromDiskCache, true);
  assert.deepEqual([response.timing.dnsStart, response.timing.connectStart, response.timing.sslStart, response.timing.sslEnd], [-1, -1, -1, -1]);
});

test("the size on the wire comes from WebKit's metrics when it has them, else from the data received", () => {
  const h = withNetwork();
  h.pageEvent("Network.requestWillBeSent", REQUEST);
  h.pageEvent("Network.dataReceived", { requestId: "0.20", timestamp: 1.8, dataLength: 100, encodedDataLength: 60 });
  h.pageEvent("Network.dataReceived", { requestId: "0.20", timestamp: 1.9, dataLength: 100, encodedDataLength: 40 });
  h.pageEvent("Network.loadingFinished", { requestId: "0.20", timestamp: 2 });
  assert.equal(h.eventsNamed("Network.loadingFinished")[0].params.encodedDataLength, 100);
  h.pageEvent("Network.requestWillBeSent", { ...REQUEST, requestId: "0.21" });
  h.pageEvent("Network.loadingFinished", { requestId: "0.21", timestamp: 2, metrics: { responseHeaderBytesReceived: 300, responseBodyBytesReceived: 1200 } });
  assert.equal(h.eventsNamed("Network.loadingFinished")[1].params.encodedDataLength, 1500);
});

test("a failed request says what type it was", () => {
  const h = withNetwork();
  h.pageEvent("Network.requestWillBeSent", { ...REQUEST, type: "Script" });
  h.pageEvent("Network.loadingFailed", { requestId: "0.20", timestamp: 2, errorText: "A server with the specified hostname could not be found.", canceled: false });
  assert.deepEqual(h.eventsNamed("Network.loadingFailed")[0].params, { requestId: "0.20", timestamp: 2, type: "Script", errorText: "A server with the specified hostname could not be found." });
});

test("a resource from the memory cache is told as a request served from cache, start to finish", () => {
  const h = withNetwork();
  h.pageEvent("Network.requestServedFromMemoryCache", { requestId: "0.30", frameId: "0.1", loaderId: "0.2", documentURL: "https://example.com/", timestamp: 3,
    initiator: { type: "parser", url: "https://example.com/", lineNumber: 4 },
    resource: { url: "https://example.com/logo.png", type: "Image", response: { url: "https://example.com/logo.png", status: 200, headers: {}, mimeType: "image/png", source: "memory-cache" }, bodySize: 512 } });
  const methods = h.toFrontend.filter((message) => message.method && message.method.startsWith("Network.")).map((message) => message.method);
  assert.deepEqual(methods, ["Network.requestWillBeSent", "Network.requestServedFromCache", "Network.responseReceived", "Network.loadingFinished"]);
  assert.equal(h.eventsNamed("Network.responseReceived")[0].params.type, "Image");
  assert.equal(h.eventsNamed("Network.responseReceived")[0].params.response.fromDiskCache, true);
});

test("the document of a navigation to another process is seen while its target is still provisional", () => {
  const h = withNetwork();
  h.targetEvent("Target.targetCreated", { targetInfo: { targetId: "page-2", type: "page", isProvisional: true, isPaused: true } });
  h.pageEvent("Network.requestWillBeSent", { ...REQUEST, requestId: "0.40", type: "Document" }, "page-2");
  h.pageEvent("Runtime.executionContextCreated", { context: { id: 1, type: "normal", frameId: "0.1" } }, "page-2");
  assert.equal(h.eventsNamed("Network.requestWillBeSent").length, 1);
  assert.equal(h.eventsNamed("Runtime.executionContextCreated").length, 0, "only network events before it commits");
});

test("WebSocket frames pass through", () => {
  const h = withNetwork();
  h.pageEvent("Network.webSocketCreated", { requestId: "0.50", url: "wss://echo.example/" });
  h.pageEvent("Network.webSocketFrameReceived", { requestId: "0.50", timestamp: 4, response: { opcode: 1, mask: false, payloadData: "hello", payloadLength: 5 } });
  assert.deepEqual(h.eventsNamed("Network.webSocketFrameReceived")[0].params.response, { opcode: 1, mask: false, payloadData: "hello" });
});

test("disabling the cache, extra headers and the user agent map to WebKit's commands", async () => {
  const h = withNetwork();
  h.command("Network.setCacheDisabled", { cacheDisabled: true });
  h.command("Network.setUserAgentOverride", { userAgent: "Test/1" });
  const methods = h.pageCommands().map((command) => command.inner);
  assert.deepEqual(methods.find((inner) => inner.method === "Network.setResourceCachingDisabled").params, { disabled: true });
  assert.deepEqual(methods.find((inner) => inner.method === "Page.overrideUserAgent").params, { value: "Test/1" });
});

test("blocking and throttling are refused when asked for, and answered when off", async () => {
  const h = withNetwork();
  const off = h.command("Network.setBlockedURLs", { urls: [] });
  const on = h.command("Network.setBlockedURLs", { urls: ["*.js"] });
  const rules = h.command("Network.emulateNetworkConditionsByRule", { offline: false, matchedNetworkConditions: [{ urlPattern: "", latency: 0, downloadThroughput: -1, uploadThroughput: -1 }] });
  const slow = h.command("Network.emulateNetworkConditionsByRule", { offline: false, matchedNetworkConditions: [{ urlPattern: "", latency: 400, downloadThroughput: 50000, uploadThroughput: 50000 }] });
  await flush();
  assert.deepEqual(h.answerFor(off).result, {});
  assert.match(h.answerFor(on).error.message, /isn't available/);
  assert.deepEqual(h.answerFor(rules).result, { ruleIds: ["mn-0"] });
  assert.match(h.answerFor(slow).error.message, /isn't available/);
});

test("cookies come from WebKit's page, for the URLs asked about", async () => {
  const h = withNetwork();
  const id = h.command("Network.getCookies", { urls: ["https://www.example.com/"] });
  h.answerPage("Page.getCookies", { cookies: [
    { name: "a", value: "1", domain: ".example.com", path: "/", expires: 1793500000000, size: 2, httpOnly: true, secure: true, session: false, sameSite: "Lax" },
    { name: "b", value: "2", domain: "other.org", path: "/", expires: 0, size: 2, httpOnly: false, secure: false, session: true, sameSite: "None" },
  ] });
  await flush();
  const cookies = h.answerFor(id).result.cookies;
  assert.equal(cookies.length, 1);
  assert.equal(cookies[0].expires, 1793500000);
  assert.equal(cookies[0].sameSite, "Lax");
  assert.equal(cookies[0].sourceScheme, "Secure");
});

test("with the Network flag off, Network is unknown and its events stay out", () => {
  const h = harness({ domains: { network: false } });
  h.translator.attach("page-1");
  assert.equal(h.answerFor(h.command("Network.enable")).error.code, -32601);
  h.pageEvent("Network.requestWillBeSent", REQUEST);
  assert.equal(h.eventsNamed("Network.requestWillBeSent").length, 0);
});
