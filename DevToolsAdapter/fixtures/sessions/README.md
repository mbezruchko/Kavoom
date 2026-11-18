# Recorded DevTools sessions

Sessions recorded from Chrome's DevTools frontend running in Mn (spike 1, `Mn/Developer/DevToolsFrontendSpike.swift`),
for the translator's tests. One JSON object per line, in order:

| `kind` | What it is |
|---|---|
| `open` | The frontend's URL as opened, `url` (its query picks the first panel). |
| `out` | A message the frontend sent, `message` (a CDP command). |
| `in` | A message Mn delivered to the frontend, `message`. |
| `host` | A call to Mn's `InspectorFrontendHost`: `name`, and its `args` summarized (functions as `"[function]"`, long values cut to 300 characters). |
| `console` | Something the frontend logged as an error or warning, or an uncaught error: `level`, `text`. |
| `file` | A file `mn-devtools://` couldn't serve: `path`, `status`. |

`t` is milliseconds since Mn started recording.

| File | Recorded |
|---|---|
| `startup-elements.jsonl` | devtools-frontend `3d48567555b6795967c376050698efe2bf4f0f98` (Chrome 159 Stable), opened on Elements (`panel=elements`), with no backend: every command answered `-32601` "method not found". 12 s. |
| `startup-console.jsonl` | The same, opened on Console. |
| `startup-network.jsonl` | The same, opened on Network. |
