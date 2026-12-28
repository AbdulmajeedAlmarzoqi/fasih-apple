import Foundation

/// Fasih's _tiny_new and _tiny_read. Search public metadata only. Models stay on the server
/// until explicitly requested and are pinned to the revision and LFS SHA-256 seen in the listing.
public enum TinyDiscovery {
    fileprivate static let supported = Set(TinyModel.all.map(\.code))
    private static let reviewed =
        (try? JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: TinyModel.resource("reviewed.json")))) ?? []
    private static let base = "https://huggingface.co"
    private static let api = base + "/api/models"
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }()

    private static func read(_ link: String) async throws -> Data {
        guard let url = URL(string: link) else { throw TinyError.badDownload }
        let (bytes, response) = try await session.bytes(from: url)
        guard response.url?.scheme == "https", let http = response as? HTTPURLResponse,
            http.statusCode == 200, response.expectedContentLength <= 2_000_000
        else { throw TinyError.badDownload }
        var data = Data()
        for try await b in bytes {
            if data.count >= 2_000_000 { bytes.task.cancel(); throw TinyError.badDownload }
            data.append(b)
        }
        return data
    }

    private static func matches(_ s: String, _ regex: String) -> Bool {
        s.range(of: regex, options: .regularExpression) != nil
    }
    fileprivate static func allowed(_ repo: String) -> Bool {
        repo.count < 160 && matches(repo, #"^[a-zA-Z0-9_][a-zA-Z0-9._-]*/[a-zA-Z0-9_][a-zA-Z0-9._-]*$"#)
            && matches(repo.lowercased(), #"tiny[-_]?voca(?!b|l)"#)
    }
    fileprivate static func safePath(_ name: String) -> Bool {
        name.count < 240
            && name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                matches(String($0), #"^[A-Za-z0-9_-][A-Za-z0-9_.-]*$"#)
            }
    }
    public static func search(excluding: Set<String>) async throws -> [TinyModel] {
        let data = try await read(api + "?search=voca&sort=lastModified&direction=-1&limit=200")
        let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] ?? []
        var known = reviewed.union(excluding).union(TinyModel.all.map(\.repo))
        var found = [TinyModel]()
        for item in list {
            try Task.checkCancellation()
            guard let repo = item["id"] as? String, allowed(repo), known.insert(repo).inserted,
                item["private"] as? Bool != true, item["gated"] as? Bool == false || item["gated"] == nil
            else { continue }
            if let model = try? await model(repo: repo), !found.contains(where: { $0.key == model.key }) {
                found.append(model)
            }
            if found.count == 40 { break }
        }
        return found
    }

    private static func model(repo: String) async throws -> TinyModel? {
        let data = try await read(api + "/" + repo + "?blobs=true")
        guard let info = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let revision = info["sha"] as? String, matches(revision, "^[0-9a-f]{40}$"),
            let files = info["siblings"] as? [[String: Any]]
        else { return nil }
        let card = info["cardData"] as? [String: Any]
        let languages =
            (card?["language"] as? [String]) ?? (card?["language"] as? String).map { [$0] }
            ?? (info["tags"] as? [String] ?? []).filter { matches($0, "^[a-z]{2,3}$") }
        var candidates = [String: (Int64, String)](), metadata = [String]()
        for file in files {
            guard let path = file["rfilename"] as? String, safePath(path), let size = file["size"] as? Int64 else {
                continue
            }
            if path.hasSuffix(".json") && size < 2_000_000 { metadata.append(path) }
            if path.hasSuffix(".onnx"), (1_048_576...100_663_296).contains(size),
                !matches(path.lowercased(), "vocoder|vocos|g2p|catt|encoder|decoder|duration"),
                let hash = (file["lfs"] as? [String: Any])?["sha256"] as? String, matches(hash, "^[0-9a-f]{64}$")
            {
                candidates[path] = (size, hash)
            }
        }
        func rank(_ path: String, _ preferred: String) -> (Int, Int, Int, String) {
            (
                path == preferred ? 0 : 1, path.contains("int8") || path.contains("q8") ? 1 : 0,
                path.split(separator: "/").count, path
            )
        }
        guard let path = candidates.keys.min(by: { rank($0, "onnx/model.onnx") < rank($1, "onnx/model.onnx") }),
            let (size, hash) = candidates[path]
        else { return nil }
        let meta = String(path.dropLast(5)) + ".json"
        metadata.sort { rank($0, meta) < rank($1, meta) }
        for name in metadata.prefix(5) {
            try Task.checkCancellation()
            guard let bytes = try? await read(base + "/" + repo + "/resolve/" + revision + "/" + name),
                let model = parse(
                    bytes, repo: repo, revision: revision, path: path, size: size, hash: hash, languages: languages,
                    license: card?["license"] as? String)
            else { continue }
            return model
        }
        return nil
    }

    static func parse(
        _ bytes: Data, repo: String, revision: String, path: String, size: Int64,
        hash: String, languages: [String], license: String?
    ) -> TinyModel? {
        guard allowed(repo), safePath(path), matches(revision, "^[0-9a-f]{40}$"), matches(hash, "^[0-9a-f]{64}$"),
            let fields = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
            let symbols = fields["symbols"] as? [String] ?? (fields["frontend"] as? [String: Any])?["symbols"] as? [String],
            (11..<2000).contains(symbols.count), symbols.contains("<bos>"), symbols.contains("<eos>")
        else { return nil }
        let raw = fields["voices"] ?? fields["speakers"]
        var names = raw as? [String] ?? []
        if let numbered = raw as? [String: Int] {
            guard Set(numbered.values) == Set(0..<numbered.count) else { return nil }
            names = numbered.sorted { $0.value < $1.value }.map(\.key)
        }
        guard (1..<200).contains(names.count), (symbols + names).allSatisfy({ (1..<40).contains($0.unicodeScalars.count) }),
            names.allSatisfy({ $0.rangeOfCharacter(from: .controlCharacters) == nil })
        else { return nil }
        let voiceIDs = names.map { $0.replacingOccurrences(of: #"[^\w-]+"#, with: "_", options: .regularExpression) }
        guard Set(voiceIDs).count == names.count else { return nil }
        var language = String(languages.first?.lowercased().prefix { $0 != "-" && $0 != "_" } ?? "")
        let dialects = ["arz": "arz", "apc": "apc", "ajp": "apc", "ars": "ars", "acw": "ars"]
        let labels = [("egyptian", "arz"), ("levantine", "apc"), ("syrian", "apc"), ("lebanese", "apc"), ("saudi", "ars")]
        let dialect = languages.compactMap { dialects[$0] }.first ?? labels.first { repo.lowercased().contains($0.0) }?.1
        let arabic = symbols.contains("ʕ") && symbols.contains("ħ")
        if dialect != nil || (languages.count > 1 && arabic)
            || ["arb", "ary", "acm", "afb", "aeb", "arq"].contains(language)
        {
            language = "ar"
        }
        guard supported.contains(language) else { return nil }
        switch language {
        case "ar": if !arabic { return nil }
        case "uz": break
        case "zh": if !symbols.contains("a1") && !symbols.contains("zh/a1") { return nil }
        default: if !["a", "aː", "ɑː", "ɐ"].contains(where: symbols.contains) { return nil }
        }
        let key = "x-" + repo.lowercased().replacingOccurrences(of: "[^a-z0-9-]+", with: "-", options: .regularExpression)
        let voices = names.indices.map {
            TinyModel.Voice(id: voiceIDs[$0], n: Int64($0), style: names[$0], gender: nil, cal: nil)
        }
        let parts = repo.components(separatedBy: "/")
        return TinyModel(
            key: key, title: parts[1], language: language, author: parts[0], repo: repo, revision: revision,
            license: license.map { String($0.prefix(90)) }, size: size, sha256: hash, voices: voices, symbols: symbols,
            dialect: dialect, file: path, url: nil,
            no_pitch: (fields["inputs"] as? [String])?.contains("pitch_shift") == false)
    }
}

extension TinyModel {
    public var validDiscovery: Bool {
        guard untested, TinyDiscovery.allowed(repo), let file, TinyDiscovery.safePath(file), url == nil,
            key == "x-" + repo.lowercased().replacingOccurrences(of: "[^a-z0-9-]+", with: "-", options: .regularExpression),
            TinyDiscovery.supported.contains(code), (1_048_576...100_663_296).contains(size),
            sha256.count == 64, revision.count == 40, (sha256 + revision).allSatisfy(\.isHexDigit),
            (11..<2000).contains(symbols.count), symbols.contains("<bos>"), symbols.contains("<eos>"),
            !voices.isEmpty, voices.count < 200, Set(voices.map(\.id)).count == voices.count
        else { return false }
        return voices.enumerated().allSatisfy { i, v in
            v.n == Int64(i) && !v.id.isEmpty && !v.id.contains(":") && !v.id.contains(".")
        }
    }
}
