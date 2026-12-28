import Foundation

/// Connection details found in what a provider sent: a note, an email, a
/// PDF, a screenshot's text or a playlist. The user checks them in the source
/// form before anything connects.
public struct ProviderDetails: Equatable, Sendable {
    public var name: String?
    /// The Xtream server: scheme, host and port, no path.
    public var server: String?
    public var username: String?
    public var password: String?
    /// An M3U address that carries no Xtream login.
    public var playlistURL: String?
    /// An XMLTV guide that the Xtream server doesn't already supply.
    public var guideURL: String?
    public var connections: Int?

    public init(name: String? = nil, server: String? = nil, username: String? = nil, password: String? = nil,
                playlistURL: String? = nil, guideURL: String? = nil, connections: Int? = nil) {
        self.name = name; self.server = server; self.username = username; self.password = password
        self.playlistURL = playlistURL; self.guideURL = guideURL; self.connections = connections
    }

    /// Everything an Xtream source needs.
    public var hasLogin: Bool { server != nil && username != nil && password != nil }
    public var hasXtreamField: Bool { server != nil || username != nil || password != nil }
    public var isEmpty: Bool { self == ProviderDetails() }

    /// This one, with the fields it lacks taken from `other`.
    public func filling(from other: ProviderDetails) -> ProviderDetails {
        var result = self
        result.name = name ?? other.name
        result.server = server ?? other.server
        result.username = username ?? other.username
        result.password = password ?? other.password
        result.playlistURL = playlistURL ?? other.playlistURL
        result.guideURL = guideURL ?? other.guideURL
        result.connections = connections ?? other.connections
        return result
    }

    /// The Xtream fields still missing, for "Couldn't find the password".
    public var missingLogin: [String] {
        [(server, "server"), (username, "username"), (password, "password")].filter { $0.0 == nil }.map(\.1)
    }
}

/// Reads connection details with plain rules: logins inside addresses
/// (`get.php?username=…&password=…`, `/live/user/pass/1.ts`), labelled
/// lines ("Username: …", "Pass = …", "DNS - …") and bare server addresses.
/// Anything a model proposes is checked against the text with `verified`.
public enum ProviderDetailsParser {
    enum Field: CaseIterable { case username, password, server, port, playlist, guide, connections }

