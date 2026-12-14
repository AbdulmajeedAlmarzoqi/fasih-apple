import CTrainer
import Foundation
import zlib

/// A finished voice as a Fasih voice pack (the original trainer's job.py pack and manifest, tools/make_packs.py's
/// vq_units): the zip Fasih installs on every platform, and Fasih for NVDA too.
public enum VoicePack {
    /// The premium voice files a pack carries (data/…), as the original's PREMIUM_FILES.
    /// pack_members.PREMIUM_FILES (2.2 adds avoid.txt, the author's excluded stretches, which the engine reads).
    static let premiumFiles = ["voice.info", "voice.params", "units.bin", "audio.opa", "mel.bin", "marks.bin", "models.bin",
                               "phonesim.txt", "layout.txt", "phones.txt", "context.txt", "weights.txt", "eq.txt", "avoid.txt"]

    public enum Failure: LocalizedError {
        case format(String), tooLarge
        public var errorDescription: String? {
            switch self {
            case .format(let f): return "\(f) has an unexpected format"
            case .tooLarge: return "the voice pack would be larger than 4 GB"
            }
        }
    }

    // ------------------------------------------------------------ vector-quantized units (FSUQ0003)

    static func halfToFloat(_ h: UInt16) -> Float {
        let s = UInt32(h & 0x8000) << 16, e = Int((h >> 10) & 0x1F), m = UInt32(h & 0x3FF)
        if e == 0 {
            if m == 0 { return Float(bitPattern: s) }
            let v = Float(m) * powf(2, -24)
            return s != 0 ? -v : v
        }
        if e == 31 { return Float(bitPattern: s | 0x7F800000 | (m << 13)) }
        return Float(bitPattern: s | UInt32(e - 15 + 127) << 23 | (m << 13))
    }

    /// vq_units: units.bin (FSUV0003) for a pack: the fixed fields column by column, and every unit edge's join
    /// features as M one-byte indices into 256-entry codebooks (product vector quantization). Also the relative
    /// error vq_units.py reports (the mean over the features of RMS error / standard deviation).
    public static func quantizedUnits(_ d: Data, groups M: Int = 4) throws -> (data: Data, relativeError: Double) {
        guard d.prefix(8) == Data("FSUV0003".utf8) else { throw Failure.format("units.bin") }
        let h = PremiumVoice.UnitsHeader(d)
        let D = h.joinDim + 1, nu = h.units, nc = h.contextBytes
        let rec = 16 + nc + 2 * D, start = 28 + 4 * h.joinDim + 20 * h.recordings + (nu + 7) / 8
        let restCount = (d.count - start - nu * rec) / (2 * D)
        let rows = nu + restCount
        var X = [Float](repeating: 0, count: rows * D)
        for i in 0..<nu { for j in 0..<D { X[i * D + j] = halfToFloat(UInt16(PremiumVoice.u16(d, start + i * rec + 16 + nc + 2 * j))) } }
        for r in 0..<restCount { for j in 0..<D { X[(nu + r) * D + j] = halfToFloat(UInt16(PremiumVoice.u16(d, start + nu * rec + (r * D + j) * 2))) } }
        // np.array_split(arange(D), M): the first D % M groups one wider
        var groups: [Range<Int>] = [], at = 0
        for g in 0..<M { let w = D / M + (g < D % M ? 1 : 0); groups.append(at..<(at + w)); at += w }
        var books: [[UInt16]] = [], codes: [[UInt8]] = []
        var decoded = [Float](repeating: 0, count: rows * D)
        for (gi, g) in groups.enumerated() {
            let w = g.count
            let all = (0..<rows).flatMap { r in g.map { X[r * D + $0] } }
            let fit = stride(from: 0, to: rows, by: 2).flatMap { r in g.map { X[r * D + $0] } }   // X[::2]
            let fitRows = fit.count / w, k = min(256, fitRows)
            var centers = [Float](repeating: 0, count: 256 * w)
            ctr_kmeans(fit, Int32(fitRows), Int32(w), Int32(k), 3, 300, 0x4641_5349_4800 + UInt64(gi), &centers)
            var c = [UInt8](repeating: 0, count: rows)
            ctr_nearest(all, Int32(rows), Int32(w), centers, Int32(k), &c)
            var book = [UInt16](repeating: 0, count: 256 * w)
            ctr_float_to_half(centers, centers.count, &book)
            for r in 0..<rows { for (j, f) in g.enumerated() { decoded[r * D + f] = halfToFloat(book[Int(c[r]) * w + j]) } }
            books.append(book); codes.append(c)
        }
        var out = Data("FSUQ0003".utf8)
        out.append(d[(d.startIndex + 8)..<(d.startIndex + start)])
        PremiumVoice.put32(&out, M); PremiumVoice.put32(&out, restCount)
        for (g, book) in zip(groups, books) {
            PremiumVoice.put32(&out, g.lowerBound); PremiumVoice.put32(&out, g.count)
            for v in book { PremiumVoice.put16(&out, Int(v)) }
        }
        let fixed = 16 + nc
        var columns = [UInt8](repeating: 0, count: fixed * nu)
        d.withUnsafeBytes { raw in
            for i in 0..<nu { for j in 0..<fixed { columns[j * nu + i] = raw[start + i * rec + j] } }
        }
        out.append(contentsOf: columns)
        for c in codes { out.append(contentsOf: c) }
        // vq_units.py's error: per feature sqrt(mean squared error / variance), then the mean
        var err = 0.0
        for j in 0..<D {
            var mean = 0.0, se = 0.0
            for r in 0..<rows { mean += Double(X[r * D + j]) }
            mean /= Double(rows)
            var v = 0.0
            for r in 0..<rows {
                let x = Double(X[r * D + j]); v += (x - mean) * (x - mean)
                let e = Double(decoded[r * D + j]) - x; se += e * e
            }
            err += ((se / Double(rows)) / (v / Double(rows) + 1e-12)).squareRoot()
        }
        return (out, err / Double(D))
    }

