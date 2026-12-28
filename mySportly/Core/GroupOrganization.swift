import Foundation

/// A browsing group, never a merged/replaced playable stream. Its identity has
/// no provider stream ID, URL, ordinal, quality, or process-random hash in it.
public struct CatalogNameGroup: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let fingerprint: String
    public let channelIDs: [String]
    public let titles: [String]
    public let providerGroups: [String]
    public let language: String
    public let region: String
    public let localPath: [String]
    public let family: Bool
    public func sampleTitles(limit: Int = 8) -> [String] {
        guard limit > 1, titles.count > limit else { return Array(titles.prefix(max(0, limit))) }
        return (0..<limit).map { titles[$0 * (titles.count - 1) / (limit - 1)] }
    }
}

public enum GroupPlacementStatus: String, Codable, Sendable { case classified, needsReview, needsName }
public struct GroupPlacement: Codable, Identifiable, Sendable {
    public static let currentDecisionVersion = 5
    public let id: String
    public let fingerprint: String
    public var path: [String]
    public var confidence: Double
    public var status: GroupPlacementStatus
    public var origin: String
    public var proposedName: String?
    public var manual: Bool
    public var family: Bool?
    public var decisionVersion: Int?
    public init(group: CatalogNameGroup, path: [String], confidence: Double, status: GroupPlacementStatus, origin: String, proposedName: String? = nil, manual: Bool = false) {
        id = group.id; fingerprint = group.fingerprint; self.path = path; self.confidence = confidence
        self.status = status; self.origin = origin; self.proposedName = proposedName; self.manual = manual
        family = group.family; decisionVersion = Self.currentDecisionVersion
    }
    public func applies(to group: CatalogNameGroup) -> Bool {
        isReusable(for: group) && status == .classified && !path.isEmpty
    }
    public func isReusable(for group: CatalogNameGroup) -> Bool {
        id == group.id && (manual || (fingerprint == group.fingerprint && decisionVersion == Self.currentDecisionVersion))
    }
}

public struct TaxonomyNode: Identifiable, Hashable, Codable, Sendable {
    public let path: [String]
    public var label: String { path.last ?? "" }
    public var id: String { Self.id(for: path) }
    public var parentID: String? { path.count > 1 ? Self.id(for: Array(path.dropLast())) : nil }
    public static func id(for path: [String]) -> String { "node." + StableID.hash(path.map(GroupNames.normalized).joined(separator: "/")) }
}

/// The initial choices are seeds. Accepted new paths extend the same tree; no
/// model response is decoded into a fixed category or sport enum.
public struct GroupTaxonomy: Sendable {
    public private(set) var nodes: [String: TaxonomyNode] = [:]
    public init(paths: [[String]] = []) {
        for path in paths { add(path) }
    }
    public func canonical(_ path: [String]) -> [String] {
        var result: [String] = []
        for label in path {
            let next = result + [label.trimmingCharacters(in: .whitespacesAndNewlines)]
            result = nodes[TaxonomyNode.id(for: next)]?.path ?? next
        }
        return result
    }
    public mutating func add(_ path: [String]) {
        guard !path.isEmpty, path.count <= 4, path.allSatisfy(GroupNames.validLabel) else { return }
        for count in 1...path.count {
            let node = TaxonomyNode(path: canonical(Array(path.prefix(count))))
            if nodes[node.id] == nil { nodes[node.id] = node }
        }
    }
    public func children(of path: [String]) -> [TaxonomyNode] {
        let parent = path.isEmpty ? nil : TaxonomyNode.id(for: path)
        return nodes.values.filter { $0.parentID == parent }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }
    public static var seedPaths: [[String]] {
        ChannelCategory.allCases.filter { $0 != .unknown }.map { [$0.rawValue] } +
        ChannelSport.allCases.map { ["Sports", $0.title] }
    }
}

