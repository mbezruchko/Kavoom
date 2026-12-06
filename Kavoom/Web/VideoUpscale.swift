import WebKit

/// Settings › AI Features › Upscale videos and Smooth video: a page's video drawn again over itself (`video-upscale.js`),
/// in every frame and in a world of its own. Upscale videos: a video shown larger than it was made, through AMD
/// FidelityFX Super Resolution 1. Smooth video: frames made between the video's own (`video-motion.js`, motion
/// compensated) for every refresh the page draws. With both off, pages get none of it: no script waiting in every
/// frame, no world made for it. Pages open now follow the settings at once.
@MainActor
enum VideoUpscale {
    static var defaults: UserDefaults = .standard
    private static let key = "UpscalesVideos"
    private static let smoothKey = "SmoothsVideos"

    /// Upscale videos: off until turned on in Settings › AI Features.
    static var isOn: Bool {
        get { defaults.object(forKey: key) as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: key)
            refreshAll()
        }
    }

    /// Smooth video: off until turned on in Settings › AI Features.
    static var smoothsVideos: Bool {
        get { defaults.object(forKey: smoothKey) as? Bool ?? false }
        set {
            defaults.set(newValue, forKey: smoothKey)
            refreshAll()
        }
    }

    static let world = WKContentWorld.world(name: "mn-upscale")
    /// The first line of the script, to tell it from a web view's other scripts.
    static let scriptMark = "/* mn video upscale */"
    /// The motion engine, then the drawing that uses it.
    private static let source: String? = {
        let read = { (name: String) in
            Bundle.main.url(forResource: name, withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        guard let motion = read("video-motion"), let drawing = read("video-upscale") else { return nil }
        return motion + "\n" + drawing
    }()
    private static let webViews = NSHashTable<WKWebView>.weakObjects()

    static func script(sharp: Bool, smooth: Bool) -> WKUserScript? {
        guard let source else { return nil }
        return WKUserScript(source: scriptMark + "\nwindow.__mnUpscaleConfig = {on: \(sharp), smooth: \(smooth)};\n" + source,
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
        if isOn || smoothsVideos, let script = script(sharp: isOn, smooth: smoothsVideos) { controller.addUserScript(script) }
    }

    /// What an open page's frames run as the settings change: turned on, the whole script, for a page opened while
    /// both were off (one that has it already only hears the settings); both off, the drawing stops.
    static func change(sharp: Bool, smooth: Bool) -> String {
        let set = "window.__mnUpscale?.set(\(sharp), \(smooth))"
        guard sharp || smooth else { return set }
        return (script(sharp: sharp, smooth: smooth)?.source ?? "") + "\n" + set
    }

    private static func refreshAll() {
        let run = change(sharp: isOn, smooth: smoothsVideos)
        var controllers = Set<ObjectIdentifier>()
        for webView in webViews.allObjects {
            let controller = webView.configuration.userContentController
            if controllers.insert(ObjectIdentifier(controller)).inserted { install(in: controller) }
            for frame in [nil] + PageFrames.shared.frames(in: webView) {
                webView.runOwnScript(run, in: frame, world: world)
            }
        }
    }
}