    // ------------------------------------------------------------ the zip

    /// A zip written as Python's zipfile writes the trainer's packs: deflated (level 9) or stored entries.
    final class ZipWriter {
        let handle: FileHandle
        var offset = 0
        var central = Data(), count = 0

        init(_ url: URL) throws {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            handle = try FileHandle(forWritingTo: url)
        }

        static func le16(_ d: inout Data, _ v: Int) { withUnsafeBytes(of: UInt16(truncatingIfNeeded: v).littleEndian) { d.append(contentsOf: $0) } }
        static func le32(_ d: inout Data, _ v: Int) { withUnsafeBytes(of: UInt32(truncatingIfNeeded: v).littleEndian) { d.append(contentsOf: $0) } }

        static func deflate(_ input: Data) -> Data {
            var stream = z_stream()
            deflateInit2_(&stream, 9, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            defer { deflateEnd(&stream) }
            var out = Data(count: Int(deflateBound(&stream, uLong(input.count))))
            let produced: Int = input.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                    stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: Bytef.self).baseAddress)
                    stream.avail_in = uInt(input.count)
                    stream.next_out = dst.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(dst.count)
                    zlib.deflate(&stream, Z_FINISH)
                    return Int(stream.total_out)
                }
            }
            return out.prefix(produced)
        }

        func add(_ name: String, _ data: Data, store: Bool = false, date: Date = Date()) throws {
            let crc = data.withUnsafeBytes { Int(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(data.count))) }
            let body = store ? data : Self.deflate(data)
            guard offset + body.count + 1024 < Int(UInt32.max), data.count < Int(UInt32.max) else { throw Failure.tooLarge }
            let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
            let dosTime = (c.hour ?? 0) << 11 | (c.minute ?? 0) << 5 | (c.second ?? 0) / 2
            let dosDate = max(0, (c.year ?? 1980) - 1980) << 9 | (c.month ?? 1) << 5 | (c.day ?? 1)
            let nameBytes = Data(name.utf8), method = store ? 0 : 8
            var local = Data()
            Self.le32(&local, 0x04034b50); Self.le16(&local, 20); Self.le16(&local, 0x0800); Self.le16(&local, method)
            Self.le16(&local, dosTime); Self.le16(&local, dosDate); Self.le32(&local, crc)
            Self.le32(&local, body.count); Self.le32(&local, data.count); Self.le16(&local, nameBytes.count); Self.le16(&local, 0)
            local.append(nameBytes)
            try handle.write(contentsOf: local)
            try handle.write(contentsOf: body)
            var entry = Data()
            Self.le32(&entry, 0x02014b50); Self.le16(&entry, 20); Self.le16(&entry, 20); Self.le16(&entry, 0x0800); Self.le16(&entry, method)
            Self.le16(&entry, dosTime); Self.le16(&entry, dosDate); Self.le32(&entry, crc)
            Self.le32(&entry, body.count); Self.le32(&entry, data.count); Self.le16(&entry, nameBytes.count)
            Self.le16(&entry, 0); Self.le16(&entry, 0); Self.le16(&entry, 0); Self.le16(&entry, 0); Self.le32(&entry, 0o100644 << 16)
            Self.le32(&entry, offset)
            entry.append(nameBytes)
            central.append(entry)
            offset += local.count + body.count
            count += 1
        }

        func close() throws {
            var end = Data()
            Self.le32(&end, 0x06054b50); Self.le16(&end, 0); Self.le16(&end, 0); Self.le16(&end, count); Self.le16(&end, count)
            Self.le32(&end, central.count); Self.le32(&end, offset); Self.le16(&end, 0)
            try handle.write(contentsOf: central)
            try handle.write(contentsOf: end)
            try handle.close()
        }
    }

    // ------------------------------------------------------------ the pack

    /// fasih-voice.json: what Fasih shows and installs the voice with (and the catalogue entry if it becomes official).
    public struct Manifest: Codable, Sendable {
        public var name: String, nameAr: String, gender: String, language: String, quality: String, version: String
        public var author: String, description: String, descriptionAr: String, source: String, license: String
        public var officialRequest: Bool
        public var id: String, hours: Double?, recordings: Int?, trained: String, trainer: String

        enum CodingKeys: String, CodingKey {
            case name, gender, language, quality, version, author, description, source, license, id, hours, recordings, trained, trainer
            case nameAr = "name_ar", descriptionAr = "description_ar", officialRequest = "official_request"
        }

        public init(name: String, nameAr: String, gender: Trainer.Gender, language: TrainingLanguage, quality: Trainer.Quality,
                    author: String, description: String, descriptionAr: String, source: String, license: String,
                    officialRequest: Bool, hours: Double?, recordings: Int?, fasihVersion: String, version: String = "1.0") {
            // the name Fasih lists: "Name Premium" for a premium voice, so it can sit next to a compact one
            let listed = quality == .premium ? name + " Premium" : name
            self.name = listed
            self.nameAr = nameAr.isEmpty ? name : nameAr
            self.gender = gender.rawValue; self.language = language.rawValue; self.quality = quality.rawValue
            self.version = version; self.author = author; self.description = description; self.descriptionAr = descriptionAr
            self.source = source; self.license = license; self.officialRequest = officialRequest
            let slug = listed.lowercased().unicodeScalars.map { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" ? String($0) : "\u{1}" }.joined()
            id = slug.split(separator: "\u{1}", omittingEmptySubsequences: true).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            self.hours = hours; self.recordings = recordings
            let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
            trained = f.string(from: Date())
            trainer = "Fasih \(fasihVersion)"
        }
    }

    /// job.py pack for a compact voice: Fasih-voice-NAME.zip with data/voice.info, data/voice.params,
    /// data/24000/bpf.txt, variants/ (the base model, the variants' patches, gain and the postfilter), README.md and
    /// fasih-voice.json.
    @discardableResult
    public static func writeCompact(voice: URL, manifest: Manifest, readme: String, to folder: URL) throws -> URL {
        let zip = folder.appendingPathComponent("Fasih-voice-\(manifest.name.replacingOccurrences(of: " ", with: "-")).zip")
        let tmp = zip.appendingPathExtension("tmp")
        let w = try ZipWriter(tmp)
        for f in ["voice.info", "voice.params"] { try w.add("data/" + f, Data(contentsOf: voice.appendingPathComponent(f))) }
        try w.add("data/24000/bpf.txt", Data(contentsOf: voice.appendingPathComponent("24000/bpf.txt")))
        let variants = voice.appendingPathComponent("variants")
        for f in try FileManager.default.contentsOfDirectory(atPath: variants.path).sorted() {
            try w.add("variants/" + f, Data(contentsOf: variants.appendingPathComponent(f), options: .mappedIfSafe))
        }
        try w.add("README.md", Data(readme.utf8))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try w.add("fasih-voice.json", try enc.encode(manifest))
        try w.close()
        _ = try? FileManager.default.removeItem(at: zip)
        try FileManager.default.moveItem(at: tmp, to: zip)
        return zip
    }

    /// job.py pack for a premium voice: Fasih-voice-NAME-Premium.zip with data/ (units.bin as units.bin.q, audio.opa
    /// stored, the rest deflated), README.md and fasih-voice.json.
    @discardableResult
    public static func writePremium(voice: URL, manifest: Manifest, readme: String, to folder: URL) throws -> URL {
        let zip = folder.appendingPathComponent("Fasih-voice-\(manifest.name.replacingOccurrences(of: " ", with: "-")).zip")
        let tmp = zip.appendingPathExtension("tmp")
        let w = try ZipWriter(tmp)
        for f in premiumFiles {
            let u = voice.appendingPathComponent(f)
            guard FileManager.default.fileExists(atPath: u.path) else { continue }
            let data = try Data(contentsOf: u, options: .mappedIfSafe)
            switch f {
            case "voice.info":
                let info = String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
                    .map { $0.hasPrefix("name=") ? "name=" + manifest.name : String($0) }.joined(separator: "\n")
                try w.add("data/voice.info", Data(info.utf8))
            case "units.bin":
                try w.add("data/units.bin.q", try quantizedUnits(data).data)
            default:
                try w.add("data/" + f, data, store: f == "audio.opa")
            }
        }
        try w.add("README.md", Data(readme.utf8))
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try w.add("fasih-voice.json", try enc.encode(manifest))
        try w.close()
        _ = try? FileManager.default.removeItem(at: zip)
        try FileManager.default.moveItem(at: tmp, to: zip)
        return zip
    }
}