public enum GroupNames {
    private static let sensitive = try! NSRegularExpression(pattern: #"(?i)(?:https?://|www\.)\S+|\b(?:apikey_|sk-)[A-Za-z0-9_-]+"#)
    private static let posix = Locale(identifier: "en_US_POSIX")
    public static func normalized(_ text: String) -> String {
        // Most provider labels are ASCII. Avoid a Foundation fold and an
        // array of substrings for each word, preserving the Unicode path.
        if text.utf8.allSatisfy({ $0 < 128 }) {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(text.utf8.count)
            var separator = false
            for byte in text.utf8 {
                if (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) {
                    if separator { bytes.append(32); separator = false }
                    bytes.append((65...90).contains(byte) ? byte + 32 : byte)
                } else { separator = !bytes.isEmpty }
            }
            return String(decoding: bytes, as: UTF8.self)
        }
        return text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: posix)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }
    public static func clean(_ text: String) -> String {
        let stripped = sensitive.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        return String(stripped.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(180))
    }
    public static func validLabel(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && value.count <= 48 && value == clean(value) && !value.contains("/") &&
            value.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || " &'-".unicodeScalars.contains($0) }
    }
    static let regions = Set(Locale.Region.isoRegions.map { $0.identifier.lowercased() })
    static let formatting: Set<String> = ["hd", "fhd", "uhd", "sd", "4k", "8k", "hevc", "h264", "h265"]
    static let coverageFormatting: Set<String> = ["ppv", "live", "replay", "backup", "alt", "exclusive", "raw"]
    static func base(_ name: String) -> String {
        baseOfCleanName(clean(name))
    }
    fileprivate static func baseOfCleanName(_ name: String) -> String {
        normalized(name).split(separator: " ").map(String.init).filter { !formatting.contains($0) }.joined(separator: " ")
    }
    private static let slotPatterns = [
        #"^(?:[A-Z]{2}\s+)?\(?([\p{L}][\p{L}& +\-]{1,23}?)\s+\d{1,4}\s*\)?\s*[:|]"#,
        #"^(?:[A-Z]{2}\s+)?([\p{L}][\p{L}& +\-]{1,23}?)\s*:\s*\d{1,4}\s+(?:name|live|start)\s*:"#,
        #":\s*([\p{L}][\p{L}& +\-]{1,23}?)\s+\d{1,3}(?:\s+(?:HD|FHD|UHD|4K))?\s*$"#
    ].compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }
    /// Explicit sports-slot syntax supplies identity, while the changing event
    /// remains evidence for game matching. No league-name allowlist is used.
    static func slotFamily(_ title: String, sports: Bool) -> String? {
        guard sports else { return nil }
        return slotFamilyOfCleanName(clean(title))
    }
    fileprivate static func slotFamilyOfCleanName(_ clean: String) -> String? {
        for pattern in slotPatterns {
            guard let match = pattern.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
                  let range = Range(match.range(at: 1), in: clean) else { continue }
            let label = base(String(clean[range]))
            if !label.isEmpty, !regions.contains(label), label.count <= 24 { return label }
        }
        return nil
    }
}

