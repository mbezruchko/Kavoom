import WebKit

/// Built-in ad and tracker blocking: EasyList and EasyPrivacy, with the regional lists that supplement them (RU AdList,
/// EasyList China, Germany, Liste FR and more), converted to WebKit's own content-blocker rules when the app is built
/// (scripts/update_blocklists.sh) and matched natively as pages load, with no extension and no JavaScript per request.
/// They're two rule lists, ads and privacy, each under WebKit's limit on one: no more than that, since WebKit reads each
/// address a page loads through every list. The regional lists' filters with a wildcard, which take most of that time,
/// are a third, on those regions' sites alone (`isRegional`, scripts/split_regional.py). Filters that name no site never stop a page itself
/// (scripts/split_page_rules.py). Their hiding for named sites isn't among the rules: Kavoom puts it on each
/// site's pages itself (SiteHiding.swift). What those rules can't reach (YouTube's ads, mostly) the community lists' site
/// filters do (AdFilters.swift), which update on their own. On by default; can be turned off for everything, or allowed
/// on a site.
enum ContentBlocker {
    /// The bundled rule lists, by name, in this order.
    static let bundled = ["ads", "regional", "privacy"]
    /// The one of them only regional sites get.
    static let regional = "regional"
    /// The bundled lists compiled so far (once per list version), in `bundled`'s order.
    private(set) static var ruleLists: [WKContentRuleList] = []
    /// The same, by name, and the identifiers this version compiles them under.
    private static var compiled: [String: WKContentRuleList] = [:]
    private static var identifiers: Set<String> = []
    /// Whether every bundled list is compiled.
    static var isReady: Bool { ruleLists.count == bundled.count }
    /// A short list of well-known ad and tracking services, used until the full lists are ready.
    private(set) static var fallbackList: WKContentRuleList?
    /// Fires when the lists or the settings change, so open tabs can pick it up.
    static let changed = Signal<Void>()

