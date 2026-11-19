// Saves a session recorded in Mn (`mnctl cdt record <path>` … `mnctl cdt stop`) as a fixture for the replay tests:
//
//   node DevToolsAdapter/save-session.mjs <recorded.jsonl> DevToolsAdapter/fixtures/sessions/<name>.jsonl[.gz]
//
// Recordings hold what the pages sent, so before one is kept: cookies, the client addresses servers echo back
// (Wikimedia's x-client-ip, for one) and authorization go, IP addresses anywhere else go, and strings over 4096
// characters are cut (page sources, large scripts). A string holding JSON is redacted and cut inside, so it stays valid.
// Rows are written with sorted keys, so a fixture made again from the same recording is the same.
import { readFileSync, writeFileSync } from "node:fs";
import { gzipSync } from "node:zlib";
import { REDACTED, SECRET_KEYS, redactString } from "./privacy.mjs";

const LIMIT = 4096;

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
      if (SECRET_KEYS.test(key)) result[key] = REDACTED;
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
  const text = rows.map((row) => JSON.stringify(row)).join("\n") + "\n";
  // `.gz` for the large ones; mtime 0 and no name inside, so the same recording gives the same file.
  writeFileSync(destination, destination.endsWith(".gz") ? gzipSync(text, { level: 9 }) : text);
}