public struct CatalogGroupIndex: Sendable {
    public let groups: [CatalogNameGroup]
    public let byID: [String: CatalogNameGroup]
    public let channelGroup: [String: String]
    public let placements: [String: GroupPlacement]
    public let paths: [String: [String]]
    public let taxonomy: GroupTaxonomy
    public init(channels: [Channel], metadata: [String: ChannelMetadata], placements: [String: GroupPlacement] = [:]) throws {
        struct Candidate {
            let channel: Channel; let details: ChannelMetadata; let clean: String; let base: String; let numbered: String?; let prefix: String?; let slot: String?
            var edition: String { details.region + "|" + details.language }
        }
        var candidates: [Candidate] = [], numberedCounts: [String: Set<String>] = [:], prefixCounts: [String: Set<String>] = [:]
        candidates.reserveCapacity(channels.count)
        var prefixCache: [String: String] = [:]
        for (offset, channel) in channels.enumerated() {
            if offset.isMultiple(of: 256) { try Task.checkCancellation() }
            guard let details = metadata[channel.id] else { continue }
            let clean = GroupNames.clean(channel.name)
            let base = GroupNames.baseOfCleanName(clean), words = base.split(separator: " ").map(String.init)
            let numbered = words.count > 1 && words.last!.allSatisfy(\.isNumber) && words.last!.count <= 3 ? words.dropLast().joined(separator: " ") : nil
            // Only an explicit provider prefix ("NFL | ...") is a family.
            // Ordinary first words such as "New York" never merge unrelated names.
            var prefix: String?
            if channel.name.contains("|") {
                let segment = String(channel.name.prefix { $0 != "|" && $0 != ":" })
                let value = prefixCache[segment] ?? GroupNames.base(segment)
                if prefixCache.count < 512 { prefixCache[segment] = value }
                if (2...24).contains(value.count), !GroupNames.regions.contains(value) { prefix = value }
            }
            let candidate = Candidate(channel: channel, details: details, clean: clean, base: base, numbered: numbered, prefix: prefix,
                slot: details.category == "Sports" ? GroupNames.slotFamilyOfCleanName(clean) : nil)
            candidates.append(candidate)
            if let numbered { numberedCounts[candidate.edition + "|" + numbered, default: []].insert(base) }
            if let prefix { prefixCounts[candidate.edition + "|" + prefix, default: []].insert(base) }
        }
        var buckets: [String: [Candidate]] = [:]
        for (offset, candidate) in candidates.enumerated() {
            if offset.isMultiple(of: 256) { try Task.checkCancellation() }
            let base: String
            if let slot = candidate.slot { base = slot }
            else if let numbered = candidate.numbered, (numberedCounts[candidate.edition + "|" + numbered, default: []].count >= 2 || placements["names.v1." + StableID.hash(candidate.edition + "|" + numbered)]?.family == true) { base = numbered }
            else if let prefix = candidate.prefix, (prefixCounts[candidate.edition + "|" + prefix, default: []].count >= 2 || placements["names.v1." + StableID.hash(candidate.edition + "|" + prefix)]?.family == true) { base = prefix }
            else { base = candidate.base }
            // Empty names are not reliable evidence for combining streams.
            let identity = base.isEmpty ? candidate.channel.id : base
            buckets[candidate.edition + "|" + identity, default: []].append(candidate)
        }
        var groups: [CatalogNameGroup] = [], channelGroup: [String: String] = [:], paths: [String: [String]] = [:]
        var taxonomy = GroupTaxonomy(paths: GroupTaxonomy.seedPaths)
        groups.reserveCapacity(buckets.count)
        channelGroup.reserveCapacity(channels.count)
        paths.reserveCapacity(buckets.count)
        var cleanProviders: [String: String] = [:], normalizedProviders: [String: String] = [:]
        var knownPaths: [[String]: [String]] = [:]
        for (identity, members) in buckets {
            try Task.checkCancellation()
            let first = members[0], id = "names.v1." + StableID.hash(identity)
            let base = identity.components(separatedBy: "|").last ?? first.base
            let originalWords = first.clean.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.map { (normalized: GroupNames.normalized($0), original: $0) }
            let name = base.split(separator: " ").map { word -> String in
                if let original = originalWords.first(where: { $0.normalized == word })?.original, original == original.uppercased() { return original }
                return word.capitalized
            }.joined(separator: " ")
            let categories = Set(members.map { $0.details.category })
            let sports = Set(members.compactMap { $0.details.sport })
            var local: [String] = []
            if categories.count == 1, let category = categories.first, category != "Unsorted" {
                local = [category]
                if category == "Sports", sports.count == 1, let sport = sports.first { local.append(sport.title) }
            }
            if local.count == 2, members.count > 1 {
                let labelWords = name.split(separator: " ").filter {
                    let normalized = GroupNames.normalized(String($0))
                    return !GroupNames.regions.contains(normalized) && !GroupNames.coverageFormatting.contains(normalized)
                }
                let label = labelWords.joined(separator: " ")
                if labelWords.count <= 2, label.count <= 24, !label.contains(where: \.isNumber),
                   !local.contains(where: { GroupNames.normalized($0) == GroupNames.normalized(label) }), GroupNames.validLabel(label) {
                    local.append(label)
                }
            }
            let providers = Array(Set(members.map { member -> String in
                let raw = member.channel.group
                if let cached = cleanProviders[raw] { return cached }
                let clean = GroupNames.clean(raw)
                cleanProviders[raw] = clean
                return clean
            })).sorted()
            let providerKey = providers.map { provider -> String in
                if let cached = normalizedProviders[provider] { return cached }
                let normalized = GroupNames.normalized(provider)
                normalizedProviders[provider] = normalized
                return normalized
            }.joined(separator: "|")
            let fingerprint = StableID.hash(identity + "|" + providerKey)
            let group = CatalogNameGroup(id: id, name: name, fingerprint: fingerprint,
                channelIDs: members.map { $0.channel.id }.sorted(), titles: Array(Set(members.map(\.clean))).sorted(),
                providerGroups: providers, language: first.details.language, region: first.details.region, localPath: local,
                family: members.contains { $0.slot == base || $0.numbered == base || $0.prefix == base })
            groups.append(group)
            let placement = placements[id]
            let proposed = placement?.applies(to: group) == true ? placement!.path : local
            if let path = knownPaths[proposed] { paths[id] = path }
            else {
                let path = taxonomy.canonical(proposed)
                taxonomy.add(path)
                knownPaths[proposed] = path
                paths[id] = path
            }
            for member in members { channelGroup[member.channel.id] = id }
        }
        groups.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        self.groups = groups
        byID = Dictionary(uniqueKeysWithValues: self.groups.map { ($0.id, $0) })
        self.channelGroup = channelGroup; self.placements = placements; self.paths = paths; self.taxonomy = taxonomy
    }
    public func path(for channelID: String) -> [String] { channelGroup[channelID].flatMap { paths[$0] } ?? [] }
    public func pending(in audience: ChannelAudience) -> [CatalogNameGroup] {
        groups.filter { group in
            audience.includes(language: group.language, region: group.region) &&
            placements[group.id]?.isReusable(for: group) != true
        }
    }
    public static func savedPlacements(_ values: [String: Data]) -> [String: GroupPlacement] {
        let decoder = JSONDecoder()
        return values.filter { $0.key.hasPrefix("taxonomy.placement.") }.values.reduce(into: [:]) { result, data in
            if let placement = try? decoder.decode(GroupPlacement.self, from: data) { result[placement.id] = placement }
        }
    }
}