    private static let enabledKey = "BlockAdsAndTrackers"
    private static let allowedKey = "AdsAllowedSites"

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey); changed.send() }
    }

    /// Sites where the person chose to allow ads, by host without "www.".
    static var allowedSites: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: allowedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: allowedKey); changed.send() }
    }

    static func site(of url: URL?) -> String? {
        guard var host = url?.host()?.lowercased(), !host.isEmpty else { return nil }
        // A trailing dot (bank.com.) names the same site.
        if host.hasSuffix("."), host.count > 1 { host.removeLast() }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    static func isAllowed(on url: URL?) -> Bool {
        guard let site = site(of: url) else { return false }
        let allowed = allowedSites
        // Allowing a site covers its subdomains too.
        return allowed.contains { site == $0 || site.hasSuffix("." + $0) }
    }

    static func setAllowed(_ allowed: Bool, on url: URL?) {
        guard let site = site(of: url) else { return }
        var sites = allowedSites
        if allowed { sites.insert(site) } else { sites = sites.filter { !(site == $0 || site.hasSuffix("." + $0)) } }
        allowedSites = sites
    }

    // MARK: Compiling

    private static let identifierPrefix = "mn-blocklist-"

    /// Looks up the compiled lists, compiling the bundled ones if this version hasn't been compiled yet.
    static func prepare() {
        AdEngine.shared.onChange = { DispatchQueue.main.async { changed.send() } }
        AdEngine.shared.start()
        let store = WKContentRuleListStore.default()!
        // The small built-in list, until the full one is ready: compiled once per version, then looked up. Compiling
        // it on every launch held the main thread for a few hundred milliseconds as Kavoom started (#89).
        let fallbackID = "mn-trackers-" + String(Data(fallbackJSON.utf8).hashValueStable, radix: 36)
        let useFallback: @MainActor (WKContentRuleList?) -> Void = { list in
            fallbackList = list
            if !isReady, list != nil { changed.send() }
        }
        store.lookUpContentRuleList(forIdentifier: fallbackID) { list, _ in
            MainActor.assumeIsolated {
                if let list { useFallback(list); return }
                store.compileContentRuleList(forIdentifier: fallbackID, encodedContentRuleList: fallbackJSON) { list, _ in
                    MainActor.assumeIsolated {
                        useFallback(list)
                        // Earlier versions' copies of it (and the one every launch used to rewrite) go.
                        removeOld(withPrefix: "mn-trackers-", keeping: fallbackID)
                    }
                }
            }
        }
        readRegionalSites()
        guard let info = Bundle.main.url(forResource: "blocklist.info", withExtension: "json"),
              let infoData = try? Data(contentsOf: info) else { return }
        // Each identifier carries the lists' versions, so an app update with new lists compiles them once.
        let version = String(infoData.hashValueStable, radix: 36)
        identifiers = []
        for name in bundled {
            let identifier = identifierPrefix + name + "-" + version
            identifiers.insert(identifier)
            store.lookUpContentRuleList(forIdentifier: identifier) { list, _ in
                MainActor.assumeIsolated {
                    guard let list else { compileBundled(name, identifier: identifier); return }
                    use(name, list)
                }
            }
        }
    }

    /// A bundled list ready: it joins the others, in their order. With all of them in, older versions go.
    private static func use(_ name: String, _ list: WKContentRuleList) {
        compiled[name] = list
        ruleLists = bundled.compactMap { compiled[$0] }
        changed.send()
        if isReady { removeOld(withPrefix: identifierPrefix, keeping: identifiers) }
    }

    private static func compileBundled(_ name: String, identifier: String) {
        guard let url = Bundle.main.url(forResource: "blocklist-" + name + ".json", withExtension: "lzfse"),
              let compressed = try? Data(contentsOf: url) else { return }
        Task.detached(priority: .utility) {
            guard let json = try? (compressed as NSData).decompressed(using: .lzfse) as Data,
                  let rules = String(data: json, encoding: .utf8) else { return }
            await MainActor.run {
                let store = WKContentRuleListStore.default()!
                store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rules) { list, _ in
                    MainActor.assumeIsolated {
                        guard let list else { return }
                        use(name, list)
                    }
                }
            }
        }
    }

    /// Removes compiled lists with `prefix` except `current`; versions are in the name, so each change leaves the old
    /// one behind.
    static func removeOld(withPrefix prefix: String, keeping current: String) {
        removeOld(withPrefix: prefix, keeping: [current])
    }

    static func removeOld(withPrefix prefix: String, keeping current: Set<String>) {
        let store = WKContentRuleListStore.default()!
        store.getAvailableContentRuleListIdentifiers { identifiers in
            MainActor.assumeIsolated {
                for id in identifiers ?? [] where id.hasPrefix(prefix) && !current.contains(id) {
                    store.removeContentRuleList(forIdentifier: id) { _ in }
                }
            }
        }
    }

    // MARK: Applying

    /// The lists a page at `url` should be blocked with right now: the bundled ones, the regional one only on a regional
    /// site, with the short one beside them until they're all compiled.
    static func activeLists(for url: URL?) -> [WKContentRuleList] {
        let names = isRegional(url) ? bundled : bundled.filter { $0 != regional }
        return names.compactMap { compiled[$0] } + (isReady ? [] : [fallbackList].compactMap { $0 })
    }

    // MARK: Regional sites

    /// The domains of the regions the regional lists are for, the same as in scripts/split_regional.py (a test says so).
    static let regionalDomains: Set<String> = [
        "ru", "su", "by", "kz", "ua", "xn--p1ai", "cn", "hk", "tw", "mo", "de", "at", "ch", "li", "fr", "be", "lu", "it", "sm", "va", "es",
        "ar", "mx", "cl", "co", "pe", "ve", "uy", "py", "bo", "ec", "nl", "cz", "sk", "il", "in", "ma", "dz", "tn", "eg", "sa", "ae", "iq",
        "sy", "jo", "lb", "kw", "qa", "bh", "om", "ye", "ly", "sd", "ps", "lk", "bd", "np", "pk",
    ]
    /// The sites the regional lists name outside those domains (qq.com, habr.com), by their names' hashes: 20,000 of them.
    private(set) static var regionalSites: Set<UInt64> = []

    /// Whether the regional lists are for the site at `url`.
    static func isRegional(_ url: URL?) -> Bool {
        guard let site = site(of: url) else { return false }
        let parts = site.split(separator: ".")
        guard let domain = parts.last, parts.count > 1 else { return false }
        if regionalDomains.contains(String(domain)) { return true }
        return (0..<(parts.count - 1)).contains { regionalSites.contains(Data(parts[$0...].joined(separator: ".").utf8).hashValueStable) }
    }

    nonisolated static func hashes(ofSites text: String) -> Set<UInt64> {
        Set(text.split(separator: "\n").map { Data($0.utf8).hashValueStable })
    }

    private static func readRegionalSites() {
        guard regionalSites.isEmpty, let url = Bundle.main.url(forResource: "regional-sites.txt", withExtension: "lzfse") else { return }
        Task.detached(priority: .userInitiated) {
            guard let compressed = try? Data(contentsOf: url),
                  let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data else { return }
            let sites = hashes(ofSites: String(decoding: data, as: UTF8.self))
            await MainActor.run {
                regionalSites = sites
                changed.send()
            }
        }
    }

    // MARK: Site filters

    /// The ad blocker extension that blocks ads for this web view's pages, if one does. Private windows run no
    /// extensions, so there it's always Kavoom.
    static func extensionBlocker(for webView: WKWebView) -> String? {
        let configuration = webView.configuration
        if #available(macOS 15.4, *), configuration.webExtensionController == nil { return nil }
        let store = configuration.websiteDataStore
        guard let profile = Profiles.shared.opened.first(where: { $0.storeIfMade === store }) else { return nil }
        return AdBlockers.active(in: profile)
    }

    /// Whether pages in a web view get the community lists' site filters (AdFilters.swift): when blocking is on, the
    /// page's site isn't one you allow ads on, and no ad blocker extension runs the same lists there already.
    static func filtersWanted(in webView: WKWebView, on page: URL?) -> Bool {
        isEnabled && !isAllowed(on: page) && extensionBlocker(for: webView) == nil
    }

    /// Readies a document's site filters before it starts loading: the page's, or a frame's, which follows the page it's in.
    static func prepareFilters(in webView: WKWebView, for url: URL, mainFrame: Bool) async {
        let page = mainFrame ? url : webView.url
        await PageFilters.prepare(webView.configuration.userContentController, for: url, mainFrame: mainFrame,
                                  wanted: filtersWanted(in: webView, on: page))
    }

    /// Takes the site filters out of a web view where they're no longer wanted (blocking turned off, the site
    /// allowed, an ad blocker extension turned on). Pages see it from their next load.
    static func applyFilters(to webView: WKWebView, for url: URL?) {
        if !filtersWanted(in: webView, on: url) { PageFilters.clear(webView.configuration.userContentController) }
    }

    static func attach(to configuration: WKWebViewConfiguration) {
        // Where it's going isn't known yet: `apply` adds the regional one then.
        let lists = activeLists(for: nil)
        guard isEnabled, !lists.isEmpty else { return }
        lists.forEach(configuration.userContentController.add)
        BlockedScriptStandIns.apply(true, to: configuration.userContentController)
    }

    /// Puts the right lists on a page's web view for where it's going: none if blocking is off or the site
    /// is allowed, otherwise the bundled ones for the site (with the short one until they're all ready).
    static func apply(to webView: WKWebView, for url: URL?) {
        let controller = webView.configuration.userContentController
        let wanted = isEnabled && !isAllowed(on: url) ? activeLists(for: url) : []
        for list in ruleLists + [fallbackList].compactMap({ $0 }) where !wanted.contains(where: { $0 === list }) {
            controller.remove(list)
        }
        wanted.forEach(controller.add)
        // A library the lists stop that a site needs to start gets a harmless stand-in, where they're on.
        BlockedScriptStandIns.apply(!wanted.isEmpty, to: controller)
        applyFilters(to: webView, for: url)
    }

    // MARK: Fallback

    /// Ad networks and cross-site trackers. Kept short and well known on purpose: nothing that sites
    /// commonly depend on to work (no CDNs, no sign-in providers, no payment or captcha services).
    private static let fallbackDomains = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com", "adservice.google.com",
        "googletagservices.com", "2mdn.net", "adnxs.com", "adsrvr.org", "advertising.com", "amazon-adsystem.com",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "scorecardresearch.com", "quantserve.com",
        "quantcount.com", "moatads.com", "pubmatic.com", "rubiconproject.com", "openx.net", "casalemedia.com",
        "bidswitch.net", "smartadserver.com", "teads.tv", "yieldmo.com", "sharethrough.com", "33across.com",
        "media.net", "contextweb.com", "lijit.com", "sovrn.com", "indexww.com", "adform.net", "serving-sys.com",
        "zedo.com", "revcontent.com", "mgid.com", "zemanta.com", "hotjar.com", "mouseflow.com", "fullstory.com",
        "crazyegg.com", "luckyorange.com", "clarity.ms", "mixpanel.com", "amplitude.com", "segment.io",
        "segment.com", "heap.io", "heapanalytics.com", "kissmetrics.com", "chartbeat.com", "chartbeat.net",
        "newrelic.com", "nr-data.net", "bluekai.com", "krxd.net", "exelator.com", "demdex.net", "everesttech.net",
        "omtrdc.net", "2o7.net", "adsymptotic.com", "tapad.com", "agkn.com", "rlcdn.com", "liadm.com",
        "pippio.com", "addthis.com", "sharethis.com", "branch.io", "app-measurement.com", "bat.bing.com",
        "ads-twitter.com", "ads.linkedin.com", "analytics.tiktok.com", "ads.yahoo.com", "adroll.com",
        "perfectaudience.com", "steelhousemedia.com", "yandex.ru/metrika", "mc.yandex.ru", "top-fwz1.mail.ru",
    ]

    private static var fallbackJSON: String {
        let rules = fallbackDomains.map { domain -> String in
            let parts = domain.split(separator: "/", maxSplits: 1)
            let host = String(parts[0]).replacingOccurrences(of: ".", with: "\\\\.")
            let path = parts.count > 1 ? "/" + parts[1] : "[/:?]"
            return #"{"trigger":{"url-filter":"^https?://([^/]+\\.)?\#(host)\#(path)","load-type":["third-party"]},"action":{"type":"block"}}"#
        }
        return "[" + rules.joined(separator: ",") + "]"
    }
}

