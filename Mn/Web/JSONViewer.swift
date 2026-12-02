import AppKit
import WebKit

/// JSON opened on its own (an API's answer, a .json file) shows as a tree you can fold, colored as code, with a switch
/// to the text as it came (Raw), as the JSON Formatter extension does, in Mn's look: the design's surface, text and
/// sliding switch (`PageStyle`, `SlidingSwitch`), and code colors made from the space colors' hues, shaded to read on
/// it in light and dark. `json-viewer.js` does it, in a world of its own, in the top frame once the document is in.
@MainActor
enum JSONViewer {
    static let world = WKContentWorld.world(name: "mn-json")
    /// Longer answers stay as text: a tree that big takes too long to draw.
    static let limit = 4_000_000
    /// About how many lines show at first: levels are unfolded from the top while they fit, the rest start folded.
    static let unfolded = 3000

    static let script = WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world)

    static var source: String {
        guard let url = Bundle.main.url(forResource: "json-viewer", withExtension: "js"),
              let template = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return template.replacingOccurrences(of: "__CONFIG__", with: config)
    }

    /// What the script gets: its style, the words it shows, and its limits.
    static var config: String {
        let words = [
            "raw": String(localized: "Raw", comment: "A choice over JSON opened on its own: show the text as it came."),
            "parsed": String(localized: "Parsed", comment: "A choice over JSON opened on its own: show it as a tree you can fold."),
            "oneItem": String(localized: "json.items.one", defaultValue: "1 item", comment: "A folded list in JSON opened on its own: how many items are in it."),
            "items": String(localized: "json.items", defaultValue: "{count} items",
                            comment: "A folded list in JSON opened on its own: how many items are in it. {count} is the number; keep it as it is."),
            "oneKey": String(localized: "json.keys.one", defaultValue: "1 key", comment: "A folded object in JSON opened on its own: how many keys are in it."),
            "keys": String(localized: "json.keys", defaultValue: "{count} keys",
                           comment: "A folded object in JSON opened on its own: how many keys are in it. {count} is the number; keep it as it is."),
        ]
        let object: [String: Any] = ["style": style, "words": words, "limit": limit, "unfolded": unfolded]
        guard let data = try? JSONSerialization.data(withJSONObject: object), let json = String(data: data, encoding: .utf8) else { return "{}" }
        return json
    }

    /// The design's variables, the code colors, then the viewer's own rules.
    static var style: String { PageStyle.variables(theme: .brand) + codeColors + rules }

    /// Strings green, numbers blue, true, false and null lavender: the space colors' hues (`SpaceColor`), each shaded to
    /// the same brightness, dark on the light surface and light on the dark one, so they read alike and none shouts.
    static var codeColors: String {
        let hues: [(String, Double)] = [("json-string", SpaceColor.sage.hue), ("json-number", SpaceColor.sky.hue), ("json-literal", SpaceColor.lavender.hue)]
        func block(dark: Bool) -> String {
            hues.map { name, hue in
                let shade = SpaceColor.shade(hue: hue, luminance: dark ? 0.38 : 0.11, chroma: dark ? 0.12 : 0.16)
                return "--\(name): \(PageStyle.color(shade, .aqua));"
            }.joined(separator: " ")
        }
        return ":root { \(block(dark: false)) }\n@media (prefers-color-scheme: dark) { :root { \(block(dark: true)) } }\n"
    }

    /// The tree in the code font at the label size, its levels on hairline guides; the switch at the top right, as
    /// `SlidingSwitch` draws one (the soft track, the raised pill gliding to the choice), its pill a control's fill and
    /// edge so it shows on the dark surface too, where the panel's color alone matches the track.
    private static let rules = """
    html.mnj-json, html.mnj-json body { margin: 0; background: var(--bg); color: var(--text); }
    html.mnj-json body { font: var(--label)/1.6 ui-monospace, "SF Mono", Menlo, monospace; -webkit-font-smoothing: antialiased; }
    html.mnj-json body > pre { margin: 0; padding: var(--space-4) var(--space-6) 48px; font: inherit; color: var(--text);
                               white-space: pre-wrap; word-break: break-word; }
    html.mnj-json:not(.mnj-raw) body > pre, html.mnj-raw .mnj-tree { display: none; }
    ::selection { background: color-mix(in srgb, var(--accent) 30%, transparent); }

    .mnj-tree { padding: var(--space-4) var(--space-6) 48px calc(var(--space-6) + var(--space-2)); }
    .mnj-line { position: relative; white-space: pre-wrap; word-break: break-word; border-radius: var(--radius-small);
                margin-left: calc(-1 * var(--space-1)); padding-left: var(--space-1); }
    .mnj-line:hover { background: var(--hover); }
    .mnj-kids { margin-left: calc(var(--space-1) / 2); padding-left: calc(var(--space-4) + var(--space-1)); border-left: 1px solid var(--line); }
    .mnj-node:not(.mnj-open) > .mnj-kids, .mnj-node:not(.mnj-open) > .mnj-end, .mnj-open > .mnj-line > .mnj-folded { display: none; }

    .mnj-key { color: var(--text); }
    .mnj-punct { color: var(--muted); }
    .mnj-string, .mnj-link { color: var(--json-string); }
    .mnj-number { color: var(--json-number); }
    .mnj-literal { color: var(--json-literal); }
    .mnj-link { text-decoration: underline; text-decoration-color: color-mix(in srgb, var(--json-string) 35%, transparent); text-underline-offset: 2px; }
    .mnj-link:hover { text-decoration-color: currentColor; }
    .mnj-count { color: var(--faint); margin: 0 0.6ch; padding: 0 0.6ch; border-radius: var(--radius-small); background: var(--field);
                 -webkit-user-select: none; cursor: default; }
    .mnj-count:hover { color: var(--muted); background: var(--hover); }

    /* The arrow left of a line that opens: pointing right while folded, turning down as it opens, as the sidebar's
       folders do. */
    .mnj-toggle { position: absolute; left: calc(-1 * var(--space-4)); top: 0; width: var(--space-4); height: 1.6em; display: flex;
                  align-items: center; justify-content: center; color: var(--faint); -webkit-user-select: none; cursor: default; }
    .mnj-toggle::before { content: ""; width: 4.5px; height: 4.5px; margin-left: -2px; border: solid currentColor; border-width: 0 1.5px 1.5px 0;
                          transform: rotate(-45deg); transition: transform .16s cubic-bezier(.23, 1, .32, 1); }
    .mnj-open > .mnj-line > .mnj-toggle::before { transform: rotate(45deg); margin: -3px 0 0; }
    .mnj-toggle:hover { color: var(--text); }

    .mnj-switch { position: fixed; top: var(--space-3); right: var(--space-4); z-index: 2; display: grid; grid-auto-flow: column;
                  grid-auto-columns: 1fr; padding: 3px; border-radius: calc(var(--radius-field) + 3px);
                  background: linear-gradient(var(--field), var(--field)), var(--bg);
                  font: 500 var(--body)/1 -apple-system, BlinkMacSystemFont, sans-serif; -webkit-user-select: none; cursor: default; }
    .mnj-switch button { appearance: none; position: relative; z-index: 1; border: 0; margin: 0; background: none; font: inherit; color: var(--muted);
                         height: 22px; padding: 0 var(--space-3) 1px; cursor: default; }
    .mnj-switch button[aria-checked="true"] { color: var(--text); }
    .mnj-switch button:focus-visible { outline: 2px solid color-mix(in srgb, var(--accent) var(--focus), transparent); outline-offset: 1px; border-radius: var(--radius-field); }
    .mnj-thumb { position: absolute; top: 3px; bottom: 3px; left: 3px; width: calc((100% - 6px) / 2); border-radius: var(--radius-field);
                 background: linear-gradient(var(--control), var(--control)), var(--panel);
                 box-shadow: 0 0.5px 1.5px rgba(0, 0, 0, .14), inset 0 0 0 0.5px var(--control-edge); transform: translateX(100%);
                 transition: transform .16s cubic-bezier(.23, 1, .32, 1); }
    html.mnj-raw .mnj-thumb { transform: none; }
    @media (prefers-reduced-motion: reduce) { .mnj-thumb, .mnj-toggle::before { transition: none; } }
    """
}
