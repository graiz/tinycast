import Foundation

/// Which copied links may be fetched for a social card, and how a page's card is read.
enum LinkPreviewPolicy {
    /// The web address a copied link names, scheme-less ones as https; nil for any other scheme.
    static func url(for text: String) -> URL? {
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains(where: \.isWhitespace) else { return nil }
        // `mailto:` or `tel:` names a scheme of its own; a host's colon only ever follows a dot.
        if !token.contains("://"), let colon = token.firstIndex(of: ":"),
            !token[..<colon].contains(".")
        {
            return nil
        }
        let candidate = token.contains("://") ? token : "https://" + token
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https", let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }

    /// Opening a link is not always harmless: a magic sign-in, a reset or a signed download can be
    /// spent by the fetch itself, so anything that looks like one waits for Load Preview.
    static func allowsAutomaticFetch(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased(), !isPrivate(host) else { return false }
        if url.user() != nil || url.password() != nil { return false }
        let segments = url.pathComponents.map { $0.lowercased() }
        if segments.contains(where: { segment in riskyPathWords.contains { segment.contains($0) } }) {
            return false
        }
        let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .map { $0.name.lowercased() } ?? []
        return !names.contains { name in riskyQueryWords.contains { name.contains($0) } }
    }

    /// True for a local or private host, which a fetch must never reach.
    static func isPrivate(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || host.hasSuffix(".internal") || host.hasSuffix(".lan") || host.hasSuffix(".home.arpa")
            || !host.contains(".") && !host.contains(":")
        {
            return true
        }
        if host.contains(":") {
            return host == "::1" || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe80")
        }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4 else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (127, _), (0, _), (169, 254), (192, 168): return true
        case (172, 16...31), (100, 64...127): return true
        default: return false
        }
    }

    private static let riskyQueryWords = [
        "token", "code", "key", "sig", "auth", "otp", "reset", "magic", "session", "password", "secret",
        "ticket", "nonce", "jwt", "access", "verify", "confirm", "invite", "login", "credential"
    ]

    private static let riskyPathWords = [
        "reset", "verify", "confirm", "magic", "login", "signin", "sign-in", "unsubscribe", "invite",
        "activate", "oauth", "callback", "auth", "download", "token"
    ]

    // MARK: - Reading a page

    struct Card: Equatable, Sendable {
        var title: String?
        var imageURL: URL?
    }

    /// Open Graph first, then Twitter's tags, then the page's own `<title>`.
    static func card(inHTML html: String, baseURL: URL) -> Card {
        var properties: [String: String] = [:]
        for tag in matches(of: #"<meta\b[^>]*>"#, in: html) {
            let attributes = self.attributes(in: tag)
            guard let key = (attributes["property"] ?? attributes["name"])?.lowercased(),
                let content = attributes["content"], !content.isEmpty, properties[key] == nil
            else { continue }
            properties[key] = decodeEntities(content)
        }
        let imageKeys = ["og:image:secure_url", "og:image:url", "og:image", "twitter:image", "twitter:image:src"]
        let image = imageKeys.lazy.compactMap { properties[$0] }.first
            .flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces), relativeTo: baseURL)?.absoluteURL }
            .flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        let pageTitle = firstGroup(of: #"<title[^>]*>([^<]*)</title>"#, in: html).map(decodeEntities)
        let title = [properties["og:title"], properties["twitter:title"], pageTitle]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return Card(title: title.map { String($0.prefix(200)) }, imageURL: image)
    }

    private static func attributes(in tag: String) -> [String: String] {
        let pattern = #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [:] }
        var result: [String: String] = [:]
        let range = NSRange(tag.startIndex..., in: tag)
        for match in regex.matches(in: tag, range: range) {
            guard let name = Range(match.range(at: 1), in: tag).map({ tag[$0].lowercased() }) else { continue }
            let value = (2...4).lazy.compactMap { Range(match.range(at: $0), in: tag) }.first.map { String(tag[$0]) }
            if let value, result[name] == nil { result[name] = value }
        }
        return result
    }

    private static func matches(of pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }

    private static func firstGroup(of pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
            let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    private static func decodeEntities(_ text: String) -> String {
        var result = text
        for (entity, character) in [
            ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"), ("&lt;", "<"), ("&gt;", ">"),
            ("&nbsp;", " "), ("&#8211;", "–"), ("&#8212;", "—"), ("&ndash;", "–"), ("&mdash;", "—"),
            ("&amp;", "&")
        ] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return result
    }
}