/// Ad blocker extensions. Where one is installed and on, and may run on YouTube, it runs the community lists' scriptlets
/// itself and Kavoom's site filters step aside, so two blockers never change the same page: in that profile, since
/// each profile has its own extensions. Kavoom's blocklists stay on beside it, as browsers' built-in blockers do beside
/// one: both only stop what their lists name, and a site you allow ads on in Kavoom is still allowed in Kavoom's lists.
enum AdBlockers {
    /// Each by the ID the Chrome Web Store gives it, with the name people know it by.
    static let known: [String: String] = [
        "ddkjiahejlhfcafbddmgiahcphecmpfh": "uBlock Origin Lite",
        "cjpalhdlnbpafiamejdnhcphjbkeiagm": "uBlock Origin",
        "bgnkhhnnamicmpeenaelnjfhikgbkllg": "AdGuard",
        "gighmmpiobklfepjocnamgkkbiglidom": "AdBlock",
        "cfhdojbkjhnklbpkdaibdccddilifddb": "Adblock Plus",
        "mlomiejdfkolichcflejclcbmpeaniij": "Ghostery",
    ]

    /// The ad blocker installed, on and allowed on YouTube in a profile, by name. Read from what the profile has
    /// installed, not from what's running, as for password managers: pages restored at launch already get it right.
    static func active(in profile: Profile) -> String? {
        guard #available(macOS 15.4, *) else { return nil }
        let installs = profile.installs
        let offSites = ExtensionStore.extensionsOffSites(in: profile)
        return active(among: known.keys.filter { id in
            guard installs.isEnabled(id), installs.isInstalled(id) else { return false }
            return reachesYouTube(access: installs.siteAccess(id), approved: installs.state(id)?.grantedMatchPatterns,
                                  sites: installs.accessSites(id), offSites: offSites)
        })
    }

