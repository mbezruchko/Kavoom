import { test } from "node:test";
import assert from "node:assert/strict";
import { harness, flush } from "./harness.mjs";

const probes = (h) => h.pageCommands().filter((command) => command.inner.method === "Console.getLoggingChannels");

function beating(t) {
  t.mock.timers.enable({ apis: ["setTimeout"] });
  const h = harness({ heartbeatInterval: 1000, heartbeatTimeout: 3000 });
  h.translator.attach("page-7");
  h.answerAllPage();
  return h;
}

test("the heartbeat probes the page and reports a stall once when it stops answering", async (t) => {
  const h = beating(t);
  t.mock.timers.tick(1000);
  assert.equal(probes(h).length, 1);
  t.mock.timers.tick(5000);
  assert.equal(h.stalls.length, 1);
  assert.equal(probes(h).length, 1, "no second probe while the first is unanswered");
  h.answerPage("Console.getLoggingChannels", { channels: [] });
  await flush();
  assert.equal(h.recoveries.length, 1);
  h.translator.dispose();
});

test("an answered probe is no stall, and the next one follows", async (t) => {
  const h = beating(t);
  t.mock.timers.tick(1000);
  h.answerPage("Console.getLoggingChannels", { channels: [] });
  await flush();
  t.mock.timers.tick(1000);
  assert.equal(probes(h).length, 2);
  assert.equal(h.stalls.length, 0);
  h.translator.dispose();
});

test("a long evaluation never counts as a stall", async (t) => {
  const h = beating(t);
  const id = h.command("Runtime.evaluate", { expression: "while (Date.now() < end) {}" });
  assert.equal(h.translator.busy, 1);
  t.mock.timers.tick(1000);
  t.mock.timers.tick(60000);
  assert.equal(h.stalls.length, 0);
  h.answerPage("Runtime.evaluate", { result: { type: "undefined" }, wasThrown: false });
  h.answerPage("Console.getLoggingChannels", { channels: [] });
  await flush();
  assert.equal(h.translator.busy, 0);
  assert.deepEqual(h.answerFor(id).result.result, { type: "undefined" });
  assert.equal(h.stalls.length, 0);
  h.translator.dispose();
});

test("a page that goes on not answering after its evaluation finished is a stall", async (t) => {
  const h = beating(t);
  h.command("Runtime.evaluate", { expression: "1" });
  t.mock.timers.tick(1000);
  h.answerPage("Runtime.evaluate", { result: { type: "number", value: 1 }, wasThrown: false });
  await flush();
  t.mock.timers.tick(3000);
  assert.equal(h.stalls.length, 1);
  h.translator.dispose();
});

test("no probes while the page is paused in its debugger", async (t) => {
  const h = beating(t);
  h.pageEvent("Debugger.paused", { callFrames: [], reason: "other" });
  t.mock.timers.tick(10000);
  assert.equal(probes(h).length, 0);
  assert.equal(h.stalls.length, 0);
  h.pageEvent("Debugger.resumed", {});
  t.mock.timers.tick(1000);
  assert.equal(probes(h).length, 1);
  h.translator.dispose();
});

test("a probe in flight when the page is paused doesn't stall", async (t) => {
  const h = beating(t);
  t.mock.timers.tick(1000);
  h.pageEvent("Debugger.paused", { callFrames: [], reason: "other" });
  t.mock.timers.tick(30000);
  assert.equal(h.stalls.length, 0);
  h.translator.dispose();
});

test("a new connection drops the old probe and the commands left waiting", async (t) => {
  const h = beating(t);
  const id = h.command("Page.reload", {});
  t.mock.timers.tick(1000);
  h.translator.attach(null);
  await flush();
  assert.equal(h.answerFor(id).error.message, "The page went away");
  t.mock.timers.tick(10000);
  assert.equal(h.stalls.length, 0);
  h.translator.dispose();
});
