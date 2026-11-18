// Mn's translator between the Chrome DevTools Protocol (CDP), which Chrome's DevTools frontend speaks, and the WebKit
// Inspector Protocol, which a tab's WebKit backend speaks. See docs/devtools-adapter-plan.md.
//
// It runs inside Mn's Chrome DevTools window (loaded as a user script) and in Node for the tests
// (DevToolsAdapter/test). It knows nothing of Mn or WebKit's frontend: messages come in as JSON strings from both ends,
// and go out through the two functions it's given.
//
// The frontend talks to its root target, the page, with no session. WebKit puts the page behind a target of its own
// (`page-123`), reached with Target.sendMessageToTarget, and replaces that target whenever the page moves to another
// web content process. The translator keeps one page for the frontend across those swaps.
//
// Each domain is behind its own flag, as the MVP adds them one at a time. A method whose domain is off is answered as
// Chrome answers one it doesn't know.
(function (root, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.MnDevToolsTranslator = api;
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  const DEFAULT_DOMAINS = Object.freeze({
    target: true,
    page: true,
    runtime: true,
    console: true,
    dom: true,
    network: false,
    css: false,
  });

  const NOT_FOUND = -32601;
  const SERVER_ERROR = -32000;

  /// How long a command that met a target in the middle of being replaced waits for the next one.
  const TARGET_WAIT = 10000;

  /// The flag each CDP domain is behind.
  const FLAG_OF_DOMAIN = {
    Target: "target", Inspector: "target", Overlay: "target", Emulation: "target", Accessibility: "target",
    Animation: "target", Autofill: "target", Audits: "target", ServiceWorker: "target", Profiler: "target",
    Debugger: "target", DOMDebugger: "target",
    Page: "page", Storage: "page",
    Runtime: "runtime",
    Log: "console", Console: "console",
    DOM: "dom", Network: "network", CSS: "css",
  };

  /// Methods whose domain is one flag but that do another's work: Overlay's highlighting is DOM's.
  const FLAG_OF_METHOD = {
    "Overlay.highlightNode": "dom",
    "Overlay.hideHighlight": "dom",
    "Overlay.setInspectMode": "dom",
    "Overlay.highlightRect": "dom",
    "Overlay.highlightFrame": "dom",
  };

  /// What the frontend calls at startup and the MVP doesn't do yet (spike 1): answered here, with no effect.
  const LOCAL_ANSWERS = {
    "Target.setAutoAttach": {},
    "Target.setDiscoverTargets": {},
    "Target.setRemoteLocations": {},
    "Inspector.enable": {},
    "Profiler.enable": {},
    "Debugger.enable": { debuggerId: "mn" },
    "Debugger.setPauseOnExceptions": {},
    "Debugger.setAsyncCallStackDepth": {},
    "Debugger.setBlackboxPatterns": {},
    "Debugger.setBlackboxExecutionContexts": {},
    "DOMDebugger.setBreakOnCSPViolation": {},
    "Overlay.enable": {},
    "Overlay.setShowViewportSizeOnResize": {},
    "Overlay.setShowGridOverlays": {},
    "Overlay.setShowFlexOverlays": {},
    "Overlay.setShowScrollSnapOverlays": {},
    "Overlay.setShowContainerQueryOverlays": {},
    "Overlay.setShowIsolatedElements": {},
    "Emulation.setEmulatedVisionDeficiency": {},
    "Emulation.setFocusEmulationEnabled": {},
    "Accessibility.enable": {},
    "Animation.enable": {},
    "Autofill.enable": {},
    "Autofill.setAddresses": {},
    "Audits.enable": {},
    "ServiceWorker.enable": {},
    "Page.setAdBlockingEnabled": {},
    "Page.addScriptToEvaluateOnNewDocument": { identifier: "mn-1" },
    "Page.removeScriptToEvaluateOnNewDocument": {},
    "Page.setLifecycleEventsEnabled": {},
    "Runtime.runIfWaitingForDebugger": {},
    "Runtime.addBinding": {},
    "Runtime.removeBinding": {},
    "Runtime.getIsolateId": { id: "mn" },
    "Runtime.setAsyncCallStackDepth": {},
    "Runtime.getHeapUsage": { usedSize: 0, totalSize: 0 },
    "Runtime.globalLexicalScopeNames": { names: [] },
    "Log.startViolationsReport": {},
    "Log.stopViolationsReport": {},
    "DOM.enable": {},
    "DOM.disable": {},
    "DOM.getTopLayerElements": { nodeIds: [] },
    "DOM.getNodesForSubtreeByStyle": { nodeIds: [] },
    "DOM.collectClassNamesFromSubtree": { classNames: [] },
    "DOM.getDetachedDomNodes": { detachedNodes: [] },
  };

  /// WebKit domains its own interface turned on before Mn silenced it. Turned off at attach, so each comes back on
  /// only when the frontend asks, and replays what it has then.
  const WEBKIT_DOMAINS_TO_RESET = ["Runtime", "Console", "Page", "Network", "CSS", "Debugger", "Heap", "Timeline",
    "DOMStorage", "Animation", "Canvas", "LayerTree", "Memory", "Worker", "IndexedDB"];

  const LONG = Object.freeze({ long: true });

  function createTranslator(options) {
    const sendToBackend = options.sendToBackend;
    const sendToFrontend = options.sendToFrontend;
    const onStall = options.onStall || (() => {});
    const onRecover = options.onRecover || (() => {});
    const heartbeatInterval = options.heartbeatInterval || 0;
    const heartbeatTimeout = options.heartbeatTimeout || 5000;
    const domains = Object.assign({}, DEFAULT_DOMAINS, options.domains || {});

    let nextId = 1;
    const waiting = new Map(); // backend id -> {resolve, reject, method}
    let pageTarget = null;
    const targetWaiters = []; // commands waiting for the page's next target
    let busy = 0; // page commands that run as long as the page's own code does (evaluations)
    let paused = false; // the page is stopped in its debugger
    let probe = null; // the heartbeat's command in flight: {timer}
    let stalled = false;
    let heartbeatTimer = null;
    const enabled = new Set(); // CDP domains the frontend turned on: "Page", "Runtime", "Log"
    const webkitEnabled = new Set(); // WebKit domains Mn turned on for the page: "Page", "Runtime", "Console"
    const frames = new Map(); // frame id -> CDP frame
    let mainFrameId = null;
    const contexts = new Map(); // context id -> CDP context
    let lastConsoleEvent = null;
    let exceptionId = 0;
    const nodes = new Map(); // node id -> CDP node, without children: every node the frontend has been told about
    let documentRequested = false; // the frontend asked for the document: DOM events are for it from then on
    let inspectMode = false; // the frontend's element picker is on

    // MARK: Sending

    function frontend(message) { sendToFrontend(JSON.stringify(message)); }
    function event(method, params) { frontend({ method, params }); }
    function reply(command, result) {
      const message = { id: command.id, result: result || {} };
      if (command.sessionId) message.sessionId = command.sessionId;
      frontend(message);
    }
    function fail(command, code, text) {
      const message = { id: command.id, error: { code, message: text } };
      if (command.sessionId) message.sessionId = command.sessionId;
      frontend(message);
    }

    function wait(id, method) {
      return new Promise((resolve, reject) => waiting.set(id, { resolve, reject, method }));
    }

    /// A command for WebKit's top level (the Target domain itself).
    function top(method, params) {
      const id = nextId++;
      sendToBackend(JSON.stringify({ id, method, params: params || {} }));
      return wait(id, method);
    }

    /// A command for the page target, wrapped as WebKit's own interface sends them. `how.long`: it may run as long as
    /// the page's code does, so the heartbeat waits. Sent to the page's target of the moment (no `target`), a command
    /// that meets that target being replaced (a process swap) is sent once more to the next one.
    function page(method, params, target, how) {
      how = how || {};
      const to = target || pageTarget;
      if (!to) return Promise.reject(new BackendError(SERVER_ERROR, "No page target"));
      const inner = nextId++;
      const outer = nextId++;
      sendToBackend(JSON.stringify({
        id: outer,
        method: "Target.sendMessageToTarget",
        params: { targetId: to, message: JSON.stringify({ id: inner, method, params: params || {} }) },
      }));
      // The outer answer says only that the message was passed on; an error there is the inner command's.
      wait(outer, "Target.sendMessageToTarget").then(() => {}, (error) => {
        const entry = waiting.get(inner);
        if (entry) { waiting.delete(inner); entry.reject(error); }
      });
      let answer = wait(inner, method);
      if (how.long) {
        busy += 1;
        answer = answer.finally(() => { busy -= 1; });
      }
      if (target || how.retried) return answer;
      return answer.catch((error) => {
        if (!/Missing target/.test(error.message)) throw error;
        return nextTarget(to, error).then(() => page(method, againOnNewTarget(params), undefined, Object.assign({}, how, { retried: true })));
      });
    }

    /// Execution contexts don't outlive their target: sent again, an evaluation runs in the new page's main world.
    function againOnNewTarget(params) {
      if (!params || params.contextId === undefined) return params;
      const copy = Object.assign({}, params);
      delete copy.contextId;
      return copy;
    }

    /// Settles once the page has a target other than `old`, or fails with `error` if none comes.
    function nextTarget(old, error) {
      if (pageTarget && pageTarget !== old) return Promise.resolve();
      return new Promise((resolve, reject) => {
        const waiter = { old, resolve, timer: null };
        waiter.timer = later(() => {
          const index = targetWaiters.indexOf(waiter);
          if (index >= 0) targetWaiters.splice(index, 1);
          reject(error);
        }, TARGET_WAIT);
        targetWaiters.push(waiter);
      });
    }

    function targetChanged() {
      if (!pageTarget) return;
      for (const waiter of targetWaiters.slice()) {
        if (waiter.old === pageTarget) continue;
        targetWaiters.splice(targetWaiters.indexOf(waiter), 1);
        clearTimeout(waiter.timer);
        waiter.resolve();
      }
    }

    /// A timer that doesn't keep Node running (the tests), as nothing in the browser does.
    function later(callback, delay) {
      const timer = setTimeout(callback, delay);
      if (timer && typeof timer.unref === "function") timer.unref();
      return timer;
    }

    // MARK: Heartbeat

    /// A crash is reported by Mn (the web content process ended). The heartbeat catches a page that stops answering
    /// without one: a cheap command every `heartbeatInterval`, and `onStall` if it goes unanswered for
    /// `heartbeatTimeout`, unless the page is busy evaluating for the frontend or paused in its debugger, which hold
    /// every answer back legitimately. `onRecover` when it answers again.
    function beat() {
      heartbeatTimer = later(beat, heartbeatInterval);
      probeNow();
    }

    /// One probe, now (a session replay sends them where the recording had them).
    function probeNow() {
      if (!pageTarget || probe || paused) return;
      const current = probe = { timer: null };
      current.timer = later(() => overdue(current), heartbeatTimeout);
      const done = () => answered(current);
      page("Console.getLoggingChannels", {}, pageTarget).then(done, done);
    }

    function overdue(current) {
      if (probe !== current) return;
      if (busy > 0 || paused) {
        current.timer = later(() => overdue(current), heartbeatTimeout);
        return;
      }
      if (!stalled) {
        stalled = true;
        onStall();
      }
    }

    function answered(current) {
      clearTimeout(current.timer);
      if (probe !== current) return;
      probe = null;
      if (stalled) {
        stalled = false;
        onRecover();
      }
    }

    function stopProbe() {
      if (probe) clearTimeout(probe.timer);
      probe = null;
      stalled = false;
    }

    /// The connection the commands went out on is gone: nothing will answer them.
    function abandonWaiting() {
      const entries = Array.from(waiting.values());
      waiting.clear();
      for (const entry of entries) entry.reject(new BackendError(SERVER_ERROR, "The page went away"));
    }

    /// Turns a WebKit domain on for the page, once, remembering it for the page's next target.
    function enableOnPage(domain) {
      webkitEnabled.add(domain);
      return page(`${domain}.enable`, {});
    }

    // MARK: Receiving

    function fromFrontend(text) {
      let command;
      try { command = JSON.parse(text); } catch (error) { return; }
      if (typeof command.id !== "number" || typeof command.method !== "string") return;
      if (command.sessionId) return fail(command, NOT_FOUND, `'${command.method}' wasn't found`);
      const domain = command.method.split(".")[0];
      const flag = FLAG_OF_METHOD[command.method] || FLAG_OF_DOMAIN[domain];
      const handler = handlers[command.method];
      if (!flag || !domains[flag] || (!handler && !(command.method in LOCAL_ANSWERS))) {
        return fail(command, NOT_FOUND, `'${command.method}' wasn't found`);
      }
      if (!handler) return reply(command, LOCAL_ANSWERS[command.method]);
      let result;
      try { result = handler(command.params || {}, command); } catch (error) { return fail(command, SERVER_ERROR, String(error.message || error)); }
      Promise.resolve(result).then(
        (value) => reply(command, value),
        (error) => fail(command, error.code || SERVER_ERROR, String(error.message || error)));
    }

    function fromBackend(text) {
      let message;
      try { message = JSON.parse(text); } catch (error) { return; }
      if (typeof message.id === "number") return settle(message);
      if (message.method === "Target.dispatchMessageFromTarget") {
        let inner;
        try { inner = JSON.parse(message.params.message); } catch (error) { return; }
        if (typeof inner.id === "number") return settle(inner);
        return fromPage(inner, message.params.targetId);
      }
      if (message.method && message.method.startsWith("Target.")) return fromTargets(message);
    }

    function settle(message) {
      const entry = waiting.get(message.id);
      if (!entry) return;
      waiting.delete(message.id);
      if (message.error) entry.reject(new BackendError(message.error.code || SERVER_ERROR, message.error.message || "Error"));
      else entry.resolve(message.result || {});
    }

    // MARK: Target

    /// The page target WebKit has now, when Mn attaches: everything WebKit's own interface turned on goes off. Attached
    /// again (a new connection after the page crashed), the domains the frontend uses come back on, its contexts are
    /// cleared, and it's told about the page it missed loading.
    function attach(target, options) {
      // Told again about the page it's already on, on the same connection: nothing to do. A new connection to the
      // same target (the page reloaded in a new process keeps its target) starts over.
      const fresh = !!(options && options.fresh);
      if (target && target === pageTarget && !fresh) return;
      if (fresh || !target) {
        abandonWaiting();
        stopProbe();
        paused = false;
      }
      pageTarget = target || null;
      if (!pageTarget) return;
      targetChanged();
      if (heartbeatInterval > 0 && !heartbeatTimer) heartbeatTimer = later(beat, heartbeatInterval);
      top("Target.setPauseOnStart", { pauseOnStart: false }).catch(() => {});
      for (const domain of WEBKIT_DOMAINS_TO_RESET) page(`${domain}.disable`, {}).catch(() => {});
      resetDocument();
      if (!webkitEnabled.size) return;
      if (enabled.has("Runtime") && domains.runtime) clearContexts();
      for (const domain of webkitEnabled) page(`${domain}.enable`, {}).catch(() => {});
      if (enabled.has("Page") && domains.page) {
        page("Page.getResourceTree").then((result) => {
          const tree = cdpFrameTree(result.frameTree);
          event("Page.frameNavigated", { frame: tree.frame, type: "Navigation" });
        }, () => {});
      }
    }

    function fromTargets(message) {
      const params = message.params || {};
      switch (message.method) {
        case "Target.targetCreated": {
          const info = params.targetInfo || {};
          if (info.type !== "page") return;
          // Attached before WebKit had a page (a new connection after a crash): the page's first target is the one.
          if (!pageTarget && !info.isProvisional) return attach(info.targetId);
          // A provisional page (the next process) gets the same domains before it commits, as WebKit's UI does.
          if (info.isProvisional) for (const domain of webkitEnabled) page(`${domain}.enable`, {}, info.targetId).catch(() => {});
          if (info.isPaused) top("Target.resume", { targetId: info.targetId }).catch(() => {});
          return;
        }
        case "Target.didCommitProvisionalTarget":
          if (params.oldTargetId === pageTarget || !pageTarget) {
            pageTarget = params.newTargetId;
            stopProbe();
            if (enabled.has("Runtime")) clearContexts();
            resetDocument();
            targetChanged();
          }
          return;
        case "Target.targetDestroyed":
          if (params.targetId === pageTarget) pageTarget = null;
          return;
      }
    }

    function fromPage(message, target) {
      if (target !== pageTarget) return;
      const handle = events[message.method];
      if (handle) handle(message.params || {});
    }

    // MARK: Page

    function cdpFrame(frame) {
      const url = frame.url || "";
      const result = {
        id: frame.id,
        loaderId: frame.loaderId || "",
        url,
        domainAndRegistry: "",
        securityOrigin: frame.securityOrigin || "",
        mimeType: frame.mimeType || "text/html",
        secureContextType: /^https:|^wss:|^file:|^about:|^data:/.test(url) || /^http:\/\/(localhost|127\.0\.0\.1)(:|\/|$)/.test(url) ? "Secure" : "InsecureScheme",
        crossOriginIsolatedContextType: "NotIsolated",
        gatedAPIFeatures: [],
      };
      if (frame.parentId) result.parentId = frame.parentId;
      if (frame.name) result.name = frame.name;
      return result;
    }

    const RESOURCE_TYPES = { StyleSheet: "Stylesheet", Beacon: "Ping" };

    function cdpFrameTree(tree) {
      const frame = cdpFrame(tree.frame);
      frames.set(frame.id, frame);
      if (!frame.parentId) mainFrameId = frame.id;
      const result = {
        frame,
        resources: (tree.resources || []).map((resource) => {
          const item = { url: resource.url, type: RESOURCE_TYPES[resource.type] || resource.type || "Other", mimeType: resource.mimeType || "" };
          if (resource.failed) item.failed = true;
          if (resource.canceled) item.canceled = true;
          return item;
        }),
      };
      if (tree.childFrames && tree.childFrames.length) result.childFrames = tree.childFrames.map(cdpFrameTree);
      return result;
    }

    // MARK: Runtime

    const SUBTYPES_CDP_KNOWS = new Set(["array", "null", "node", "regexp", "date", "map", "set", "weakmap", "weakset",
      "iterator", "generator", "error", "proxy", "promise", "typedarray", "arraybuffer", "dataview", "weakref"]);
    const UNSERIALIZABLE = new Set(["NaN", "Infinity", "-Infinity", "-0"]);

    /// WebKit says "Array" and gives the size apart; CDP says "Array(2)", as the frontend shows it.
    function describe(object) {
      const description = object.description;
      if (description === undefined || typeof object.size !== "number" || /\(\d+\)$/.test(description)) return description;
      return ["array", "map", "set", "weakmap", "weakset"].includes(object.subtype) ? `${description}(${object.size})` : description;
    }

    function remoteObject(object) {
      if (!object) return object;
      const result = { type: object.type };
      if (object.subtype && SUBTYPES_CDP_KNOWS.has(object.subtype)) result.subtype = object.subtype;
      if (object.className) result.className = object.className;
      if (object.description !== undefined) result.description = describe(object);
      if (object.objectId) result.objectId = object.objectId;
      if (object.type === "bigint") result.unserializableValue = object.description;
      else if (object.type === "number" && object.value === undefined && UNSERIALIZABLE.has(object.description)) result.unserializableValue = object.description;
      else if ("value" in object) result.value = object.value;
      if (object.preview) result.preview = objectPreview(object.preview);
      return result;
    }

    function objectPreview(preview) {
      const result = { type: preview.type, overflow: !!preview.overflow, properties: (preview.properties || []).map(propertyPreview) };
      if (preview.subtype && SUBTYPES_CDP_KNOWS.has(preview.subtype)) result.subtype = preview.subtype;
      if (preview.description !== undefined) result.description = describe(preview);
      if (preview.entries) {
        result.entries = preview.entries.map((entry) => {
          const item = { value: objectPreview(entry.value) };
          if (entry.key) item.key = objectPreview(entry.key);
          return item;
        });
      }
      return result;
    }

    function propertyPreview(property) {
      const result = { name: property.name, type: property.type };
      if (property.subtype && SUBTYPES_CDP_KNOWS.has(property.subtype)) result.subtype = property.subtype;
      if (property.value !== undefined) result.value = property.value;
      if (property.valuePreview) {
        result.valuePreview = objectPreview(property.valuePreview);
        if (result.value === undefined) result.value = result.valuePreview.description;
      }
      return result;
    }

    function evaluation(result) {
      const answer = { result: remoteObject(result.result) };
      if (result.wasThrown) {
        exceptionId += 1;
        answer.exceptionDetails = {
          exceptionId,
          text: "Uncaught",
          lineNumber: 0,
          columnNumber: 0,
          exception: answer.result,
        };
      }
      return answer;
    }

    function contextIdFrom(params) {
      if (typeof params.contextId === "number") return params.contextId;
      if (typeof params.uniqueContextId === "string") {
        const id = Number(params.uniqueContextId.split(":").pop());
        if (Number.isFinite(id)) return id;
      }
      return undefined;
    }

    function cdpContext(context) {
      const frame = frames.get(context.frameId);
      const isDefault = context.type === "normal";
      return {
        id: context.id,
        origin: frame ? frame.securityOrigin : "",
        name: isDefault ? "" : (context.name || ""),
        uniqueId: `${pageTarget}:${context.id}`,
        auxData: { isDefault, type: isDefault ? "default" : "isolated", frameId: context.frameId },
      };
    }

    function clearContexts() {
      contexts.clear();
      event("Runtime.executionContextsCleared", {});
    }

    function defaultContextId() {
      for (const context of contexts.values()) {
        if (context.auxData.isDefault && context.auxData.frameId === mainFrameId) return context.id;
      }
      const first = contexts.values().next().value;
      return first ? first.id : 0;
    }

    // MARK: Console

    const CONSOLE_TYPES = { log: "log", dir: "dir", dirxml: "dirxml", table: "table", trace: "trace", clear: "clear",
      startGroup: "startGroup", startGroupCollapsed: "startGroupCollapsed", endGroup: "endGroup", assert: "assert",
      timing: "timeEnd", profile: "profile", profileEnd: "profileEnd", image: "log" };
    const LOG_LEVELS = { log: "info", info: "info", warning: "warning", error: "error", debug: "verbose" };
    const LOG_SOURCES = { xml: "xml", javascript: "javascript", network: "network", storage: "storage",
      rendering: "rendering", security: "security", "console-api": "other" };

    function milliseconds(timestamp) {
      if (typeof timestamp !== "number") return Date.now();
      return timestamp < 1e11 ? timestamp * 1000 : timestamp;
    }

    function stackTrace(trace) {
      const frames = trace && (trace.callFrames || (Array.isArray(trace) ? trace : null));
      if (!frames || !frames.length) return undefined;
      return {
        callFrames: frames.map((frame) => ({
          functionName: frame.functionName || "",
          scriptId: String(frame.scriptId || "0"),
          url: frame.url || "",
          lineNumber: Math.max(0, (frame.lineNumber || 1) - 1),
          columnNumber: Math.max(0, (frame.columnNumber || 1) - 1),
        })),
      };
    }

    function consoleEvent(message) {
      const timestamp = milliseconds(message.timestamp);
      const trace = stackTrace(message.stackTrace);
      if (message.source === "console-api") {
        if (!enabled.has("Runtime")) return null;
        let type = CONSOLE_TYPES[message.type] || "log";
        if (message.type === "log" || !message.type) {
          type = { log: "log", info: "info", warning: "warning", error: "error", debug: "debug" }[message.level] || "log";
        }
        const args = (message.parameters && message.parameters.length)
          ? message.parameters.map(remoteObject)
          : [{ type: "string", value: message.text || "" }];
        const params = { type, args, executionContextId: defaultContextId(), timestamp };
        if (trace) params.stackTrace = trace;
        return { method: "Runtime.consoleAPICalled", params };
      }
      if (message.source === "javascript" && message.level === "error") {
        if (!enabled.has("Runtime")) return null;
        exceptionId += 1;
        const first = trace && trace.callFrames[0];
        const details = {
          exceptionId,
          text: message.text || "Uncaught",
          lineNumber: first ? first.lineNumber : Math.max(0, (message.line || 1) - 1),
          columnNumber: first ? first.columnNumber : Math.max(0, (message.column || 1) - 1),
          executionContextId: defaultContextId(),
        };
        if (message.url) details.url = message.url;
        if (trace) details.stackTrace = trace;
        return { method: "Runtime.exceptionThrown", params: { timestamp, exceptionDetails: details } };
      }
      if (!enabled.has("Log")) return null;
      const entry = {
        source: LOG_SOURCES[message.source] || "other",
        level: LOG_LEVELS[message.level] || "info",
        text: message.text || "",
        timestamp,
      };
      if (message.url) entry.url = message.url;
      if (message.line) entry.lineNumber = message.line - 1;
      if (trace) entry.stackTrace = trace;
      if (message.networkRequestId) entry.networkRequestId = message.networkRequestId;
      return { method: "Log.entryAdded", params: { entry } };
    }

    // MARK: DOM

    /// WebKit leaves these empty.
    const NODE_NAMES = { 3: "#text", 4: "#cdata-section", 8: "#comment", 9: "#document", 11: "#document-fragment" };

    /// WebKit's node, as CDP's. WebKit has no backend node ids: its node ids last as long as the document, so they're
    /// both. Every node passed on is remembered (without its children), for DOM.describeNode.
    function cdpNode(node) {
      const result = {
        nodeId: node.nodeId,
        backendNodeId: node.nodeId,
        nodeType: node.nodeType,
        nodeName: node.nodeName || NODE_NAMES[node.nodeType] || "",
        localName: node.localName || "",
        nodeValue: node.nodeValue || "",
      };
      if (typeof node.childNodeCount === "number") result.childNodeCount = node.childNodeCount;
      if (node.attributes) result.attributes = node.attributes;
      for (const key of ["documentURL", "baseURL", "publicId", "systemId", "xmlVersion", "name", "value"]) {
        if (node[key] !== undefined) result[key] = node[key];
      }
      // WebKit names every node's own frame; CDP names only the frame a frame owner holds.
      if (node.contentDocument && node.contentDocument.frameId) result.frameId = node.contentDocument.frameId;
      if (node.pseudoType) result.pseudoType = node.pseudoType;
      if (node.shadowRootType) result.shadowRootType = node.shadowRootType;
      if (node.nodeType === 9) result.compatibilityMode = "NoQuirksMode";
      nodes.set(node.nodeId, Object.assign({}, result));
      if (node.children) result.children = node.children.map(cdpNode);
      if (node.contentDocument) result.contentDocument = cdpNode(node.contentDocument);
      if (node.shadowRoots && node.shadowRoots.length) result.shadowRoots = node.shadowRoots.map(cdpNode);
      if (node.templateContent) result.templateContent = cdpNode(node.templateContent);
      if (node.pseudoElements && node.pseudoElements.length) result.pseudoElements = node.pseudoElements.map(cdpNode);
      return result;
    }

    /// A new target, with nodes of its own: the frontend's nodes are gone, and it asks for the document again.
    function resetDocument() {
      nodes.clear();
      if (!documentRequested) return;
      documentRequested = false;
      if (enabled.has("DOM") && domains.dom) event("DOM.documentUpdated", {});
    }

    /// The node a command is about, by any of the ways CDP names one.
    function nodeIdFrom(params) {
      if (typeof params.nodeId === "number" && params.nodeId) return Promise.resolve(params.nodeId);
      if (typeof params.backendNodeId === "number" && params.backendNodeId) return Promise.resolve(params.backendNodeId);
      if (params.objectId) return page("DOM.requestNode", { objectId: params.objectId }).then((result) => result.nodeId);
      return Promise.reject(new BackendError(SERVER_ERROR, "Either nodeId, backendNodeId or objectId must be specified"));
    }

    /// A DOM command WebKit has as it is, about one node.
    function onNode(method, extra) {
      return (params) => nodeIdFrom(params).then((nodeId) => {
        const request = { nodeId };
        for (const key of extra || []) if (params[key] !== undefined) request[key] = params[key];
        return page(method, request);
      });
    }

    function highlightConfig(config) {
      const result = { showInfo: !!(config && config.showInfo) };
      for (const key of ["contentColor", "paddingColor", "borderColor", "marginColor"]) {
        if (config && config[key]) result[key] = config[key];
      }
      return result;
    }

    /// Runs `declaration` on the node, in its page, for what WebKit has no command for.
    function callOnNode(params, declaration) {
      return nodeIdFrom(params)
        .then((nodeId) => page("DOM.resolveNode", { nodeId, objectGroup: "mn-dom" }))
        .then((resolved) => page("Runtime.callFunctionOn", {
          objectId: resolved.object.objectId,
          functionDeclaration: declaration,
          returnByValue: true,
        }).then((result) => {
          page("Runtime.releaseObject", { objectId: resolved.object.objectId }).catch(() => {});
          if (result.wasThrown) throw new BackendError(SERVER_ERROR, String(result.result && result.result.description));
          return result.result.value;
        }));
    }

    const BOX_MODEL = `function () {
      const style = getComputedStyle(this);
      const rect = this.getBoundingClientRect();
      const px = (name) => parseFloat(style[name]) || 0;
      const quad = (left, top, right, bottom) => [left, top, right, top, right, bottom, left, bottom];
      const x = rect.left, y = rect.top;
      const border = quad(x, y, x + rect.width, y + rect.height);
      const padding = quad(x + px("borderLeftWidth"), y + px("borderTopWidth"), x + rect.width - px("borderRightWidth"), y + rect.height - px("borderBottomWidth"));
      const content = quad(padding[0] + px("paddingLeft"), padding[1] + px("paddingTop"), padding[2] - px("paddingRight"), padding[5] - px("paddingBottom"));
      const margin = quad(x - px("marginLeft"), y - px("marginTop"), x + rect.width + px("marginRight"), y + rect.height + px("marginBottom"));
      return { content, padding, border, margin, width: Math.round(rect.width), height: Math.round(rect.height) };
    }`;

    // MARK: Handlers, by CDP method

    const handlers = {
      "Page.enable": () => { enabled.add("Page"); return enableOnPage("Page").then(() => ({})); },
      "Page.disable": () => { enabled.delete("Page"); return {}; },
      "Page.getResourceTree": () => page("Page.getResourceTree").then((result) => ({ frameTree: cdpFrameTree(result.frameTree) })),
      "Page.getResourceContent": (params) => page("Page.getResourceContent", { frameId: params.frameId, url: params.url }),
      "Page.reload": (params) => page("Page.reload", { ignoreCache: !!params.ignoreCache }).then(() => ({})),
      "Page.navigate": (params) => page("Runtime.evaluate", { expression: `location.href = ${JSON.stringify(params.url)}` })
        .then(() => ({ frameId: mainFrameId || "", loaderId: "" })),
      "Page.getNavigationHistory": () => {
        const frame = frames.get(mainFrameId);
        const url = frame ? frame.url : "";
        return { currentIndex: 0, entries: [{ id: 0, url, userTypedURL: url, title: "", transitionType: "typed" }] };
      },
      "Page.getFrameTree": () => page("Page.getResourceTree").then((result) => {
        const strip = (tree) => {
          const item = { frame: tree.frame };
          if (tree.childFrames) item.childFrames = tree.childFrames.map(strip);
          return item;
        };
        return { frameTree: strip(cdpFrameTree(result.frameTree)) };
      }),
      "Storage.getStorageKey": (params) => {
        const frame = frames.get(params.frameId || mainFrameId);
        const origin = frame && frame.securityOrigin;
        if (!origin || origin === "null") return Promise.reject(new BackendError(SERVER_ERROR, "Frame has no storage key"));
        return { storageKey: `${origin}/` };
      },
      "Emulation.setEmulatedMedia": (params) => page("Page.setEmulatedMedia", { media: params.media || "" }).then(() => ({})),

      "Runtime.enable": () => {
        enabled.add("Runtime");
        const steps = [enableOnPage("Runtime")];
        if (domains.console) steps.push(enableOnPage("Console"));
        return Promise.all(steps).then(() => ({}));
      },
      "Runtime.disable": () => { enabled.delete("Runtime"); return {}; },
      "Runtime.evaluate": (params) => {
        // Eager evaluation as you type: WebKit can't promise no side effects, so nothing runs.
        if (params.throwOnSideEffect) return Promise.reject(new BackendError(SERVER_ERROR, "Side-effect-free evaluation isn't available"));
        const request = { expression: params.expression };
        const contextId = contextIdFrom(params);
        if (contextId !== undefined) request.contextId = contextId;
        if (params.objectGroup) request.objectGroup = params.objectGroup;
        if (params.includeCommandLineAPI) request.includeCommandLineAPI = true;
        if (params.silent) request.doNotPauseOnExceptionsAndMuteConsole = true;
        if (params.returnByValue) request.returnByValue = true;
        if (params.generatePreview) request.generatePreview = true;
        if (params.userGesture) request.emulateUserGesture = true;
        return page("Runtime.evaluate", request, undefined, LONG).then((result) => {
          const objectId = result.result && result.result.objectId;
          if (params.awaitPromise && !result.wasThrown && objectId && result.result.className === "Promise") {
            return page("Runtime.awaitPromise", { promiseObjectId: objectId, returnByValue: !!params.returnByValue, generatePreview: !!params.generatePreview }, undefined, LONG);
          }
          return result;
        }).then(evaluation);
      },
      "Runtime.callFunctionOn": (params) => {
        const call = (objectId) => {
          const request = { objectId, functionDeclaration: params.functionDeclaration };
          if (params.arguments) {
            request.arguments = params.arguments.map((argument) => {
              if (argument.objectId) return { objectId: argument.objectId };
              if (argument.unserializableValue !== undefined) return { value: Number(argument.unserializableValue) };
              return { value: argument.value };
            });
          }
          if (params.silent) request.doNotPauseOnExceptionsAndMuteConsole = true;
          if (params.returnByValue) request.returnByValue = true;
          if (params.generatePreview) request.generatePreview = true;
          if (params.userGesture) request.emulateUserGesture = true;
          if (params.awaitPromise) request.awaitPromise = true;
          return page("Runtime.callFunctionOn", request, undefined, LONG).then(evaluation);
        };
        if (params.objectId) return call(params.objectId);
        // No object: call it with the context's global object as `this`, which WebKit needs an object for.
        const request = { expression: "globalThis", objectGroup: params.objectGroup || "mn-call" };
        const contextId = typeof params.executionContextId === "number" ? params.executionContextId : contextIdFrom(params);
        if (contextId !== undefined) request.contextId = contextId;
        return page("Runtime.evaluate", request).then((result) => call(result.result.objectId));
      },
      "Runtime.getProperties": (params) => {
        const request = { objectId: params.objectId };
        if (params.ownProperties) request.ownProperties = true;
        if (params.generatePreview) request.generatePreview = true;
        return page("Runtime.getProperties", request).then((result) => {
          let properties = (result.properties || []).map((property) => {
            const item = { name: property.name, configurable: !!property.configurable, enumerable: !!property.enumerable };
            if (property.value) item.value = remoteObject(property.value);
            if (property.get) item.get = remoteObject(property.get);
            if (property.set) item.set = remoteObject(property.set);
            if (property.writable !== undefined) item.writable = property.writable;
            if (property.wasThrown) item.wasThrown = true;
            if (property.isOwn !== undefined) item.isOwn = property.isOwn;
            if (property.symbol) item.symbol = remoteObject(property.symbol);
            return item;
          });
          if (params.accessorPropertiesOnly) properties = properties.filter((property) => property.get || property.set);
          const answer = { result: properties };
          if (result.internalProperties) {
            answer.internalProperties = result.internalProperties.map((property) => ({ name: property.name, value: remoteObject(property.value) }));
          }
          return answer;
        });
      },
      "Runtime.awaitPromise": (params) => page("Runtime.awaitPromise", {
        promiseObjectId: params.promiseObjectId, returnByValue: !!params.returnByValue, generatePreview: !!params.generatePreview,
      }, undefined, LONG).then(evaluation),
      "Runtime.releaseObject": (params) => page("Runtime.releaseObject", { objectId: params.objectId }).then(() => ({})),
      "Runtime.releaseObjectGroup": (params) => page("Runtime.releaseObjectGroup", { objectGroup: params.objectGroup }).then(() => ({})),
      "Runtime.compileScript": (params) => page("Runtime.parse", { source: params.expression }).then((result) => {
        if (result.result === "none") return {};
        exceptionId += 1;
        const start = (result.range && result.range.startOffset) || 0;
        return { exceptionDetails: { exceptionId, text: result.message || "SyntaxError", lineNumber: 0, columnNumber: start } };
      }),
      "Runtime.discardConsoleEntries": () => page("Console.clearMessages").then(() => ({})),

      "DOM.getDocument": () => {
        enabled.add("DOM");
        return page("DOM.getDocument").then((result) => {
          nodes.clear();
          documentRequested = true;
          return { root: cdpNode(result.root) };
        });
      },
      "DOM.requestChildNodes": (params) => {
        const request = { nodeId: params.nodeId };
        if (typeof params.depth === "number") request.depth = params.depth;
        return page("DOM.requestChildNodes", request).then(() => ({}));
      },
      "DOM.describeNode": (params) => nodeIdFrom(params).then((nodeId) => {
        const node = nodes.get(nodeId);
        if (!node) throw new BackendError(SERVER_ERROR, "Could not find node with given id");
        return { node: Object.assign({}, node) };
      }),
      "DOM.resolveNode": (params) => nodeIdFrom(params).then((nodeId) => {
        const request = { nodeId };
        if (params.objectGroup) request.objectGroup = params.objectGroup;
        return page("DOM.resolveNode", request).then((result) => ({ object: remoteObject(result.object) }));
      }),
      "DOM.requestNode": (params) => page("DOM.requestNode", { objectId: params.objectId }),
      "DOM.pushNodesByBackendIdsToFrontend": (params) => ({
        nodeIds: (params.backendNodeIds || []).map((id) => (nodes.has(id) ? id : 0)),
      }),
      "DOM.pushNodeByPathToFrontend": (params) => page("DOM.pushNodeByPathToFrontend", { path: params.path }),
      "DOM.getOuterHTML": onNode("DOM.getOuterHTML"),
      "DOM.setOuterHTML": onNode("DOM.setOuterHTML", ["outerHTML"]),
      "DOM.getAttributes": onNode("DOM.getAttributes"),
      "DOM.setAttributeValue": onNode("DOM.setAttributeValue", ["name", "value"]),
      "DOM.setAttributesAsText": onNode("DOM.setAttributesAsText", ["text", "name"]),
      "DOM.removeAttribute": onNode("DOM.removeAttribute", ["name"]),
      "DOM.setNodeValue": onNode("DOM.setNodeValue", ["value"]),
      "DOM.setNodeName": onNode("DOM.setNodeName", ["name"]),
      "DOM.removeNode": onNode("DOM.removeNode"),
      "DOM.focus": onNode("DOM.focus"),
      "DOM.setInspectedNode": onNode("DOM.setInspectedNode"),
      "DOM.querySelector": onNode("DOM.querySelector", ["selector"]),
      "DOM.querySelectorAll": onNode("DOM.querySelectorAll", ["selector"]),
      "DOM.moveTo": (params) => {
        const request = { nodeId: params.nodeId, targetNodeId: params.targetNodeId };
        if (params.insertBeforeNodeId) request.insertBeforeNodeId = params.insertBeforeNodeId;
        return page("DOM.moveTo", request);
      },
      "DOM.undo": () => page("DOM.undo").then(() => ({})),
      "DOM.redo": () => page("DOM.redo").then(() => ({})),
      "DOM.markUndoableState": () => page("DOM.markUndoableState").then(() => ({})),
      "DOM.performSearch": (params) => page("DOM.performSearch", { query: params.query }),
      "DOM.getSearchResults": (params) => page("DOM.getSearchResults", { searchId: params.searchId, fromIndex: params.fromIndex, toIndex: params.toIndex }),
      "DOM.discardSearchResults": (params) => page("DOM.discardSearchResults", { searchId: params.searchId }).then(() => ({})),
      "DOM.getBoxModel": (params) => callOnNode(params, BOX_MODEL).then((model) => ({ model })),
      "DOM.getContentQuads": (params) => callOnNode(params, BOX_MODEL).then((model) => ({ quads: [model.border] })),
      "DOM.scrollIntoViewIfNeeded": (params) => callOnNode(params, "function () { if (this.scrollIntoViewIfNeeded) this.scrollIntoViewIfNeeded(true); else this.scrollIntoView(); }").then(() => ({})),
      "DOM.getNodeForLocation": (params) => page("Runtime.evaluate", {
        expression: `document.elementFromPoint(${Number(params.x) || 0}, ${Number(params.y) || 0})`,
        objectGroup: "mn-dom",
      }).then((result) => {
        if (!result.result || !result.result.objectId) throw new BackendError(SERVER_ERROR, "No node found at given location");
        return page("DOM.requestNode", { objectId: result.result.objectId });
      }).then((result) => ({ backendNodeId: result.nodeId, nodeId: result.nodeId, frameId: mainFrameId || "" })),

      "Overlay.highlightNode": (params) => {
        const request = { highlightConfig: highlightConfig(params.highlightConfig) };
        if (params.objectId) request.objectId = params.objectId;
        else request.nodeId = params.nodeId || params.backendNodeId;
        return page("DOM.highlightNode", request).then(() => ({}));
      },
      "Overlay.hideHighlight": () => page("DOM.hideHighlight").then(() => ({})),
      "Overlay.setInspectMode": (params) => {
        const request = { enabled: params.mode !== "none" };
        inspectMode = request.enabled;
        if (request.enabled) request.highlightConfig = highlightConfig(params.highlightConfig);
        return page("DOM.setInspectModeEnabled", request).then(() => ({}));
      },
      "Overlay.highlightRect": (params) => {
        const request = { x: params.x, y: params.y, width: params.width, height: params.height };
        if (params.color) request.color = params.color;
        if (params.outlineColor) request.outlineColor = params.outlineColor;
        return page("DOM.highlightRect", request).then(() => ({}));
      },
      "Overlay.highlightFrame": (params) => {
        const request = { frameId: params.frameId };
        if (params.contentColor) request.contentColor = params.contentColor;
        if (params.contentOutlineColor) request.contentOutlineColor = params.contentOutlineColor;
        return page("DOM.highlightFrame", request).then(() => ({}));
      },

      "Log.enable": () => { enabled.add("Log"); return enableOnPage("Console").then(() => ({})); },
      "Log.disable": () => { enabled.delete("Log"); return {}; },
      "Log.clear": () => page("Console.clearMessages").then(() => ({})),
    };

    // MARK: Events, by WebKit method

    /// DOM events are for the document the frontend asked for: WebKit's own interface may have asked for one earlier.
    function domEvents() { return domains.dom && enabled.has("DOM") && documentRequested; }

    const events = {
      "Debugger.paused": () => { paused = true; },
      "Debugger.resumed": () => { paused = false; },
      "Page.frameNavigated": (params) => {
        if (!domains.page) return;
        const frame = cdpFrame(params.frame);
        frames.set(frame.id, frame);
        if (!frame.parentId) {
          mainFrameId = frame.id;
          if (enabled.has("Runtime") && domains.runtime) clearContexts();
        }
        if (enabled.has("Page")) event("Page.frameNavigated", { frame, type: "Navigation" });
      },
      "Page.frameDetached": (params) => {
        frames.delete(params.frameId);
        if (enabled.has("Page") && domains.page) event("Page.frameDetached", { frameId: params.frameId, reason: "remove" });
      },
      "Page.domContentEventFired": (params) => {
        if (enabled.has("Page") && domains.page) event("Page.domContentEventFired", { timestamp: params.timestamp });
      },
      "Page.loadEventFired": (params) => {
        if (enabled.has("Page") && domains.page) event("Page.loadEventFired", { timestamp: params.timestamp });
      },
      "Runtime.executionContextCreated": (params) => {
        // WebKit's own internal worlds stay out of sight; Mn's and extensions' worlds show, as in WebKit's inspector.
        if (!enabled.has("Runtime") || !domains.runtime || params.context.type === "internal") return;
        const context = cdpContext(params.context);
        contexts.set(context.id, context);
        event("Runtime.executionContextCreated", { context });
      },
      "DOM.documentUpdated": () => {
        if (!domEvents()) return;
        nodes.clear();
        documentRequested = false;
        event("DOM.documentUpdated", {});
      },
      "DOM.setChildNodes": (params) => {
        if (domEvents()) event("DOM.setChildNodes", { parentId: params.parentId, nodes: (params.nodes || []).map(cdpNode) });
      },
      "DOM.childNodeInserted": (params) => {
        if (domEvents()) event("DOM.childNodeInserted", { parentNodeId: params.parentNodeId, previousNodeId: params.previousNodeId || 0, node: cdpNode(params.node) });
      },
      "DOM.childNodeRemoved": (params) => {
        if (!domEvents()) return;
        nodes.delete(params.nodeId);
        event("DOM.childNodeRemoved", { parentNodeId: params.parentNodeId, nodeId: params.nodeId });
      },
      "DOM.childNodeCountUpdated": (params) => { if (domEvents()) event("DOM.childNodeCountUpdated", params); },
      "DOM.attributeModified": (params) => { if (domEvents()) event("DOM.attributeModified", params); },
      "DOM.attributeRemoved": (params) => { if (domEvents()) event("DOM.attributeRemoved", params); },
      "DOM.characterDataModified": (params) => { if (domEvents()) event("DOM.characterDataModified", params); },
      "DOM.inlineStyleInvalidated": (params) => { if (domEvents()) event("DOM.inlineStyleInvalidated", params); },
      "DOM.shadowRootPushed": (params) => { if (domEvents()) event("DOM.shadowRootPushed", { hostId: params.hostId, root: cdpNode(params.root) }); },
      "DOM.shadowRootPopped": (params) => { if (domEvents()) event("DOM.shadowRootPopped", params); },
      "DOM.pseudoElementAdded": (params) => {
        if (domEvents()) event("DOM.pseudoElementAdded", { parentId: params.parentId, pseudoElement: cdpNode(params.pseudoElement) });
      },
      "DOM.pseudoElementRemoved": (params) => { if (domEvents()) event("DOM.pseudoElementRemoved", params); },
      "DOM.inspect": (params) => {
        if (domEvents()) event("Overlay.inspectNodeRequested", { backendNodeId: params.nodeId });
      },
      // WebKit's picker, and the console's inspect(), both end here: a node picked in the page goes to Elements as the
      // picker's; anything else is the console's.
      "Inspector.inspect": (params) => {
        const object = params.object || {};
        if (inspectMode && object.subtype === "node" && object.objectId && domains.dom && enabled.has("DOM")) {
          inspectMode = false;
          page("DOM.requestNode", { objectId: object.objectId }).then((result) => {
            event("Overlay.inspectNodeRequested", { backendNodeId: result.nodeId });
          }, () => {});
          return;
        }
        if (enabled.has("Runtime") && domains.runtime) {
          event("Runtime.inspectRequested", { object: remoteObject(object), hints: params.hints || {}, executionContextId: defaultContextId() });
        }
      },

      "Console.messageAdded": (params) => {
        if (!domains.console) return;
        const translated = consoleEvent(params.message || {});
        lastConsoleEvent = translated;
        if (translated) event(translated.method, translated.params);
      },
      "Console.messageRepeatCountUpdated": () => {
        // CDP has no repeat count: the frontend folds identical messages itself, so the message comes again.
        if (lastConsoleEvent && domains.console) event(lastConsoleEvent.method, lastConsoleEvent.params);
      },
    };

    function dispose() {
      clearTimeout(heartbeatTimer);
      heartbeatTimer = null;
      stopProbe();
    }

    return {
      fromFrontend,
      fromBackend,
      attach,
      dispose,
      probeNow,
      get busy() { return busy; },
      get pageTarget() { return pageTarget; },
      get domains() { return Object.assign({}, domains); },
    };
  }

  class BackendError extends Error {
    constructor(code, message) { super(message); this.code = code; }
  }

  return { createTranslator, DEFAULT_DOMAINS };
});
