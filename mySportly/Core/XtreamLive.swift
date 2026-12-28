import Foundation

/// Decode a large live-channel response one record at a time. Optional fields
/// vary by panel. A malformed entry must not discard all the other channels.
public enum XtreamLive {
    private struct Context: Sendable {
        let source: UUID
        let groups: [String: String]
    }
    private static let context = CodingUserInfoKey(rawValue: "liveChannelContext")!

    public static func channels(_ data: Data, categories: Data?, sourceID: UUID) throws -> [Channel] {
        try Task.checkCancellation()
        let categories = categories.map(XtreamVOD.categories) ?? []
        let groups = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let decoder = JSONDecoder()
        decoder.userInfo[context] = Context(source: sourceID, groups: groups)
        let channels = try decoder.decode(Lineup.self, from: data).channels
        try Task.checkCancellation()
        guard !channels.isEmpty else { throw CatalogError.noChannels }
        return channels
    }

    private struct Stream: Decodable {
        let stream_id: XtreamValue
        let name: String
        let category_id, epg_channel_id, stream_icon, tv_archive, tv_archive_duration, language, country: XtreamValue?
    }

    private struct Lineup: Decodable {
        var channels: [Channel] = []

        init(from decoder: Decoder) throws {
            guard let context = decoder.userInfo[XtreamLive.context] as? Context else { throw CatalogError.noChannels }
            var rows = try decoder.unkeyedContainer(), seen = Set<String>()
            let count = min(rows.count ?? 0, 100_000)
            channels.reserveCapacity(count)
            seen.reserveCapacity(count)
            while !rows.isAtEnd {
                if rows.currentIndex.isMultiple(of: 128) { try Task.checkCancellation() }
                // Advance the container even when this entry isn't an object.
                let record = try rows.superDecoder()
                guard let stream = try? Stream(from: record), !stream.name.allSatisfy(\.isWhitespace) else { continue }
                let provider = stream.stream_id.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !provider.isEmpty, seen.insert(provider).inserted else { continue }
                let logo: URL? = stream.stream_icon.flatMap { icon in
                    guard let url = URL(string: icon.string), let scheme = url.scheme?.lowercased(),
                          scheme == "http" || scheme == "https", url.host != nil else { return nil }
                    return url
                }
                let archive = stream.tv_archive?.int == 1 ? max(0, stream.tv_archive_duration?.int ?? 0) : 0
                channels.append(Channel(id: StableID.channel(source: context.source, provider: provider),
                                        sourceID: context.source, providerID: provider, name: stream.name,
                                        group: context.groups[stream.category_id?.string ?? ""] ?? "",
                                        guideID: stream.epg_channel_id?.string.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                                        logo: logo, language: LocalePreferences.languageCode(stream.language?.string ?? ""),
                                        region: LocalePreferences.regionCode(stream.country?.string ?? ""),
                                        archiveDays: archive, quality: ChannelOrganizer.quality(stream.name)))
            }
        }
    }
}
