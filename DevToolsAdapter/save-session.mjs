// Saves a session recorded in Mn (`mnctl cdt record <path>` … `mnctl cdt stop`) as a fixture for the replay tests:
//
//   node DevToolsAdapter/save-session.mjs <recorded.jsonl> DevToolsAdapter/fixtures/sessions/<name>.jsonl
//
// Recordings hold what the pages sent, so before one is kept: cookies, the client addresses servers echo back
// (Wikimedia's x-client-ip, for one) and authorization go, IP addresses anywhere else go, and strings over 4096
// characters are cut (page sources, large scripts). A string holding JSON is redacted and cut inside, so it stays valid.
// Rows are written with sorted keys, so a fixture made again from the same recording is the same.
import { readFileSync, writeFileSync } from "node:fs";

const LIMIT = 4096;
const REDACTED = "<redacted>";
const SENSITIVE_HEADERS = /^(cookie|set-cookie|authorization|proxy-authorization|x-client-ip|x-forwarded-for|x-real-ip|cf-connecting-ip|true-client-ip|forwarded)$/i;
const IPV4 = /(?<![\d.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\d.])/g;
const IPV6 = /(?<![0-9a-f:])(?:[0-9a-f]{1,4}:){7}[0-9a-f]{1,4}(?![0-9a-f:])/gi;
const LOCAL = /^(127\.|0\.0\.0\.0$|10\.|192\.168\.)/;

function redactString(text) {
  return text.replace(IPV4, (ip) => (LOCAL.test(ip) ? ip : REDACTED)).replace(IPV6, REDACTED);
}

export function clean(value) {
  if (typeof value === "string") {
    if (value.startsWith("{") || value.startsWith("[")) {
      try { return JSON.stringify(clean(JSON.parse(value))); } catch { /* not JSON */ }
    }
    const text = redactString(value);
    return text.length > LIMIT ? `<${text.length} characters left out>` : text;
  }
  if (Array.isArray(value)) return value.map(clean);
  if (value && typeof value === "object") {
    const result = {};
    for (const key of Object.keys(value).sort()) {
      if (SENSITIVE_HEADERS.test(key)) result[key] = REDACTED;
      else if (key === "cookies" && Array.isArray(value[key])) result[key] = value[key].map((cookie) => ({ ...clean(cookie), value: REDACTED }));
      else result[key] = clean(value[key]);
    }
    return result;
  }
  return value;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  const [source, destination] = process.argv.slice(2);
  if (!source || !destination) {
    console.error("usage: node save-session.mjs <recorded.jsonl> <fixture.jsonl>");
    process.exit(1);
  }
  const rows = readFileSync(source, "utf8").trim().split("\n").map((line) => clean(JSON.parse(line)));
  writeFileSync(destination, rows.map((row) => JSON.stringify(row)).join("\n") + "\n");
}
