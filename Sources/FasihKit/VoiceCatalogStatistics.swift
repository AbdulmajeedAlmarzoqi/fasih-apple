import Foundation

/// GitHub reports counts and publication dates on the assets of the “voices” release.
/// These are for display only. Neither the download location nor the digest comes from this feed.
public struct VoiceCatalogStatistics: Sendable {
    public enum Order: Hashable, Sendable { case name, downloads, newest, smallest }

    public struct Entry: Sendable {
        public let downloads: Int
        public let published: Date?
    }

    private var files: [String: Entry] = [:]
    public var isEmpty: Bool { files.isEmpty }

    public init() {}

    public init(release: Data) throws {
        struct Asset: Decodable {
            var name: String?
            var download_count: Int?
            var created_at: String?
        }
        struct Release: Decodable { var assets: [Asset] }
        let release = try JSONDecoder().decode(Release.self, from: release)
        for asset in release.assets {
            guard let name = asset.name, let count = asset.download_count, count >= 0,
                  name.lowercased().hasSuffix(".zip") else { continue }
            let published = asset.created_at.flatMap { try? Date($0, strategy: .iso8601) }
            files[name.lowercased()] = Entry(downloads: count, published: published)
        }
    }

    public subscript(pack: VoicePack) -> Entry? {
        guard let name = URL(string: pack.dataUrl)?.lastPathComponent else { return nil }
        return files[name.lowercased()]
    }

    /// A missing measurement comes last. Ties follow the localized name, then the stable pack id.
    public func sorted(_ packs: [VoicePack], by order: Order, name: (VoicePack) -> String) -> [VoicePack] {
        let keyed = packs.map { (pack: $0, name: name($0), stats: self[$0]) }
        return keyed.sorted { lhs, rhs in
            switch order {
            case .downloads:
                let a = lhs.stats?.downloads ?? -1, b = rhs.stats?.downloads ?? -1
                if a != b { return a > b }
            case .newest:
                let a = lhs.stats?.published ?? .distantPast, b = rhs.stats?.published ?? .distantPast
                if a != b { return a > b }
            case .smallest:
                let a = lhs.pack.size > 0 ? lhs.pack.size : Int.max
                let b = rhs.pack.size > 0 ? rhs.pack.size : Int.max
                if a != b { return a < b }
            case .name: break
            }
            let compare = lhs.name.localizedStandardCompare(rhs.name)
            return compare == .orderedSame ? lhs.pack.id < rhs.pack.id : compare == .orderedAscending
        }.map(\.pack)
    }
}
