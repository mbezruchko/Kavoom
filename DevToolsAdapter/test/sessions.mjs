// The recorded sessions in a folder, as text: `.jsonl`, or `.jsonl.gz` for the large ones.
import { readdirSync, readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";

export function sessionsIn(folder) {
  return readdirSync(folder).filter((name) => name.endsWith(".jsonl") || name.endsWith(".jsonl.gz")).map((name) => {
    const data = readFileSync(new URL(name, folder));
    return { name, text: (name.endsWith(".gz") ? gunzipSync(data) : data).toString("utf8") };
  });
}
