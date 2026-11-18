// A translator with a pretend WebKit backend: what it sends either way is kept, and the test answers for WebKit.
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
export const { createTranslator } = require("../translator.js");

export const flush = () => new Promise((resolve) => setImmediate(resolve));

export function harness(options = {}) {
  const toBackend = [];
  const toFrontend = [];
  const stalls = [];
  const recoveries = [];
  const translator = createTranslator({
    sendToBackend: (text) => toBackend.push(JSON.parse(text)),
    sendToFrontend: (text) => toFrontend.push(JSON.parse(text)),
    onStall: () => stalls.push(Date.now()),
    onRecover: () => recoveries.push(Date.now()),
    ...options,
  });
  let nextCommand = 1;

  return {
    translator,
    toBackend,
    toFrontend,
    stalls,
    recoveries,

    /// A command from the frontend, as JSON.
    command(method, params = {}, extra = {}) {
      const id = extra.id ?? nextCommand++;
      translator.fromFrontend(JSON.stringify({ id, method, params, ...extra }));
      return id;
    },

    /// The commands sent to a page target, unwrapped.
    pageCommands(target) {
      return toBackend
        .filter((message) => message.method === "Target.sendMessageToTarget" && (!target || message.params.targetId === target))
        .map((message) => ({ outer: message, inner: JSON.parse(message.params.message), target: message.params.targetId }));
    },

    /// Answers the newest unanswered command to the page whose method is `method`, as WebKit would.
    answerPage(method, result, options = {}) {
      const sent = this.pageCommands(options.target).filter((command) => command.inner.method === method && !command.answered);
      const command = sent[sent.length - 1];
      if (!command) throw new Error(`No ${method} was sent to the page`);
      command.answered = true;
      const target = command.target;
      translator.fromBackend(JSON.stringify({ id: command.outer.id, result: {} }));
      const inner = options.error ? { id: command.inner.id, error: options.error } : { id: command.inner.id, result };
      translator.fromBackend(JSON.stringify({ method: "Target.dispatchMessageFromTarget", params: { targetId: target, message: JSON.stringify(inner) } }));
      return command.inner;
    },

    /// Answers every page command sent so far with an empty result.
    answerAllPage() {
      for (const command of this.pageCommands()) {
        if (command.answered) continue;
        command.answered = true;
        translator.fromBackend(JSON.stringify({ id: command.outer.id, result: {} }));
        translator.fromBackend(JSON.stringify({ method: "Target.dispatchMessageFromTarget",
          params: { targetId: command.target, message: JSON.stringify({ id: command.inner.id, result: {} }) } }));
      }
    },

    /// An event from the page target.
    pageEvent(method, params, target = translator.pageTarget) {
      translator.fromBackend(JSON.stringify({ method: "Target.dispatchMessageFromTarget",
        params: { targetId: target, message: JSON.stringify({ method, params }) } }));
    },

    /// A top-level event from WebKit (the Target domain).
    targetEvent(method, params) {
      translator.fromBackend(JSON.stringify({ method, params }));
    },

    answerFor(id) { return toFrontend.find((message) => message.id === id); },
    eventsNamed(method) { return toFrontend.filter((message) => message.method === method); },
  };
}