    /// With several on, the first by name, so the answer doesn't change from one time to the next.
    static func active(among ids: [String]) -> String? { ids.compactMap { known[$0] }.sorted().first }

    /// Whether an extension may run on YouTube as its site access stands: everywhere it was approved for (nil until
    /// its first load records that, when it gets all it asks for), or only the sites listed or clicked on. A site
    /// where extensions are off is off for it too.
    static func reachesYouTube(access: ExtensionInstalls.SiteAccess, approved: [String]?, sites: [String], offSites: Set<String>) -> Bool {
        let youTube: Set<String> = ["youtube.com", "www.youtube.com", "m.youtube.com"]
        if !offSites.isDisjoint(with: youTube) { return false }
        switch access {
        case .all: return approved.map { $0.contains(where: coversYouTube) } ?? true
        case .click, .sites: return !youTube.isDisjoint(with: sites)
        }
    }

    /// Whether a match pattern ("<all_urls>", "*://*/*", "https://*.youtube.com/*") takes in YouTube's pages.
    static func coversYouTube(_ pattern: String) -> Bool {
        if pattern == "<all_urls>" { return true }
        guard let schemeEnd = pattern.range(of: "://") else { return false }
        let scheme = pattern[..<schemeEnd.lowerBound]
        guard scheme == "*" || scheme == "https" else { return false }
        let host = pattern[schemeEnd.upperBound...].prefix { $0 != "/" }
        return host == "*" || host == "*.youtube.com" || host == "www.youtube.com"
    }
}

extension Data {
    /// FNV-1a, stable across launches unlike `hashValue`. Puts the rules' version in a compiled list's name.
    nonisolated var hashValueStable: UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in self { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return hash
    }
}
