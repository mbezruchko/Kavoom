// Replays sessions recorded in Mn (DevToolsAdapter/fixtures/sessions, `mnctl cdt record`) through the translator: what
// came in from the frontend and from WebKit goes in again, in order, and what the translator sent each way must match
// what it sent then. Internal ids, exception numbers and timestamps are left out of the comparison: they follow the
// order async answers happened to arrive in, not what the translator does.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { createTranslator, flush } from "./harness.mjs";

const folder = new URL("../fixtures/sessions/", import.meta.url);
const LIMIT = 4096;

/// The same trimming the fixtures had when they were saved, so long strings compare alike.
function trim(value) {
  if (typeof value === "string") {
    if (value.length <= LIMIT) return value;
    try { return JSON.stringify(trim(JSON.parse(value))); } catch { return `<${value.length} characters left out>`; }
  }
  if (Array.isArray(value)) return value.map(trim);
  if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, trim(item)]));
  return value;
}

const IGNORED = new Set(["id", "exceptionId", "timestamp"]);

/// A message without the fields that depend on timing, with any JSON string inside unwrapped, as sortable text.
function normalize(message) {
  const strip = (value) => {
    if (typeof value === "string" && value.startsWith("{")) {
      try { return strip(JSON.parse(value)); } catch { return value; }
    }
    if (Array.isArray(value)) return value.map(strip);
    if (value && typeof value === "object") {
      return Object.fromEntries(Object.entries(value).filter(([key]) => !IGNORED.has(key)).sort(([a], [b]) => a.localeCompare(b)).map(([key, item]) => [key, strip(item)]));
    }
    return value;
  };
  return JSON.stringify(strip(typeof message === "string" ? JSON.parse(message) : message));
}

/// Answers to the frontend keep their id: it's the frontend's own, fixed by its commands.
function normalizeForFrontend(message) {
  const object = typeof message === "string" ? JSON.parse(message) : message;
  return (object.id !== undefined ? `#${object.id} ` : "") + normalize(object);
}

const sessions = readdirSync(folder).filter((name) => name.endsWith(".jsonl"))
  .map((name) => ({ name, rows: readFileSync(new URL(name, folder), "utf8").trim().split("\n").map((line) => JSON.parse(line)) }))
  .filter((session) => session.rows.some((row) => row.kind === "attach"));

for (const session of sessions) {
  test(`replays ${session.name}`, async () => {
    const toBackend = [];
    const toFrontend = [];
    const domains = session.rows.find((row) => row.kind === "domains");
    const translator = createTranslator({
      domains: domains ? domains.message : {},
      sendToBackend: (text) => toBackend.push(trim(JSON.parse(text))),
      sendToFrontend: (text) => toFrontend.push(trim(JSON.parse(text))),
    });
    for (const row of session.rows) {
      if (row.kind === "attach") {
        const fresh = row.message.startsWith("new:");
        translator.attach(row.message.replace(/^new:/, "") || null, { fresh });
      } else if (row.kind === "cdp-out") {
        translator.fromFrontend(JSON.stringify(row.message));
      } else if (row.kind === "webkit-in") {
        translator.fromBackend(JSON.stringify(row.message));
      } else if (row.kind === "webkit-out" && /Console\.getLoggingChannels/.test(row.message.params && row.message.params.message)) {
        // The heartbeat runs on a timer: its probes go out where the recording has them.
        translator.probeNow();
      } else {
        continue;
      }
      await flush();
    }
    await flush();

    const recordedBackend = session.rows.filter((row) => row.kind === "webkit-out").map((row) => normalize(row.message)).sort();
    const recordedFrontend = session.rows.filter((row) => row.kind === "cdp-in").map((row) => normalizeForFrontend(row.message)).sort();
    assert.deepEqual(toBackend.map(normalize).sort(), recordedBackend, "messages to WebKit");
    assert.deepEqual(toFrontend.map(normalizeForFrontend).sort(), recordedFrontend, "messages to the frontend");
  });
}
