// Mn's side of Chrome's DevTools frontend, in its window (ChromeDevToolsWindowController): the InspectorFrontendHost the
// frontend expects from its embedder, and the wiring between the frontend, the translator (translator.js, loaded just
// before this) and Mn. Runs at document start, before any of the frontend's modules.
//
// The frontend copies in its own stub for any host method that's missing, and those stubs don't work on another
// object (spike 1), so every method of InspectorFrontendHostAPI is here, most of them doing nothing.
(() => {
  "use strict";
  const post = (message) => window.webkit.messageHandlers.mnDevTools.postMessage(message);
  const noop = () => {};
  const later = (callback, value) => { if (typeof callback === "function") setTimeout(() => callback(value), 0); };

  // The frontend's own errors, to Mn's debug log.
  const describe = (value) => { try { return typeof value === "string" ? value : (value && value.stack) || JSON.stringify(value); } catch (e) { return String(value); } };
  window.addEventListener("error", (event) => post({ kind: "error", text: `${event.message} @ ${event.filename}:${event.lineno}` }));
  window.addEventListener("unhandledrejection", (event) => post({ kind: "error", text: describe(event.reason) }));
  const consoleError = console.error;
  console.error = function (...args) { post({ kind: "error", text: args.map(describe).join(" ").slice(0, 2000) }); return consoleError.apply(this, args); };

  // WebKit has no requestIdleCallback, which the Styles pane schedules its work with: a frame's worth of time later.
  if (typeof window.requestIdleCallback !== "function") {
    window.requestIdleCallback = (callback, options) => {
      const start = Date.now();
      return setTimeout(() => callback({ didTimeout: false, timeRemaining: () => Math.max(0, 50 - (Date.now() - start)) }),
        Math.min(16, (options && options.timeout) || 16));
    };
    window.cancelIdleCallback = (id) => clearTimeout(id);
  }

  // MARK: The translator, between the frontend and the page's WebKit backend

  let recording = false;
  const record = (direction, text) => { if (recording) post({ kind: "record", direction, text }); };

  let outbox = [];
  const toBackend = (text) => {
    record("webkit-out", text);
    outbox.push(text);
    if (outbox.length === 1) queueMicrotask(() => { const batch = outbox; outbox = []; post({ kind: "backend", messages: batch }); });
  };

  let undelivered = [];
  const toFrontend = (text) => {
    record("cdp-in", text);
    if (window.InspectorFrontendAPI && !undelivered.length) window.InspectorFrontendAPI.dispatchMessage(text);
    else undelivered.push(text);
  };
  const deliverWaiting = () => {
    if (!window.InspectorFrontendAPI || !undelivered.length) return;
    const waiting = undelivered;
    undelivered = [];
    for (const text of waiting) window.InspectorFrontendAPI.dispatchMessage(text);
  };

  const translator = window.MnDevToolsTranslator.createTranslator({
    sendToBackend: toBackend,
    sendToFrontend: toFrontend,
    onStall: () => post({ kind: "stall" }),
    onRecover: () => post({ kind: "recover" }),
    heartbeatInterval: 2000,
    heartbeatTimeout: 5000,
    domains: window.__mnDevToolsDomains || {},
  });

  // A translator that throws may leave a target paused: Mn resumes them all when told.
  const guarded = (work) => {
    try { work(); } catch (error) { post({ kind: "translatorError", text: describe(error) }); }
  };

  // Called by Mn.
  window.__mnDevTools = {
    attach(target, fresh) { record("attach", (fresh ? "new:" : "") + (target || "")); guarded(() => translator.attach(target, { fresh: !!fresh })); },
    fromBackend(batch) {
      for (const text of batch) {
        record("webkit-in", text);
        guarded(() => translator.fromBackend(text));
      }
    },
    record(on) {
      recording = !!on;
      record("domains", JSON.stringify(translator.domains));
    },
  };

  // MARK: The host

  window.InspectorFrontendHost = {
    // Messaging, through the translator.
    sendMessageToBackend(message) {
      deliverWaiting();
      record("cdp-out", message);
      guarded(() => translator.fromFrontend(message));
    },
    connectionReady: noop,
    isHostedMode() { return false; },
    initialTargetId() { return Promise.resolve(null); },
    platform() { return "mac"; },

    // Settings the frontend keeps, as Chrome keeps them per profile.
    getPreferences(callback) {
      const prefs = {};
      for (const name of Object.keys(localStorage)) prefs[name] = localStorage[name];
      callback(prefs);
    },
    getPreference(name, callback) { callback(localStorage[name]); },
    setPreference(name, value) { localStorage[name] = value; },
    removePreference(name) { delete localStorage[name]; },
    clearPreferences() { localStorage.clear(); },
    registerPreference: noop,
    getSyncInformation(callback) { callback({ isSyncActive: false, arePreferencesSynced: false }); },
    // AI assistance, console insights and the AI settings show only when AIDA is available; it isn't, and an
    // administrator's policy says so, which hides what's left (the global AI button).
    getHostConfig(callback) {
      callback({
        aidaAvailability: { enabled: false, blockedByAge: false, blockedByEnterprisePolicy: true, blockedByGeo: false, disallowLogging: true },
        devToolsConsoleInsights: { enabled: false },
        devToolsFreestyler: { enabled: false },
        devToolsAiAssistanceNetworkAgent: { enabled: false },
        devToolsAiAssistancePerformanceAgent: { enabled: false },
        devToolsAiAssistanceFileAgent: { enabled: false },
        devToolsAiAssistanceStorageAgent: { enabled: false },
        devToolsAiCodeCompletion: { enabled: false },
        devToolsAiCodeGeneration: { enabled: false },
        devToolsGlobalAiButton: { enabled: false },
      });
    },

    // The window and the page it inspects.
    loadCompleted: noop, bringToFront() { post({ kind: "bringToFront" }); }, closeWindow() { post({ kind: "close" }); },
    readyForTest: noop,
    setIsDocked(_docked, callback) { later(callback); },
    reattach(callback) { later(callback); },
    setInspectedPageBounds: noop, inspectElementCompleted: noop, setInjectedScriptForOrigin: noop,
    inspectedURLChanged(url) { post({ kind: "inspectedURL", url: String(url) }); },
    zoomFactor() { return 1; }, zoomIn: noop, zoomOut: noop, resetZoom: noop,
    setWhitelistedShortcuts: noop, setEyeDropperActive: noop, showCertificateViewer: noop,
    setOpenNewWindowForPopups: noop, setDevicesDiscoveryConfig: noop, setDevicesUpdatesEnabled: noop,
    openRemotePage: noop, openNodeFrontend: noop, setAddExtensionCallback: noop, setChromeFlag: noop, requestRestart: noop,

    // The frontend's own menus, drawn in the page, as in hosted mode.
    showContextMenuAtPoint() { throw new Error("Soft context menu should be used"); },

    // What it hands to the Mac.
    copyText(text) { if (text !== undefined && text !== null) navigator.clipboard.writeText(String(text)).catch(noop); },
    openInNewTab(url) { post({ kind: "openInNewTab", url: String(url) }); },
    openSearchResultsInNewTab: noop, showItemInFolder: noop,
    save: noop, append: noop, close: noop,
    loadNetworkResource(_url, _headers, _streamId, callback) {
      later(callback, { statusCode: 404, messageOverride: "Not available in Mn yet" });
    },

    // Workspaces, surveys, AI and metrics: off.
    requestFileSystems() { this.events.dispatchEventToListeners("fileSystemsLoaded", []); },
    addFileSystem: noop, removeFileSystem: noop, isolatedFileSystem() { return null; }, upgradeDraggedFileSystemPermissions: noop,
    connectAutomaticFileSystem(_path, _uuid, _add, callback) { queueMicrotask(() => callback({ success: false })); },
    disconnectAutomaticFileSystem: noop, indexPath: noop, stopIndexing: noop, searchInPath: noop,
    canShowSurvey(_trigger, callback) { later(callback, { canShowSurvey: false }); },
    showSurvey(_trigger, callback) { later(callback, { surveyShown: false }); },
    doAidaConversation(_request, _stream, callback) { callback({ error: "Not available" }); },
    registerAidaClientEvent(_request, callback) { callback({ error: "Not available" }); },
    aidaCodeComplete(_request, callback) { callback({ error: "Not available" }); },
    dispatchHttpRequest(_request, callback) { callback({ error: "Not available" }); },
    recordCountHistogram: noop, recordEnumeratedHistogram: noop, recordPerformanceHistogram: noop,
    recordPerformanceHistogramMedium: noop, recordUserMetricsAction: noop, recordNewBadgeUsage: noop,
    recordImpression: noop, recordResize: noop, recordClick: noop, recordHover: noop, recordDrag: noop,
    recordChange: noop, recordKeyDown: noop, recordSettingAccess: noop, recordFunctionCall: noop,
  };

  post({ kind: "ready" });
})();
