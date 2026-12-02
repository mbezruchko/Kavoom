import WebKit

/// Settings › AI Features › Upscale videos: a page's video, shown larger than it was made, is drawn again over itself through
/// AMD FidelityFX Super Resolution 1 (`video-upscale.js`), in every frame and in a world of its own. Pages open now
/// follow the setting at once.
@MainActor
enum VideoUpscale {
    static var defaults: UserDefaults = .standard
    private static let key = "UpscalesVideos"

    /// Off until turned on in Settings › AI Features.
    static var isOn: Bool {
        get { defaults.object(forKey: key) as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: key)
            refreshAll()
        }
    }

    static let world = WKContentWorld.world(name: "mn-upscale")
    /// The first line of the script, to tell it from a web view's other scripts.
    static let scriptMark = "/* mn video upscale */"
    private static let source: String? = Bundle.main.url(forResource: "video-upscale", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    private static let webViews = NSHashTable<WKWebView>.weakObjects()

    static func script(on: Bool) -> WKUserScript? {
        guard let source else { return nil }
        return WKUserScript(source: scriptMark + "\nwindow.__mnUpscaleConfig = {on: \(on)};\n" + source,
                            injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    static func isOurs(_ script: WKUserScript) -> Bool { (script.source as NSString).hasPrefix(scriptMark) }

    /// A tab's new web view.
    static func attach(to webView: WKWebView) {
        install(in: webView.configuration.userContentController)
        webViews.add(webView)
    }

    private static func install(in controller: WKUserContentController) {
        OwnScripts.remove(from: controller, where: isOurs)
        if let script = script(on: isOn) { controller.addUserScript(script) }
    }

    private static func refreshAll() {
        let on = isOn
        var controllers = Set<ObjectIdentifier>()
        for webView in webViews.allObjects {
            let controller = webView.configuration.userContentController
            if controllers.insert(ObjectIdentifier(controller)).inserted { install(in: controller) }
            for frame in [nil] + PageFrames.shared.frames(in: webView) {
                webView.runOwnScript("window.__mnUpscale?.set(\(on))", in: frame, world: world)
            }
        }
    }
}
