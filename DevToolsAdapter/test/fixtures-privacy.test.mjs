// No recorded session may carry what a page or server knew about whoever recorded it: cookie values, IP addresses,
// authorization. save-session.mjs takes them out; this fails for any fixture that still has one, however it got there.
// scripts/git-hooks/pre-commit runs it before a commit that touches the fixtures. The rules are in ../privacy.mjs.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import { REDACTED, SECRET_KEYS, secretsIn } from "../privacy.mjs";

// The pre-commit hook points this at the staged copies.
const folder = process.env.MN_FIXTURES_DIR
  ? new URL(`file://${process.env.MN_FIXTURES_DIR.replace(/\/?$/, "/")}`)
  : new URL("../fixtures/sessions/", import.meta.url);
function problemsIn(value, path, problems) {
  if (typeof value === "string") {
    if (value.startsWith("{") || value.startsWith("[")) {
      try { return problemsIn(JSON.parse(value), path, problems); } catch { /* not JSON */ }
    }
    for (const secret of secretsIn(value)) problems.push(`${path}: ${secret}`);
    return problems;
  }
  if (Array.isArray(value)) {
    value.forEach((item, index) => problemsIn(item, `${path}[${index}]`, problems));
    return problems;
  }
  if (value && typeof value === "object") {
    for (const [key, item] of Object.entries(value)) {
      if (SECRET_KEYS.test(key) && item !== REDACTED) problems.push(`${path}.${key}: not redacted`);
      else if (key === "cookies" && Array.isArray(item)) {
        item.forEach((cookie, index) => {
          if (cookie && cookie.value !== undefined && cookie.value !== REDACTED) problems.push(`${path}.cookies[${index}].value: not redacted`);
        });
      } else problemsIn(item, `${path}.${key}`, problems);
    }
  }
  return problems;
}

export function fixtureProblems(text, name = "fixture") {
  const problems = [];
  text.trim().split("\n").forEach((line, index) => {
    if (line) problemsIn(JSON.parse(line), `${name}:${index + 1}`, problems);
  });
  return problems;
}

for (const name of readdirSync(folder).filter((file) => file.endsWith(".jsonl"))) {
  test(`${name} has no cookies, IP addresses or authorization in it`, () => {
    const problems = fixtureProblems(readFileSync(new URL(name, folder), "utf8"), name);
    assert.deepEqual(problems.slice(0, 10), [], `${problems.length} found; save recordings with save-session.mjs`);
  });
}

test("the check finds what it's for, and leaves times and CSS alone", () => {
  const leaked = JSON.stringify({ kind: "webkit-in", message: { method: "Target.dispatchMessageFromTarget", params: { message: JSON.stringify({
    method: "Network.responseReceived",
    params: { response: { headers: { "x-client-ip": "2001:db8:0:1:2:3:4:5", "Set-Cookie": "GeoIP=ZZ:XX:Town" }, requestHeaders: { Cookie: "a=b" } } },
  }) } } });
  assert.equal(fixtureProblems(leaked).length, 3);
  assert.equal(fixtureProblems(JSON.stringify({ message: { text: "from 203.0.113.9" } })).length, 1);
  assert.equal(fixtureProblems(JSON.stringify({ message: { text: "peer 2001:db8::7" } })).length, 1);
  assert.equal(fixtureProblems(JSON.stringify({ message: { cookies: [{ name: "a", value: "secret" }] } })).length, 1);
  assert.equal(fixtureProblems(JSON.stringify({ message: { headers: { Authorization: "Bearer x" } } })).length, 1);
  assert.equal(fixtureProblems(JSON.stringify({ message: { text: "examplewiki-sessionId=0123456789abcdef" } })).length, 1);
  const harmless = JSON.stringify({ message: {
    date: "Wed, 18 Nov 2026 23:45:22 GMT", css: "a::before, p::first-line", version: "Chrome/159.0.8154.13", local: "127.0.0.1 ::1",
    headers: { "Set-Cookie": REDACTED }, cookies: [{ name: "a", value: REDACTED }],
  } });
  assert.deepEqual(fixtureProblems(harmless), []);
});