    /// Labels by field. Matched whole-word and case-insensitively, longest first.
    static let labels: [(Field, [String])] = [
        (.username, ["username", "user name", "user", "login", "login name", "user id", "userid",
                     "usuario", "nombre de usuario", "utilisateur", "nom d'utilisateur", "identifiant", "benutzername", "benutzer",
                     "nome utente", "utente", "gebruikersnaam", "kullanıcı adı", "kullanici adi", "usuário"]),
        (.password, ["password", "pass word", "pass", "passwd", "pwd", "pw", "contraseña", "contrasena", "clave",
                     "mot de passe", "mdp", "passwort", "kennwort", "senha", "wachtwoord", "şifre", "sifre", "parola"]),
        (.server, ["server url", "server address", "server", "host", "hostname", "portal url", "portal", "dns", "url",
                   "xtream url", "xtream codes url", "xtream", "api url", "domain", "servidor", "serveur", "address"]),
        (.port, ["port", "puerto"]),
        (.playlist, ["m3u url", "m3u link", "m3u plus", "m3u", "m3u8", "playlist url", "playlist link", "playlist"]),
        (.guide, ["epg url", "epg link", "epg", "xmltv url", "xmltv", "tv guide", "guide url", "guide"]),
        (.connections, ["max connections", "maximum connections", "connections", "connection", "max devices", "devices", "screens"]),
    ]
    private static let allLabels: [(Field, String)] = labels.flatMap { field, words in words.map { (field, $0) } }
        .sorted { $0.1.count > $1.1.count }
    private static let labelWords = Set(allLabels.map(\.1))
    /// `label: value`, `label = value`, `label - value`, `label → value`, `label is value`.
    private static let labelPattern: NSRegularExpression = {
        let names = allLabels.map { NSRegularExpression.escapedPattern(for: $0.1).replacingOccurrences(of: " ", with: "[ _]?") }.joined(separator: "|")
        return try! NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])(\(names))(?![\\p{L}\\p{N}])\\s*(?:\\([^)]{0,20}\\))?(\\s*[:=：]\\s*|\\s+[-–—>→]+\\s*|\\s*[–—→]+\\s*|\\s+is\\s+)(\\S*)",
                                        options: [.caseInsensitive])
    }()
    private static let urlPattern = try! NSRegularExpression(pattern: "https?://[^\\s\"'<>()\\[\\]{}|\\\\^`]+", options: [.caseInsensitive])
    /// `line.example.tv:8080` or `203.0.113.7:80`, with no scheme.
    private static let hostPortPattern = try! NSRegularExpression(
        pattern: "(?<![\\p{L}\\p{N}@./-])((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,24}|\\d{1,3}(?:\\.\\d{1,3}){3}):(\\d{2,5})(?![\\p{L}\\p{N}])",
        options: [.caseInsensitive])
    /// Sites that show up in provider messages but are never the server.
    private static let notServers = ["whatsapp.com", "wa.me", "t.me", "telegram.org", "telegram.me", "facebook.com", "instagram.com",
                                     "youtube.com", "youtu.be", "google.com", "apple.com", "paypal.com", "gmail.com", "outlook.com",
                                     "hotmail.com", "yahoo.com", "icloud.com", "twitter.com", "x.com", "tiktok.com", "discord.gg",
                                     "discord.com", "play.google.com", "apps.apple.com", "amazon.com", "bit.ly", "linktr.ee"]

    /// True for an M3U playlist rather than a message about one.
    public static func isPlaylist(_ text: String) -> Bool {
        text.drop { $0.isWhitespace || $0 == "\u{FEFF}" }.prefix(7).uppercased() == "#EXTM3U"
    }

    public static func parse(_ text: String) -> ProviderDetails {
        let playlist = isPlaylist(text)
        // A message is short; a playlist's login is in its first addresses.
        let text = normalized(String(text.prefix(playlist ? 4_000_000 : 1_000_000)))
        var details = ProviderDetails()
        // 1. Logins carried by addresses are exact; the most common one wins
        // (a playlist repeats its login on every line).
        var logins: [Login: (count: Int, first: Int)] = [:]
        var guides: [String] = [], playlists: [String] = [], portServers: [String] = [], bareServers: [String] = []
        for (position, address) in addresses(in: text).enumerated() {
            guard let url = URLComponents(string: address), let host = url.host, !host.isEmpty else { continue }
            if let login = login(in: url) {
                let seen = logins[login]
                logins[login] = ((seen?.count ?? 0) + 1, seen?.first ?? position)
                if isGuide(url) { guides.append(address) }
                continue
            }
            if isGuide(url) { guides.append(address) }
            else if isPlaylistAddress(url) { playlists.append(address) }
            else if let origin = origin(url), isServerCandidate(host) {
                if url.port != nil { portServers.append(origin) } else { bareServers.append(origin) }
            }
        }
        if let best = logins.max(by: { a, b in a.value.count != b.value.count ? a.value.count < b.value.count : a.value.first > b.value.first }) {
            details.server = best.key.server; details.username = best.key.username; details.password = best.key.password
        }
        // Channel names in a playlist aren't labels, and its own guide link is used on import.
        if playlist { return details }
        // 2. Labelled values fill what addresses didn't say.
        let labelled = labelledValues(in: text)
        var port: String?
        for (field, value) in labelled {
            switch field {
            case .username: if details.username == nil, let value = credential(value) { details.username = value }
            case .password: if details.password == nil, let value = credential(value) { details.password = value }
            case .server:
                guard details.server == nil, let url = URLComponents(string: withScheme(value)), let host = url.host,
                      isHost(host), isServerCandidate(host) else { continue }
                if login(in: url) == nil, isGuide(url) { guides.append(withScheme(value)); continue }
                if login(in: url) == nil, isPlaylistAddress(url) { playlists.append(withScheme(value)); continue }
                details.server = origin(url)
            case .port: if port == nil, let number = Int(value.filter(\.isNumber)), (1...65535).contains(number) { port = String(number) }
            case .playlist: if let url = URLComponents(string: withScheme(value)), url.host != nil, login(in: url) == nil { playlists.append(withScheme(value)) }
            case .guide: if let url = URLComponents(string: withScheme(value)), url.host != nil { guides.append(withScheme(value)) }
            case .connections:
                if details.connections == nil, let number = Int(value.prefix { $0.isNumber }), (1...16).contains(number) { details.connections = number }
            }
        }
        // 3. When nothing was labelled: an address with a port, a host:port, then any other address.
        if details.server == nil { details.server = portServers.first ?? hostPorts(in: text).first ?? bareServers.first }
        if let port, let server = details.server, var url = URLComponents(string: server), url.port == nil {
            url.port = Int(port); details.server = url.string
        }
        if !details.hasXtreamField { details.playlistURL = playlists.first.map(trimmedAddress) }
        // The Xtream server's own guide is used automatically; only another one is worth filling in.
        let serverHost = details.server.flatMap { URLComponents(string: $0)?.host?.lowercased() }
        details.guideURL = guides.map(trimmedAddress).first { guide in
            guard details.hasXtreamField, let url = URLComponents(string: guide) else { return true }
            return !(url.host?.lowercased() == serverHost && url.path.lowercased().hasSuffix("xmltv.php"))
        }
        return details
    }

    /// A name for the source from its server: "line.streamtv.cc" → "Streamtv".
    public static func suggestedName(server: String?) -> String? {
        guard let host = server.flatMap({ URLComponents(string: $0)?.host?.lowercased() }),
              host.contains(where: \.isLetter) else { return nil }
        let generic: Set<String> = ["www", "line", "lines", "tv", "iptv", "portal", "live", "dns", "srv", "server", "cdn", "api",
                                    "panel", "my", "go", "stream", "streams", "m3u", "xtream", "ott", "app", "web", "main"]
        var parts = host.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return host.capitalized }
        parts.removeLast() // the top-level domain
        if parts.count >= 2, ["co", "com", "net", "org"].contains(parts.last!) { parts.removeLast() }
        let label = parts.reversed().first { !generic.contains($0) && $0.contains(where: \.isLetter) && $0.count >= 3 } ?? parts.last!
        return label.prefix(1).uppercased() + label.dropFirst()
    }

    /// The lines most likely to hold connection details, for a model with a
    /// small context: lines with an address, a label or a value-like token,
    /// and the line after each label.
    public static func excerpt(_ text: String, limit: Int = 2_500) -> String {
        let text = normalized(text)
        if text.count <= limit { return text }
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var keep = IndexSet()
        for (index, line) in lines.enumerated() where !line.isEmpty {
            let range = NSRange(line.startIndex..., in: line)
            let match = labelPattern.matches(in: line, range: range).last
            // A label with its value on the next line brings that line along.
            let valueBelow = match.map { $0.range(at: 3).length == 0 } ?? false || isBareLabel(line)
            if match != nil || valueBelow || urlPattern.firstMatch(in: line, range: range) != nil || hostPortPattern.firstMatch(in: line, range: range) != nil {
                keep.insert(index)
                if valueBelow, index + 1 < lines.count { keep.insert(index + 1) }
            }
        }
        var result = "", seen = Set<String>()
        for index in keep where seen.insert(lines[index]).inserted {
            let line = String(lines[index].prefix(300))
            if result.count + line.count + 1 > limit { break }
            result += line + "\n"
        }
        return result.isEmpty ? String(text.prefix(limit)) : result
    }

    /// Keeps only what appears in the text: a model may misread, never invent.
    public static func verified(_ proposed: ProviderDetails, in text: String) -> ProviderDetails {
        let text = normalized(text), lowered = text.lowercased()
        var result = ProviderDetails()
        func present(_ value: String?, caseSensitive: Bool = true) -> String? {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty, value.count <= 200,
                  !labelWords.contains(value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":"))) else { return nil }
            return (caseSensitive ? text.contains(value) : lowered.contains(value.lowercased())) ? value : nil
        }
        result.username = present(proposed.username).flatMap(credential)
        result.password = present(proposed.password).flatMap(credential)
        if let server = proposed.server?.trimmingCharacters(in: .whitespacesAndNewlines), let url = URLComponents(string: withScheme(server)),
           let host = url.host, isHost(host), isServerCandidate(host), lowered.contains(host.lowercased()) {
            // A port the text doesn't mention is a guess.
            if let port = url.port, !text.contains(String(port)) { result.server = origin(url, keepingPort: false) }
            else { result.server = origin(url) }
        }
        result.playlistURL = present(proposed.playlistURL).flatMap { URLComponents(string: withScheme($0))?.host != nil ? withScheme($0) : nil }
        result.guideURL = present(proposed.guideURL).flatMap { URLComponents(string: withScheme($0))?.host != nil ? withScheme($0) : nil }
        if let count = proposed.connections, (1...16).contains(count), text.contains(String(count)) { result.connections = count }
        if let name = present(proposed.name, caseSensitive: false), name.count <= 40, name != result.username, name != result.password,
           name.contains(where: \.isLetter) { result.name = name }
        return result
    }

    // MARK: - Pieces

    struct Login: Hashable { let server: String, username: String, password: String }

    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "[\u{200B}-\u{200D}\u{2060}]", with: "", options: .regularExpression)
    }

    static func addresses(in text: String, limit: Int = 2_000) -> [String] {
        var result: [String] = []
        urlPattern.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, stop in
            guard let match, let range = Range(match.range, in: text) else { return }
            result.append(trimmedAddress(String(text[range])))
            if result.count >= limit { stop.pointee = true }
        }
        return result
    }

    static func trimmedAddress(_ address: String) -> String {
        var address = address
        while let last = address.last, ".,;:!?*_".contains(last) { address.removeLast() }
        return address
    }

    /// A login in `get.php?username=…&password=…` or `/live/user/pass/123.ts`.
    static func login(in url: URLComponents) -> Login? {
        guard let origin = origin(url) else { return nil }
        let items = url.queryItems ?? []
        func item(_ names: [String]) -> String? {
            items.first { names.contains($0.name.lowercased()) }?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        if let user = item(["username", "user", "u"]), let pass = item(["password", "pass", "p"]) {
            return Login(server: origin, username: user, password: pass)
        }
        let parts = url.path.split(separator: "/").map(String.init)
        var rest = parts[...]
        if let first = rest.first, ["live", "movie", "movies", "series"].contains(first.lowercased()) { rest = rest.dropFirst() }
        guard rest.count == 3, let file = rest.last,
              file.split(separator: ".").first.map({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) == true else { return nil }
        let user = rest[rest.startIndex], pass = rest[rest.startIndex + 1]
        guard !user.contains("."), !["live", "movie", "series", "timeshift", "hls", "play"].contains(user.lowercased()) else { return nil }
        return Login(server: origin, username: user.removingPercentEncoding ?? user, password: pass.removingPercentEncoding ?? pass)
    }

    static func isGuide(_ url: URLComponents) -> Bool {
        let path = url.path.lowercased(), host = url.host?.lowercased() ?? ""
        return path.hasSuffix("xmltv.php") || path.hasSuffix(".xml") || path.hasSuffix(".xml.gz") || path.contains("epg") || host.hasPrefix("epg.")
    }

    static func isPlaylistAddress(_ url: URLComponents) -> Bool {
        let path = url.path.lowercased()
        return path.hasSuffix("get.php") || path.hasSuffix(".m3u") || (path.hasSuffix(".m3u8") && !path.contains("/live/"))
            || (url.queryItems ?? []).contains { $0.name.lowercased() == "type" && ($0.value ?? "").lowercased().hasPrefix("m3u") }
    }

    /// scheme://host[:port], or nil without a host.
    static func origin(_ url: URLComponents, keepingPort: Bool = true) -> String? {
        guard let host = url.host, !host.isEmpty else { return nil }
        var origin = URLComponents()
        origin.scheme = (url.scheme ?? "http").lowercased(); origin.host = host.lowercased()
        if keepingPort { origin.port = url.port }
        return origin.string
    }

    static func withScheme(_ value: String) -> String {
        value.range(of: "^[a-z][a-z0-9+.-]*://", options: [.regularExpression, .caseInsensitive]) == nil ? "http://" + value : value
    }

    static func isHost(_ host: String) -> Bool {
        let host = host.lowercased()
        if host == "localhost" { return true }
        if host.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil { return true }
        return host.range(of: #"^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,24}$"#, options: .regularExpression) != nil
    }

    static func isServerCandidate(_ host: String) -> Bool {
        let host = host.lowercased()
        return !notServers.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    static func hostPorts(in text: String) -> [String] {
        var result: [String] = []
        hostPortPattern.enumerateMatches(in: text, range: NSRange(text.startIndex..., in: text)) { match, _, _ in
            guard let match, let range = Range(match.range, in: text) else { return }
            let value = String(text[range])
            if let url = URLComponents(string: "http://" + value), let host = url.host, isServerCandidate(host), let origin = origin(url) {
                result.append(origin)
            }
        }
        return result
    }

    /// Every labelled value in reading order. A label alone on its line takes
    /// the next line ("Username" / "john123"), as screenshots often read.
    static func labelledValues(in text: String) -> [(Field, String)] {
        let lines = text.components(separatedBy: "\n")
        var result: [(Field, String)] = []
        for (index, line) in lines.enumerated() {
            let matches = labelPattern.matches(in: line, range: NSRange(line.startIndex..., in: line))
            var previousEnd: String.Index?
            for match in matches {
                guard let labelRange = Range(match.range(at: 1), in: line), let separatorRange = Range(match.range(at: 2), in: line),
                      let valueRange = Range(match.range(at: 3), in: line), let matchRange = Range(match.range, in: line) else { continue }
                let label = line[labelRange].lowercased().replacingOccurrences(of: "_", with: " ")
                guard let field = allLabels.first(where: { $0.1 == label || $0.1.replacingOccurrences(of: " ", with: "") == label })?.0 else { continue }
                // "The pass is valid until…" isn't a label: one starts its line, follows
                // a bullet, number or symbol, another label's value, or "your".
                let before = line[(previousEnd ?? line.startIndex)..<labelRange.lowerBound].trimmingCharacters(in: .whitespaces)
                let starts = before.isEmpty || previousEnd != nil && !before.contains(" ")
                    || before.last.map { !$0.isLetter } == true || before.lowercased().hasSuffix("your")
                previousEnd = matchRange.upperBound
                guard starts else { continue }
                var value = String(line[valueRange])
                let prose = line[separatorRange].trimmingCharacters(in: .whitespaces).lowercased() == "is"
                if isLabel(value) { continue }
                if value.isEmpty {
                    // The value on the next non-empty line.
                    guard let next = lines[(index + 1)...].first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
                        .trimmingCharacters(in: .whitespaces), !next.contains(" "),
                          labelPattern.firstMatch(in: next, range: NSRange(next.startIndex..., in: next)) == nil else { continue }
                    value = next
                }
                value = unwrapped(value)
                if prose, value.hasSuffix(".") { value.removeLast() }
                while let last = value.last, ",;|".contains(last) { value.removeLast() }
                if !value.isEmpty { result.append((field, value)) }
            }
            // "Username" alone, with its value on the next line.
            if matches.isEmpty, let field = bareLabel(line) {
                if let next = lines[(index + 1)...].first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?.trimmingCharacters(in: .whitespaces),
                   !next.contains(" "), !isLabel(next), bareLabel(next) == nil {
                    result.append((field, unwrapped(next)))
                }
                continue
            }
            // "Username john123": a label and one value, nothing else on the line.
            if matches.isEmpty {
                let words = line.split(whereSeparator: \.isWhitespace)
                if words.count >= 2 {
                    // Only unambiguous labels: "Login details" isn't a login.
                    let label = words.dropLast().joined(separator: " ").lowercased()
                    if !["login", "login name", "user", "pass", "pw", "pwd", "url", "address", "domain", "xtream", "utente"].contains(label),
                       let field = allLabels.first(where: { $0.1 == label })?.0, [.username, .password, .server, .port].contains(field) {
                        result.append((field, unwrapped(String(words.last!))))
                    }
                }
            }
        }
        return result
    }

    /// The field of a line that is only a label ("Password", "User Name:").
    static func bareLabel(_ line: String) -> Field? {
        let label = line.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: ":：")).lowercased()
            .replacingOccurrences(of: "_", with: " ")
        return allLabels.first { $0.1 == label }?.0
    }
    static func isBareLabel(_ line: String) -> Bool { bareLabel(line) != nil }

    static func isLabel(_ value: String) -> Bool {
        labelWords.contains(value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ":=")))
    }

    /// Strips quotes, backticks, brackets and Markdown emphasis around a value.
    static func unwrapped(_ value: String) -> String {
        var value = value
        let pairs: [(String, String)] = [("**", "**"), ("__", "__"), ("\"", "\""), ("'", "'"), ("`", "`"), ("“", "”"), ("‘", "’"),
                                         ("«", "»"), ("<", ">"), ("(", ")"), ("[", "]")]
        var changed = true
        while changed {
            changed = false
            for (open, close) in pairs where value.count > open.count + close.count && value.hasPrefix(open) && value.hasSuffix(close) {
                value = String(value.dropFirst(open.count).dropLast(close.count)); changed = true
            }
        }
        return value
    }

    /// A username or password, or nil for a placeholder ("********", "<your password>").
    static func credential(_ value: String) -> String? {
        let value = unwrapped(value.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !value.isEmpty, value.count <= 128, !value.contains(where: \.isWhitespace), !isLabel(value),
              !value.allSatisfy({ "*•●·xX#.-_?".contains($0) }),
              !["n/a", "none", "null", "hidden", "same", "yours", "your"].contains(value.lowercased()),
              !value.lowercased().contains("your"), !"<[{".contains(value.first!),
              value.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
        return value
    }
}
