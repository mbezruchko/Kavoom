import Foundation

/// Kavoom's own tool for the chat's model (`find_pictures`): pictures from Wikimedia Commons, freely licensed, found
/// by its search with no key. Only the words the model searches for go there, without cookies; the pictures come
/// as its thumbnails, a click going to each one's page there.
nonisolated enum AIPictureSearch {
    static let endpoint = URL(string: "https://commons.wikimedia.org/w/api.php")!
    /// Wikimedia asks every program to say what it is.
    static let userAgent = "Kavoom/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1") (macOS web browser; picture search in its AI chat)"

    /// The request for `count` pictures of `query`.
    static func request(_ query: String, count: Int) -> URLRequest? {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "action", value: "query"), URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "formatversion", value: "2"), URLQueryItem(name: "generator", value: "search"),
            // Photos and drawings, not documents, sounds or videos.
            URLQueryItem(name: "gsrsearch", value: "\(query) filetype:bitmap"), URLQueryItem(name: "gsrnamespace", value: "6"),
            URLQueryItem(name: "gsrlimit", value: String(min(count * 2, 20))), URLQueryItem(name: "prop", value: "imageinfo"),
            URLQueryItem(name: "iiprop", value: "url|mime"), URLQueryItem(name: "iiurlwidth", value: "640"),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Up to `count` pictures of `query`, best matches first.
    static func find(_ query: String, count: Int, session: URLSession = .cookieless) async throws -> [AIImageRef] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let request = request(words, count: count) else { return [] }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw AIChatError(.badResponse) }
        return pictures(in: data, count: count)
    }

    /// The pictures in Commons' answer: photos and drawings in the formats the chat shows, in the search's order.
    static func pictures(in data: Data, count: Int) -> [AIImageRef] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = (object["query"] as? [String: Any])?["pages"] as? [[String: Any]] else { return [] }
        let shown: Set<String> = ["image/jpeg", "image/png", "image/webp", "image/gif"]
        let ranked = pages.sorted { ($0["index"] as? Int ?? .max) < ($1["index"] as? Int ?? .max) }
        var out: [AIImageRef] = []
        for page in ranked {
            guard let info = (page["imageinfo"] as? [[String: Any]])?.first, let mime = info["mime"] as? String, shown.contains(mime),
                  let thumb = (info["thumburl"] as? String ?? info["url"] as? String).flatMap(URL.init(string:)) else { continue }
            let link = (info["descriptionurl"] as? String).flatMap(URL.init(string:))
            out.append(AIImageRef(url: thumb, link: link, title: title(page["title"] as? String)))
            if out.count == count { break }
        }
        return out
    }

    /// "File:Nile crocodile head.jpg" as "Nile crocodile head".
    static func title(_ file: String?) -> String? {
        guard var name = file else { return nil }
        if let colon = name.firstIndex(of: ":") { name = String(name[name.index(after: colon)...]) }
        if let dot = name.lastIndex(of: "."), name.distance(from: dot, to: name.endIndex) <= 5 { name = String(name[..<dot]) }
        return name.replacingOccurrences(of: "_", with: " ")
    }

    /// What the model is told it found.
    static func describe(_ pictures: [AIImageRef], query: String) -> String {
        guard !pictures.isEmpty else { return "No pictures of “\(query)” were found on Wikimedia Commons. Try other words, in English." }
        let list = pictures.enumerated().map { index, picture in
            "\(index + 1). \(picture.title ?? "Picture") — \(picture.url.absoluteString)"
        }
        return "Found \(pictures.count) pictures of “\(query)” on Wikimedia Commons; they're shown to the person above your reply:\n"
            + list.joined(separator: "\n")
    }
}
