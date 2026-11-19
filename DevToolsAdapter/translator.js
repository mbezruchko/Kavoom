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
    network: true,
    css: true,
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
    "Overlay.setShowGridOverlays": "css",
    "Overlay.setShowFlexOverlays": "css",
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
    "Network.setAttachDebugStack": {},
    "Network.overrideNetworkState": {},
    "Network.enableReportingApi": {},
    "Network.setCookieControls": {},
    "CSS.trackComputedStyleUpdatesForNode": {},
    "CSS.getMediaQueries": { medias: [] },
    "CSS.getEnvironmentVariables": { environmentVariables: {} },
    "CSS.setLocalFontsEnabled": {},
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
    const requests = new Map(); // request id -> {type, postData, encoded}: what CDP asks for later that WebKit said once
    const provisional = new Set(); // page targets not yet committed: their network events count (the navigation itself)
    const styleSheets = new Map(); // style sheet id -> CDP header, for sheets the frontend has been told about
    const editable = new Map(); // style sheet id -> {styles, rules, groupings}: WebKit's ids by CDP's source ranges
    let computedTracking = false; // the frontend tracks computed style changes (layout badges)
    const changedNodes = new Set(); // nodes whose style may have changed since the frontend last asked
    let gridOverlays = new Set(); // nodes with WebKit's grid overlay on
    let flexOverlays = new Set();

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
      if (target || how.retried || namesOldTarget(params)) return answer;
      return answer.catch((error) => {
        if (!/Missing target/.test(error.message)) throw error;
        return nextTarget(to, error).then(() => page(method, againOnNewTarget(params), undefined, Object.assign({}, how, { retried: true })));
      });
    }

    /// Ids WebKit hands out per target: on the next target the same number can be another node or object, so a command
    /// naming one is never sent there again.
    const PER_TARGET_IDS = ["nodeId", "targetNodeId", "insertBeforeNodeId", "nodeIds", "objectId", "promiseObjectId",
      "searchId", "requestId", "styleSheetId", "eventListenerId"];

    function namesOldTarget(params) {
      return !!params && PER_TARGET_IDS.some((key) => params[key] !== undefined);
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
      const handler = flag && domains[flag] ? handlers[command.method] : undefined;
      // A method doing another domain's work, with that domain off, is answered as before it was done.
      if (!handler && command.method in LOCAL_ANSWERS && domains[FLAG_OF_DOMAIN[domain]]) return reply(command, LOCAL_ANSWERS[command.method]);
      if (!handler) return fail(command, NOT_FOUND, `'${command.method}' wasn't found`);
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
      // New targets wait, as WebKit's own interface has them wait, until their domains are on: a navigation to another
      // process would otherwise load its document before Network is on there.
      top("Target.setPauseOnStart", { pauseOnStart: true }).catch(() => {});
      for (const domain of WEBKIT_DOMAINS_TO_RESET) page(`${domain}.disable`, {}).catch(() => {});
      resetDocument();
      if (!webkitEnabled.size) return;
      if (enabled.has("Runtime") && domains.runtime) clearContexts();
      for (const domain of webkitEnabled) page(`${domain}.enable`, {}).catch(() => {});
      refreshStyleSheets();
      if (enabled.has("Page") && domains.page) {
        page("Page.getResourceTree").then((result) => {
          if (!result.frameTree) return;
          const tree = cdpFrameTree(result.frameTree);
          event("Page.frameNavigated", { frame: tree.frame, type: "Navigation" });
        }).catch(() => {});
      }
    }

    function fromTargets(message) {
      const params = message.params || {};
      switch (message.method) {
        case "Target.targetCreated": {
          const info = params.targetInfo || {};
          const resume = () => { if (info.isPaused) top("Target.resume", { targetId: info.targetId }).catch(() => {}); };
          // Workers aren't the frontend's yet: they go on at once.
          if (info.type !== "page") return resume();
          // Attached before WebKit had a page (a new connection after a crash): the page's first target is the one.
          if (!pageTarget && !info.isProvisional) {
            attach(info.targetId);
            return resume();
          }
          // A provisional page (the next process) gets the same domains before it commits, then goes on, as in
          // WebKit's own interface: the commands reach it before the resume does.
          if (info.isProvisional) {
            provisional.add(info.targetId);
            // Whatever goes wrong setting it up, the target goes on: a paused one would hang the tab.
            try {
              for (const domain of webkitEnabled) page(`${domain}.enable`, {}, info.targetId).catch(() => {});
            } catch (error) {
              resume();
              throw error;
            }
          }
          return resume();
        }
        case "Target.didCommitProvisionalTarget":
          provisional.delete(params.newTargetId);
          if (params.oldTargetId === pageTarget || !pageTarget) {
            pageTarget = params.newTargetId;
            stopProbe();
            if (enabled.has("Runtime")) clearContexts();
            resetDocument();
            refreshStyleSheets();
            targetChanged();
          }
          return;
        case "Target.targetDestroyed":
          provisional.delete(params.targetId);
          if (params.targetId === pageTarget) pageTarget = null;
          return;
      }
    }

    function fromPage(message, target) {
      // A navigation to another process loads its document in the provisional target, before it commits.
      const navigating = provisional.has(target) && typeof message.method === "string" && message.method.startsWith("Network.");
      if (target !== pageTarget && !navigating) return;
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
      if (node.pseudoType) {
        result.pseudoType = node.pseudoType;
        // WebKit names a pseudo-element's node `<pseudo>`; CDP names it for what it is.
        result.nodeName = result.localName = `::${node.pseudoType}`;
      }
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
      styleSheets.clear();
      editable.clear();
      changedNodes.clear();
      gridOverlays = new Set();
      flexOverlays = new Set();
      if (!documentRequested) return;
      documentRequested = false;
      if (enabled.has("DOM") && domains.dom) event("DOM.documentUpdated", {});
    }

    /// Calls `use` with the node a command is about, by any of the ways CDP names one. Named by id, at once, so the
    /// command goes to WebKit in the order the frontend sent it; named by object, once WebKit has said which node.
    function withNode(params, use) {
      if (typeof params.nodeId === "number" && params.nodeId) return use(params.nodeId);
      if (typeof params.backendNodeId === "number" && params.backendNodeId) return use(params.backendNodeId);
      if (params.objectId) return page("DOM.requestNode", { objectId: params.objectId }).then((result) => use(result.nodeId));
      return Promise.reject(new BackendError(SERVER_ERROR, "Either nodeId, backendNodeId or objectId must be specified"));
    }

    /// A DOM command WebKit has as it is, about one node.
    function onNode(method, extra) {
      return (params) => withNode(params, (nodeId) => {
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
      return Promise.resolve(withNode(params, (nodeId) => page("DOM.resolveNode", { nodeId, objectGroup: "mn-dom" })))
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

    // MARK: Network

    const NETWORK_TYPES = { StyleSheet: "Stylesheet", Beacon: "Ping" };
    const networkType = (type) => NETWORK_TYPES[type] || type || "Other";

    function securityState(url) {
      if (/^(https|wss):/.test(url)) return "secure";
      if (/^(http|ws):/.test(url)) return /^(http|ws):\/\/(localhost|127\.0\.0\.1|\[::1\])(:|\/|$)/.test(url) ? "secure" : "insecure";
      return "neutral";
    }

    /// WebKit's timing: start, fetch and redirect times in seconds, the rest in milliseconds after fetchStart (0 or less
    /// when it didn't happen). CDP's: everything in milliseconds after requestTime, -1 when it didn't happen.
    function cdpTiming(timing) {
      if (!timing || typeof timing.fetchStart !== "number" && typeof timing.startTime !== "number") return undefined;
      const at = (value) => (typeof value === "number" && value > 0 ? value : -1);
      const requestTime = typeof timing.fetchStart === "number" && timing.fetchStart > 0 ? timing.fetchStart : timing.startTime;
      const sslStart = at(timing.secureConnectionStart);
      const sendStart = Math.max(0, at(timing.requestStart));
      const headers = Math.max(sendStart, at(timing.responseStart));
      return {
        requestTime,
        proxyStart: -1, proxyEnd: -1,
        dnsStart: at(timing.domainLookupStart), dnsEnd: at(timing.domainLookupEnd),
        connectStart: at(timing.connectStart), connectEnd: at(timing.connectEnd),
        sslStart, sslEnd: sslStart >= 0 ? at(timing.connectEnd) : -1,
        workerStart: -1, workerReady: -1, workerFetchStart: -1, workerRespondWithSettled: -1,
        sendStart, sendEnd: sendStart,
        pushStart: 0, pushEnd: 0,
        receiveHeadersStart: headers, receiveHeadersEnd: headers,
      };
    }

    function cdpResponse(response) {
      const url = response.url || "";
      const source = response.source || "unknown";
      const result = {
        url,
        status: response.status || 0,
        statusText: response.statusText || "",
        headers: response.headers || {},
        mimeType: response.mimeType || "",
        charset: "",
        connectionReused: false,
        connectionId: 0,
        fromDiskCache: source === "disk-cache" || source === "memory-cache",
        fromServiceWorker: source === "service-worker",
        fromPrefetchCache: false,
        encodedDataLength: 0,
        securityState: securityState(url),
      };
      if (response.requestHeaders) result.requestHeaders = response.requestHeaders;
      const timing = cdpTiming(response.timing);
      if (timing) result.timing = timing;
      if (response.security && response.security.connection && response.security.connection.protocol) {
        result.securityDetails = {
          protocol: response.security.connection.protocol,
          keyExchange: "",
          cipher: response.security.connection.cipher || "",
          certificateId: 0,
          subjectName: "",
          sanList: [],
          issuer: "",
          validFrom: 0,
          validTo: 0,
          signedCertificateTimestampList: [],
          certificateTransparencyCompliance: "unknown",
          encryptedClientHello: false,
        };
      }
      return result;
    }

    function cdpInitiator(initiator) {
      if (!initiator) return { type: "other" };
      const type = ["parser", "script", "preload", "other"].includes(initiator.type) ? initiator.type : "other";
      const result = { type };
      const trace = stackTrace(initiator.stackTrace);
      if (trace) result.stack = trace;
      if (initiator.url) result.url = initiator.url;
      if (typeof initiator.lineNumber === "number") result.lineNumber = Math.max(0, initiator.lineNumber - 1);
      if (typeof initiator.columnNumber === "number") result.columnNumber = Math.max(0, initiator.columnNumber - 1);
      return result;
    }

    function cdpRequest(request) {
      const result = {
        url: request.url,
        method: request.method || "GET",
        headers: request.headers || {},
        initialPriority: "Medium",
        referrerPolicy: request.referrerPolicy || "strict-origin-when-cross-origin",
      };
      if (typeof request.postData === "string") {
        result.hasPostData = true;
        result.postData = request.postData;
      }
      if (request.integrity) result.integrity = request.integrity;
      return result;
    }

    function cdpCookie(cookie) {
      const result = {
        name: cookie.name,
        value: cookie.value,
        domain: cookie.domain,
        path: cookie.path,
        expires: cookie.session ? -1 : (cookie.expires > 1e11 ? cookie.expires / 1000 : cookie.expires),
        size: typeof cookie.size === "number" ? cookie.size : (cookie.name || "").length + (cookie.value || "").length,
        httpOnly: !!cookie.httpOnly,
        secure: !!cookie.secure,
        session: !!cookie.session,
        priority: "Medium",
        sameParty: false,
        sourceScheme: cookie.secure ? "Secure" : "NonSecure",
        sourcePort: cookie.secure ? 443 : 80,
      };
      if (cookie.sameSite && cookie.sameSite !== "None") result.sameSite = cookie.sameSite;
      else if (cookie.sameSite === "None") result.sameSite = "None";
      return result;
    }

    function networkOn() { return domains.network && enabled.has("Network"); }

    // MARK: CSS

    const ORIGINS = { author: "regular", "user-agent": "user-agent", inspector: "inspector", user: "injected" };
    const RULE_TYPES = {
      "media-rule": "MediaRule", "media-import-rule": "MediaRule", "media-link-node": "MediaRule", "media-style-node": "MediaRule",
      "supports-rule": "SupportsRule", "container-rule": "ContainerRule", "layer-rule": "LayerRule", "layer-import-rule": "LayerRule",
      "scope-rule": "ScopeRule", "starting-style-rule": "StartingStyleRule", "style-rule": "StyleRule",
    };
    const MEDIA_SOURCES = { "media-rule": "mediaRule", "media-import-rule": "importRule", "media-link-node": "linkedSheet", "media-style-node": "inlineSheet" };

    const rangeKey = (range) => (range ? `${range.startLine}:${range.startColumn}-${range.endLine}:${range.endColumn}` : "");

    function index(styleSheetId) {
      let entry = editable.get(styleSheetId);
      if (!entry) editable.set(styleSheetId, entry = { styles: new Map(), rules: new Map(), groupings: new Map() });
      return entry;
    }

    function cdpHeader(header) {
      const result = {
        styleSheetId: header.styleSheetId,
        frameId: header.frameId,
        sourceURL: header.sourceURL || "",
        origin: ORIGINS[header.origin] || "regular",
        title: header.title || "",
        disabled: !!header.disabled,
        isInline: !!header.isInline,
        isMutable: header.origin === "inspector",
        isConstructed: false,
        startLine: header.startLine || 0,
        startColumn: header.startColumn || 0,
        length: 0,
        endLine: header.startLine || 0,
        endColumn: header.startColumn || 0,
        hasSourceURL: false,
      };
      return result;
    }

    function styleSheetAdded(header) {
      if (styleSheets.has(header.styleSheetId)) return;
      const cdp = cdpHeader(header);
      styleSheets.set(cdp.styleSheetId, cdp);
      event("CSS.styleSheetAdded", { header: cdp });
    }

    function cdpProperty(property) {
      const result = { name: property.name, value: property.value };
      if (property.priority === "important") result.important = true;
      if (property.implicit) result.implicit = true;
      if (property.text !== undefined) result.text = property.text;
      if (property.parsedOk !== undefined) result.parsedOk = property.parsedOk;
      if (property.status === "disabled") result.disabled = true;
      if (property.range) result.range = property.range;
      return result;
    }

    /// WebKit's style, as CDP's; one with an id and a range is remembered, so an edit naming its range finds it.
    function cdpStyle(style) {
      const result = {
        cssProperties: (style.cssProperties || []).map(cdpProperty),
        shorthandEntries: (style.shorthandEntries || []).map((entry) => {
          const item = { name: entry.name, value: entry.value };
          if (entry.priority === "important") item.important = true;
          return item;
        }),
      };
      if (style.cssText !== undefined) result.cssText = style.cssText;
      if (style.range) result.range = style.range;
      if (style.styleId) {
        result.styleSheetId = style.styleId.styleSheetId;
        if (style.range) index(style.styleId.styleSheetId).styles.set(rangeKey(style.range), style.styleId);
      }
      return result;
    }

    function cdpGrouping(grouping) {
      const result = { text: grouping.text || "" };
      if (grouping.range) result.range = grouping.range;
      if (grouping.ruleId) {
        result.styleSheetId = grouping.ruleId.styleSheetId;
        if (grouping.range) index(grouping.ruleId.styleSheetId).groupings.set(rangeKey(grouping.range), grouping.ruleId);
      }
      return result;
    }

    function cdpRule(rule) {
      const selectorList = rule.selectorList || { selectors: [], text: "" };
      const range = selectorList.range;
      const result = {
        selectorList: {
          text: selectorList.text || "",
          // WebKit has the list's range, not each selector's: the frontend takes the first's start and the last's end.
          selectors: (selectorList.selectors || []).map((selector) => {
            const item = { text: selector.text };
            if (range) item.range = range;
            if (Array.isArray(selector.specificity)) item.specificity = { a: selector.specificity[0], b: selector.specificity[1], c: selector.specificity[2] };
            return item;
          }),
        },
        origin: ORIGINS[rule.origin] || "regular",
        style: cdpStyle(rule.style || {}),
        media: [], containerQueries: [], supports: [], layers: [], scopes: [], ruleTypes: [], nestingSelectors: [], startingStyles: [],
      };
      if (rule.ruleId) {
        result.styleSheetId = rule.ruleId.styleSheetId;
        if (range) index(rule.ruleId.styleSheetId).rules.set(rangeKey(range), rule.ruleId);
      }
      for (const grouping of rule.groupings || []) {
        const type = RULE_TYPES[grouping.type];
        if (!type) continue;
        result.ruleTypes.push(type);
        const cdp = cdpGrouping(grouping);
        if (type === "MediaRule") {
          cdp.source = MEDIA_SOURCES[grouping.type];
          if (grouping.sourceURL) cdp.sourceURL = grouping.sourceURL;
          result.media.push(cdp);
        } else if (type === "SupportsRule") result.supports.push(Object.assign(cdp, { active: true }));
        else if (type === "ContainerRule") result.containerQueries.push(cdp);
        else if (type === "LayerRule") result.layers.push(cdp);
        else if (type === "ScopeRule") result.scopes.push(cdp);
        else if (type === "StartingStyleRule") result.startingStyles.push(cdp);
        else if (type === "StyleRule") result.nestingSelectors.push(cdp.text);
      }
      return result;
    }

    /// The style sheets of a target the frontend hasn't heard of: a new one's were added while it was provisional, when
    /// only its network events pass.
    function refreshStyleSheets() {
      if (!domains.css || !enabled.has("CSS")) return;
      page("CSS.getAllStyleSheets").then((result) => {
        for (const header of result.headers || []) styleSheetAdded(header);
      }).catch(() => {});
    }

    const PSEUDO_TYPES = {
      "-webkit-scrollbar": "scrollbar", "-webkit-scrollbar-thumb": "scrollbar-thumb", "-webkit-scrollbar-button": "scrollbar-button",
      "-webkit-scrollbar-track": "scrollbar-track", "-webkit-scrollbar-track-piece": "scrollbar-track-piece",
      "-webkit-scrollbar-corner": "scrollbar-corner", "-webkit-resizer": "resizer",
    };

    const cdpMatch = (match) => ({ rule: cdpRule(match.rule), matchingSelectors: match.matchingSelectors || [] });

    /// WebKit's id for what an edit names by style sheet and range. The frontend shifts the ranges of a sheet's other
    /// rules after an edit, as WebKit does; one not known by its range is looked for again in the sheet as it is now.
    function idFor(kind, styleSheetId, range) {
      const known = editable.get(styleSheetId);
      const id = known && known[kind].get(rangeKey(range));
      if (id) return Promise.resolve(id);
      return page("CSS.getStyleSheet", { styleSheetId }).then((result) => {
        for (const rule of (result.styleSheet && result.styleSheet.rules) || []) cdpRule(rule);
        const again = editable.get(styleSheetId);
        const found = again && again[kind].get(rangeKey(range));
        if (found) return found;
        // An inline style (a style attribute) is its sheet's only style.
        if (kind === "styles" && !(result.styleSheet && result.styleSheet.rules && result.styleSheet.rules.length)) return { styleSheetId, ordinal: 0 };
        throw new BackendError(SERVER_ERROR, "No style at the given range");
      }, () => {
        if (kind === "styles") return { styleSheetId, ordinal: 0 };
        throw new BackendError(SERVER_ERROR, "No rule at the given range");
      });
    }

    function groupingText(params) {
      return idFor("groupings", params.styleSheetId, params.range)
        .then((ruleId) => page("CSS.setGroupingHeaderText", { ruleId, headerText: params.text }))
        .then((result) => cdpGrouping(result.grouping || {}));
    }

    function webkitColor(color) {
      return color && typeof color.r === "number" ? { r: color.r, g: color.g, b: color.b, a: color.a === undefined ? 1 : color.a } : undefined;
    }

    /// WebKit draws one grid or flex overlay per node, and has them hidden one by one: the frontend sends the whole set.
    function syncOverlays(current, wanted, show, hide) {
      for (const nodeId of current) if (!wanted.has(nodeId)) page(hide, { nodeId }).catch(() => {});
      for (const [nodeId, config] of wanted) page(show, Object.assign({ nodeId }, config)).catch(() => {});
      return new Set(wanted.keys());
    }

    function noteChangedNode(nodeId) {
      if (computedTracking && typeof nodeId === "number") changedNodes.add(nodeId);
    }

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
        // Awaited, the promise has to come back as an object to wait on; its value by value comes after.
        if (params.returnByValue && !params.awaitPromise) request.returnByValue = true;
        if (params.generatePreview) request.generatePreview = true;
        if (params.userGesture) request.emulateUserGesture = true;
        return page("Runtime.evaluate", request, undefined, LONG).then((result) => {
          const objectId = result.result && result.result.objectId;
          if (!params.awaitPromise || result.wasThrown || !objectId) return result;
          if (result.result.className === "Promise") {
            return page("Runtime.awaitPromise", { promiseObjectId: objectId, returnByValue: !!params.returnByValue, generatePreview: !!params.generatePreview }, undefined, LONG);
          }
          if (!params.returnByValue) return result;
          return page("Runtime.callFunctionOn", { objectId, functionDeclaration: "function () { return this; }", returnByValue: true });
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
      "DOM.describeNode": (params) => withNode(params, (nodeId) => {
        const node = nodes.get(nodeId);
        if (!node) throw new BackendError(SERVER_ERROR, "Could not find node with given id");
        return { node: Object.assign({}, node) };
      }),
      "DOM.resolveNode": (params) => withNode(params, (nodeId) => {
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

      "Network.enable": () => {
        enabled.add("Network");
        return enableOnPage("Network").then(() => ({}));
      },
      "Network.disable": () => {
        enabled.delete("Network");
        requests.clear();
        return {};
      },
      "Network.getResponseBody": (params) => page("Network.getResponseBody", { requestId: params.requestId }).then((result) => ({
        body: result.body, base64Encoded: !!result.base64Encoded,
      })),
      "Network.getRequestPostData": (params) => {
        const request = requests.get(params.requestId);
        if (!request || request.postData === undefined) return Promise.reject(new BackendError(SERVER_ERROR, "No post data available for the request"));
        return { postData: request.postData };
      },
      "Network.setCacheDisabled": (params) => page("Network.setResourceCachingDisabled", { disabled: !!params.cacheDisabled }).then(() => ({})),
      "Network.setExtraHTTPHeaders": (params) => page("Network.setExtraHTTPHeaders", { headers: params.headers || {} }).then(() => ({})),
      "Network.setUserAgentOverride": (params) => page("Page.overrideUserAgent", params.userAgent ? { value: params.userAgent } : {}).then(() => ({})),
      "Emulation.setUserAgentOverride": (params) => page("Page.overrideUserAgent", params.userAgent ? { value: params.userAgent } : {}).then(() => ({})),
      // Request blocking and throttling aren't there yet: said so when asked for, answered when turned off.
      "Network.setBlockedURLs": (params) => {
        const urls = params.urls || params.urlPatterns || [];
        if (urls.length) return Promise.reject(new BackendError(SERVER_ERROR, "Request blocking isn't available in Mn yet"));
        return {};
      },
      "Network.emulateNetworkConditions": (params) => {
        if (params.offline || params.latency > 0 || params.downloadThroughput > 0 || params.uploadThroughput > 0) {
          return Promise.reject(new BackendError(SERVER_ERROR, "Network throttling isn't available in Mn yet"));
        }
        return {};
      },
      "Network.emulateNetworkConditionsByRule": (params) => {
        const rules = params.matchedNetworkConditions || [];
        const throttled = params.offline || rules.some((rule) => rule.latency > 0 || rule.downloadThroughput > 0 || rule.uploadThroughput > 0 || rule.offline);
        if (throttled) return Promise.reject(new BackendError(SERVER_ERROR, "Network throttling isn't available in Mn yet"));
        return { ruleIds: rules.map((_, index) => `mn-${index}`) };
      },
      "Network.setBypassServiceWorker": (params) => {
        if (params.bypass) return Promise.reject(new BackendError(SERVER_ERROR, "Bypassing service workers isn't available in Mn yet"));
        return {};
      },
      "Network.getCookies": (params) => page("Page.getCookies").then((result) => {
        let cookies = (result.cookies || []).map(cdpCookie);
        const urls = params.urls || [];
        if (urls.length) {
          const hosts = urls.map((url) => { try { return new URL(url).hostname; } catch (error) { return ""; } }).filter(Boolean);
          cookies = cookies.filter((cookie) => hosts.some((host) => {
            const domain = cookie.domain.replace(/^\./, "");
            return host === domain || host.endsWith(`.${domain}`);
          }));
        }
        return { cookies };
      }),
      "Network.getAllCookies": () => page("Page.getCookies").then((result) => ({ cookies: (result.cookies || []).map(cdpCookie) })),
      "Network.deleteCookies": (params) => {
        let url = params.url;
        if (!url && params.domain) url = `https://${params.domain.replace(/^\./, "")}${params.path || "/"}`;
        if (!url) return Promise.reject(new BackendError(SERVER_ERROR, "At least one of the url or domain needs to be specified"));
        return page("Page.deleteCookie", { cookieName: params.name, url }).then(() => ({}));
      },

      "CSS.enable": () => {
        enabled.add("CSS");
        return enableOnPage("CSS")
          .then(() => page("CSS.getAllStyleSheets"))
          .then((result) => { for (const header of result.headers || []) styleSheetAdded(header); return {}; });
      },
      "CSS.disable": () => { enabled.delete("CSS"); return {}; },
      "CSS.getMatchedStylesForNode": (params) => Promise.all([
        page("CSS.getMatchedStylesForNode", { nodeId: params.nodeId, includePseudo: true, includeInherited: true }),
        page("CSS.getInlineStylesForNode", { nodeId: params.nodeId }),
      ]).then(([matched, inline]) => {
        const result = {
          matchedCSSRules: (matched.matchedCSSRules || []).map(cdpMatch),
          pseudoElements: (matched.pseudoElements || []).map((entry) => ({ pseudoType: PSEUDO_TYPES[entry.pseudoId] || entry.pseudoId, matches: (entry.matches || []).map(cdpMatch) })),
          inherited: (matched.inherited || []).map((entry) => {
            const item = { matchedCSSRules: (entry.matchedCSSRules || []).map(cdpMatch) };
            if (entry.inlineStyle) item.inlineStyle = cdpStyle(entry.inlineStyle);
            return item;
          }),
          inheritedPseudoElements: [],
          cssKeyframesRules: [],
          cssPositionTryRules: [],
          cssPropertyRules: [],
          cssPropertyRegistrations: [],
          cssFunctionRules: [],
        };
        if (inline.inlineStyle) result.inlineStyle = cdpStyle(inline.inlineStyle);
        if (inline.attributesStyle) result.attributesStyle = cdpStyle(inline.attributesStyle);
        return result;
      }),
      "CSS.getInlineStylesForNode": (params) => page("CSS.getInlineStylesForNode", { nodeId: params.nodeId }).then((result) => {
        const answer = {};
        if (result.inlineStyle) answer.inlineStyle = cdpStyle(result.inlineStyle);
        if (result.attributesStyle) answer.attributesStyle = cdpStyle(result.attributesStyle);
        return answer;
      }),
      "CSS.getComputedStyleForNode": (params) => page("CSS.getComputedStyleForNode", { nodeId: params.nodeId }).then((result) => ({
        computedStyle: (result.computedStyle || []).map((property) => ({ name: property.name, value: property.value })),
        extraFields: { isAppearanceBase: false },
      })),
      "CSS.getPlatformFontsForNode": (params) => page("CSS.getFontDataForNode", { nodeId: params.nodeId }).then((result) => {
        const font = result.primaryFont;
        if (!font || !font.displayName) return { fonts: [] };
        // WebKit names the font the node's text uses first, without counting glyphs.
        return { fonts: [{ familyName: font.displayName, postScriptName: font.displayName, isCustomFont: false, glyphCount: 0 }] };
      }, () => ({ fonts: [] })),
      "CSS.getStyleSheetText": (params) => page("CSS.getStyleSheetText", { styleSheetId: params.styleSheetId }),
      "CSS.setStyleSheetText": (params) => page("CSS.setStyleSheetText", { styleSheetId: params.styleSheetId, text: params.text }).then(() => {
        editable.delete(params.styleSheetId);
        return {};
      }),
      "CSS.setStyleTexts": (params) => {
        const styles = [];
        let chain = Promise.resolve();
        for (const edit of params.edits || []) {
          chain = chain
            .then(() => idFor("styles", edit.styleSheetId, edit.range))
            .then((styleId) => page("CSS.setStyleText", { styleId, text: edit.text }))
            .then((result) => {
              // The sheet's other ranges moved: they're found again in it when next named.
              const known = editable.get(edit.styleSheetId);
              if (known) { known.styles.clear(); known.rules.clear(); known.groupings.clear(); }
              styles.push(cdpStyle(result.style || {}));
            });
        }
        return chain.then(() => ({ styles }));
      },
      "CSS.setRuleSelector": (params) => idFor("rules", params.styleSheetId, params.range)
        .then((ruleId) => page("CSS.setRuleSelector", { ruleId, selector: params.selector }))
        .then((result) => {
          const known = editable.get(params.styleSheetId);
          if (known) { known.styles.clear(); known.rules.clear(); known.groupings.clear(); }
          const rule = cdpRule(result.rule || {});
          return { selectorList: rule.selectorList };
        }),
      "CSS.setMediaText": (params) => groupingText(params).then((media) => ({ media: Object.assign(media, { source: "mediaRule" }) })),
      "CSS.setContainerQueryText": (params) => groupingText(params).then((containerQuery) => ({ containerQuery })),
      "CSS.setSupportsText": (params) => groupingText(params).then((supports) => ({ supports: Object.assign(supports, { active: true }) })),
      "CSS.setScopeText": (params) => groupingText(params).then((scope) => ({ scope })),
      "CSS.createStyleSheet": (params) => page("CSS.createStyleSheet", { frameId: params.frameId || mainFrameId }),
      "CSS.addRule": (params) => {
        const text = params.ruleText || "";
        const open = text.indexOf("{");
        const selector = (open >= 0 ? text.slice(0, open) : text).trim();
        const body = open >= 0 ? text.slice(open + 1, text.lastIndexOf("}") > open ? text.lastIndexOf("}") : undefined).trim() : "";
        return page("CSS.addRule", { styleSheetId: params.styleSheetId, selector }).then((result) => {
          const rule = result.rule || {};
          if (!body || !rule.style || !rule.style.styleId) return { rule: cdpRule(rule) };
          return page("CSS.setStyleText", { styleId: rule.style.styleId, text: body }).then((styled) => {
            rule.style = styled.style || rule.style;
            return { rule: cdpRule(rule) };
          });
        });
      },
      "CSS.forcePseudoState": (params) => withNode(params, (nodeId) => page("CSS.forcePseudoState", {
        nodeId, forcedPseudoClasses: (params.forcedPseudoClasses || []).filter((name) => ["active", "focus", "focus-visible", "focus-within", "hover", "target", "visited"].includes(name)),
      })).then(() => ({})),
      "CSS.trackComputedStyleUpdates": (params) => {
        computedTracking = (params.propertiesToTrack || []).length > 0;
        changedNodes.clear();
        return {};
      },
      // The frontend asks again a second after each answer; it hears of nodes whose attributes or inline style changed.
      "CSS.takeComputedStyleUpdates": () => {
        const nodeIds = Array.from(changedNodes);
        changedNodes.clear();
        return { nodeIds };
      },
      "CSS.getBackgroundColors": (params) => callOnNode(params, `function () {
        const colors = [];
        for (let element = this; element && element.nodeType === 1; element = element.parentElement) {
          const style = getComputedStyle(element);
          if (style.backgroundImage !== "none") return { colors: [], style: getComputedStyle(this) };
          const color = style.backgroundColor;
          if (color && color !== "transparent" && !/rgba\([^)]*,\s*0\)$/.test(color)) { colors.push(color); if (!/rgba/.test(color)) break; }
        }
        const own = getComputedStyle(this);
        return { colors: colors.length ? colors : ["rgb(255, 255, 255)"], size: own.fontSize, weight: own.fontWeight };
      }`).then((value) => ({ backgroundColors: value.colors, computedFontSize: value.size, computedFontWeight: value.weight })),

      "Overlay.setShowGridOverlays": (params) => {
        const wanted = new Map((params.gridNodeHighlightConfigs || []).map((entry) => {
          const config = entry.gridHighlightConfig || {};
          const gridColor = webkitColor(config.gridBorderColor || config.rowLineColor || config.cellBorderColor) || { r: 157, g: 0, b: 255, a: 1 };
          return [entry.nodeId, { gridOverlayConfig: {
            gridColor, showLineNames: !!config.showLineNames, showLineNumbers: !!(config.showPositiveLineNumbers || config.showNegativeLineNumbers),
            showExtendedGridLines: !!config.showGridExtensionLines, showTrackSizes: !!config.showTrackSizes, showAreaNames: !!config.showAreaNames,
          } }];
        }));
        gridOverlays = syncOverlays(gridOverlays, wanted, "DOM.showGridOverlay", "DOM.hideGridOverlay");
        return {};
      },
      "Overlay.setShowFlexOverlays": (params) => {
        const wanted = new Map((params.flexNodeHighlightConfigs || []).map((entry) => {
          const config = entry.flexContainerHighlightConfig || {};
          const border = config.containerBorder || {};
          return [entry.nodeId, { flexOverlayConfig: { flexColor: webkitColor(border.color) || { r: 157, g: 0, b: 255, a: 1 }, showOrderNumbers: false } }];
        }));
        flexOverlays = syncOverlays(flexOverlays, wanted, "DOM.showFlexOverlay", "DOM.hideFlexOverlay");
        return {};
      },

      "Log.enable": () => { enabled.add("Log"); return enableOnPage("Console").then(() => ({})); },
      "Log.disable": () => { enabled.delete("Log"); return {}; },
      "Log.clear": () => page("Console.clearMessages").then(() => ({})),
    };

    // MARK: Events, by WebKit method

    function webSocketFrame(frame) {
      frame = frame || {};
      return { opcode: frame.opcode, mask: !!frame.mask, payloadData: frame.payloadData || "" };
    }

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
      "DOM.attributeModified": (params) => { noteChangedNode(params.nodeId); if (domEvents()) event("DOM.attributeModified", params); },
      "DOM.attributeRemoved": (params) => { noteChangedNode(params.nodeId); if (domEvents()) event("DOM.attributeRemoved", params); },
      "DOM.characterDataModified": (params) => { if (domEvents()) event("DOM.characterDataModified", params); },
      "DOM.inlineStyleInvalidated": (params) => {
        for (const nodeId of params.nodeIds || []) noteChangedNode(nodeId);
        if (domEvents()) event("DOM.inlineStyleInvalidated", params);
      },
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

      "CSS.styleSheetAdded": (params) => {
        if (domains.css && enabled.has("CSS") && params.header) styleSheetAdded(params.header);
      },
      "CSS.styleSheetRemoved": (params) => {
        if (!domains.css || !enabled.has("CSS")) return;
        editable.delete(params.styleSheetId);
        if (styleSheets.delete(params.styleSheetId)) event("CSS.styleSheetRemoved", { styleSheetId: params.styleSheetId });
      },
      "CSS.styleSheetChanged": (params) => {
        if (!domains.css || !enabled.has("CSS")) return;
        const known = editable.get(params.styleSheetId);
        if (known) { known.styles.clear(); known.rules.clear(); known.groupings.clear(); }
        if (styleSheets.has(params.styleSheetId)) event("CSS.styleSheetChanged", { styleSheetId: params.styleSheetId });
      },
      "CSS.mediaQueryResultChanged": () => {
        if (domains.css && enabled.has("CSS")) event("CSS.mediaQueryResultChanged", {});
      },

      "Network.requestWillBeSent": (params) => {
        if (!networkOn()) return;
        const type = networkType(params.type);
        const previous = requests.get(params.requestId);
        requests.set(params.requestId, { type, postData: params.request && params.request.postData, encoded: 0 });
        const result = {
          requestId: params.requestId,
          loaderId: params.loaderId || "",
          documentURL: params.documentURL || "",
          request: cdpRequest(params.request || {}),
          timestamp: params.timestamp,
          wallTime: params.walltime,
          initiator: cdpInitiator(params.initiator),
          redirectHasExtraInfo: false,
          type,
        };
        if (params.frameId) result.frameId = params.frameId;
        if (params.redirectResponse) {
          const response = cdpResponse(params.redirectResponse);
          if (previous) response.encodedDataLength = previous.encoded;
          result.redirectResponse = response;
        }
        event("Network.requestWillBeSent", result);
      },
      "Network.responseReceived": (params) => {
        if (!networkOn()) return;
        const type = networkType(params.type);
        const request = requests.get(params.requestId);
        if (request) request.type = type;
        const result = {
          requestId: params.requestId,
          loaderId: params.loaderId || "",
          timestamp: params.timestamp,
          type,
          response: cdpResponse(params.response || {}),
          hasExtraInfo: false,
        };
        if (params.frameId) result.frameId = params.frameId;
        event("Network.responseReceived", result);
      },
      "Network.dataReceived": (params) => {
        if (!networkOn()) return;
        const request = requests.get(params.requestId);
        const encoded = typeof params.encodedDataLength === "number" && params.encodedDataLength >= 0 ? params.encodedDataLength : params.dataLength;
        if (request) request.encoded += encoded;
        event("Network.dataReceived", { requestId: params.requestId, timestamp: params.timestamp, dataLength: params.dataLength, encodedDataLength: encoded });
      },
      "Network.loadingFinished": (params) => {
        if (!networkOn()) return;
        const request = requests.get(params.requestId);
        const metrics = params.metrics || {};
        let encodedDataLength = request ? request.encoded : 0;
        if (typeof metrics.responseBodyBytesReceived === "number" && metrics.responseBodyBytesReceived >= 0) {
          encodedDataLength = metrics.responseBodyBytesReceived + Math.max(0, metrics.responseHeaderBytesReceived || 0);
        }
        event("Network.loadingFinished", { requestId: params.requestId, timestamp: params.timestamp, encodedDataLength });
      },
      "Network.loadingFailed": (params) => {
        if (!networkOn()) return;
        const request = requests.get(params.requestId);
        const result = {
          requestId: params.requestId,
          timestamp: params.timestamp,
          type: request ? request.type : "Other",
          errorText: params.errorText || "",
        };
        if (params.canceled) result.canceled = true;
        event("Network.loadingFailed", result);
      },
      // A resource taken from the page's memory cache: CDP tells it as a request served from cache, start to finish.
      "Network.requestServedFromMemoryCache": (params) => {
        if (!networkOn()) return;
        const resource = params.resource || {};
        const type = networkType(resource.type);
        requests.set(params.requestId, { type, encoded: 0 });
        const base = { requestId: params.requestId, loaderId: params.loaderId || "" };
        const started = {
          ...base,
          documentURL: params.documentURL || "",
          request: cdpRequest({ url: resource.url, method: "GET" }),
          timestamp: params.timestamp,
          wallTime: Date.now() / 1000,
          initiator: cdpInitiator(params.initiator),
          redirectHasExtraInfo: false,
          type,
        };
        if (params.frameId) started.frameId = params.frameId;
        event("Network.requestWillBeSent", started);
        event("Network.requestServedFromCache", { requestId: params.requestId });
        const response = cdpResponse(Object.assign({ url: resource.url, source: "memory-cache" }, resource.response || {}));
        response.fromDiskCache = true;
        const received = { ...base, timestamp: params.timestamp, type, response, hasExtraInfo: false };
        if (params.frameId) received.frameId = params.frameId;
        event("Network.responseReceived", received);
        event("Network.loadingFinished", { requestId: params.requestId, timestamp: params.timestamp, encodedDataLength: 0 });
      },
      "Network.webSocketCreated": (params) => {
        if (networkOn()) event("Network.webSocketCreated", { requestId: params.requestId, url: params.url });
      },
      "Network.webSocketWillSendHandshakeRequest": (params) => {
        if (networkOn()) event("Network.webSocketWillSendHandshakeRequest", {
          requestId: params.requestId, timestamp: params.timestamp, wallTime: params.walltime, request: { headers: (params.request && params.request.headers) || {} },
        });
      },
      "Network.webSocketHandshakeResponseReceived": (params) => {
        const response = params.response || {};
        if (networkOn()) event("Network.webSocketHandshakeResponseReceived", {
          requestId: params.requestId, timestamp: params.timestamp,
          response: { status: response.status || 0, statusText: response.statusText || "", headers: response.headers || {} },
        });
      },
      "Network.webSocketFrameSent": (params) => {
        if (networkOn()) event("Network.webSocketFrameSent", { requestId: params.requestId, timestamp: params.timestamp, response: webSocketFrame(params.response) });
      },
      "Network.webSocketFrameReceived": (params) => {
        if (networkOn()) event("Network.webSocketFrameReceived", { requestId: params.requestId, timestamp: params.timestamp, response: webSocketFrame(params.response) });
      },
      "Network.webSocketFrameError": (params) => {
        if (networkOn()) event("Network.webSocketFrameError", { requestId: params.requestId, timestamp: params.timestamp, errorMessage: params.errorMessage || "" });
      },
      "Network.webSocketClosed": (params) => {
        if (networkOn()) event("Network.webSocketClosed", { requestId: params.requestId, timestamp: params.timestamp });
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
