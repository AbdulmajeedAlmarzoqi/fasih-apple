import FasihPhonon
import Foundation

/// A Phonon voice as its user has it: a `.safetensors` file of Gradium's voice catalogue, or one Gradium Studio made
/// (a designed or a cloned voice, "Download for Phonon"). It holds ten seconds of speech as a speaker encoder wrote them
/// (`speaker_wavs`, F32, [1, 512, frames] or [512, frames], 12.5 frames a second), and may record which encoder
/// (`model_ext`, or `sig` and `epoch`). The same file works with every Phonon model, each projecting it its own way
/// (`PhononProjection`).
///
/// Read without trust, as the rules of Gradium's loader (ptts/src/loader.rs) and of the exported models ask: the file is
/// another program's, and what it holds is fed to a model.
public struct PhononVoiceFile: Sendable {
    public enum Problem: Error, Equatable, Sendable {
        /// Not a safetensors file, or one with no voice in it (no tensor of a voice's kind and shape).
        case notAVoice
        /// A voice whose file is cut short, or holds values that are not numbers.
        case damaged
        /// Longer than the models take (`maxFrames`).
        case tooLong
        /// Made by another speaker encoder than the models', or for another model than those asked for.
        case otherModel
    }

    /// What a voice file holds.
    enum Content: Equatable, Sendable {
        /// Speaker latents, [512, frames]: for any model that takes their encoder (nil: the file records none, as the older
        /// voices; accepted, as Gradium does).
        case latents([Float], encoder: String?)
        /// A voice already projected, [frames, 512], for the one model it records (Gradium's create_voice). With no
        /// record, or only an encoder's, nothing says which model it fits: refused.
        case projected([Float], model: String)
    }

    /// The length the models' Core ML graphs are made for: ten seconds, which every voice of Gradium's has.
    public static let maxFrames = 125
    public static let framesPerSecond = 12.5
    /// A voice is a quarter of a megabyte. A file over this is something else (a whole model), and is not read.
    public static let maxFileSize = 16 << 20
    /// A voice's header is about a hundred bytes, a whole model's 24 KB. Upstream takes one up to 100 MB; a longer one than
    /// this is no voice's, and is not parsed.
    static let maxHeaderSize: UInt64 = 1 << 20

    let content: Content
    public let frames: Int
    /// The file's size, in bytes.
    public let size: Int
    /// The file itself, kept with the voice (`PhononStore.originalFile`).
    let data: Data

    public var seconds: Double { Double(frames) / Self.framesPerSecond }

    /// Reads a voice file, or says why it is not one the app can add.
    public init(contentsOf url: URL) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= Self.maxFileSize else { throw Problem.notAVoice }
        try self.init(data: Data(contentsOf: url))
    }

    public init(data: Data) throws {
        let header = try Header(data)
        let recorded = header.metadata
        let encoder = recorded["model_ext"] ?? recorded["sig"].flatMap { sig in recorded["epoch"].map { "\(sig)@\($0)" } }
        if let t = header.tensors["speaker_wavs"] {
            let frames = try Self.frames(of: t, widthFirst: true)
            content = .latents(try header.floats(of: t), encoder: encoder)
            self.frames = frames
        } else if let t = header.tensors["emb"] {
            let frames = try Self.frames(of: t, widthFirst: false)
            guard let model = recorded["model_ext"] else { throw Problem.otherModel }
            content = .projected(try header.floats(of: t), model: model)
            self.frames = frames
        } else {
            throw Problem.notAVoice
        }
        size = data.count
        self.data = data
    }

    /// The frames of a voice's tensor: F32, [1, a, b] or [a, b], with the models' width on its side.
    private static func frames(of t: Header.Tensor, widthFirst: Bool) throws -> Int {
        var shape = t.shape
        if shape.count == 3, shape[0] == 1 { shape.removeFirst() }
        let width = PhononProjection.width
        guard t.dtype == "F32", shape.count == 2, shape[widthFirst ? 0 : 1] == width else { throw Problem.notAVoice }
        let frames = shape[widthFirst ? 1 : 0]
        guard frames >= 1 else { throw Problem.notAVoice }
        guard frames <= maxFrames else { throw Problem.tooLong }
        return frames
    }

    /// Whether a model can speak with it.
    public func fits(_ p: PhononProjection) -> Bool {
        switch content {
        case .latents(_, nil): true
        case .latents(_, let encoder?): p.embeddingsExt.contains(encoder)
        case .projected(_, let model): model == p.modelExt
        }
    }

    /// The voice made for a model, as Gradium's exporter writes a bundle's voices: one tensor `emb`, F32, [1, frames, 512].
    public func converted(for p: PhononProjection) throws -> Data {
        guard fits(p) else { throw Problem.otherModel }
        let values: [Float]
        switch content {
        case .projected(let v, _): values = v
        case .latents(let v, _): values = PhononProjection.project(v, frames: frames, weights: try p.weights())
        }
        guard values.allSatisfy(\.isFinite) else { throw Problem.damaged }
        return Self.voice(values, frames: frames)
    }

    /// A bundle's voice file, byte for byte as the exporter writes one.
    static func voice(_ values: [Float], frames: Int) -> Data {
        let count = values.count * 4
        var header = "{\"emb\":{\"dtype\":\"F32\",\"shape\":[1,\(frames),\(PhononProjection.width)],\"data_offsets\":[0,\(count)]}}"
        header += String(repeating: " ", count: (8 - header.utf8.count % 8) % 8)
        var out = Data(capacity: 8 + header.utf8.count + count)
        withUnsafeBytes(of: UInt64(header.utf8.count).littleEndian) { out.append(contentsOf: $0) }
        out.append(contentsOf: header.utf8)
        values.withUnsafeBytes { out.append(contentsOf: $0) }
        return out
    }
}

/// A safetensors file's header: eight bytes of length (little-endian), then JSON: each tensor's type, shape and place in
/// the rest of the file, and a `__metadata__` of strings.
private struct Header {
    struct Tensor: Decodable {
        let dtype: String
        let shape: [Int]
        let data_offsets: [Int]
    }

    let tensors: [String: Tensor]
    let metadata: [String: String]
    /// The bytes after the header.
    private let body: Data

    init(_ data: Data) throws {
        guard data.count > 8 else { throw PhononVoiceFile.Problem.notAVoice }
        let length = data.prefix(8).withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        // at least "{}", and inside the file
        guard length >= 2, length <= PhononVoiceFile.maxHeaderSize, length <= UInt64(data.count - 8) else { throw PhononVoiceFile.Problem.notAVoice }
        let start = data.startIndex + 8, end = start + Int(length)
        guard let entries = try? JSONDecoder().decode([String: Entry].self, from: data[start..<end]) else {
            throw PhononVoiceFile.Problem.notAVoice
        }
        tensors = entries.compactMapValues(\.tensor)
        metadata = entries["__metadata__"]?.strings ?? [:]
        body = data[end...]
    }

    /// An entry is a tensor or the metadata; anything else is left out (a file may hold more than its voice).
    private struct Entry: Decodable {
        let tensor: Tensor?
        let strings: [String: String]
        init(from decoder: Decoder) throws {
            tensor = try? Tensor(from: decoder)
            strings = (try? [String: Text](from: decoder))?.compactMapValues(\.value) ?? [:]
        }
        private struct Text: Decodable {
            let value: String?
            init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(String.self) }
        }
    }

    /// An F32 tensor's values: exactly as many as its shape has, inside the file, all of them numbers.
    func floats(of t: Tensor) throws -> [Float] {
        // the shape is checked before (width x at most `maxFrames`): the product is small
        let bytes = t.shape.reduce(4, *)
        guard t.data_offsets.count == 2, t.data_offsets[0] >= 0, t.data_offsets[0] <= body.count,
              t.data_offsets[1] >= t.data_offsets[0], t.data_offsets[1] <= body.count,
              t.data_offsets[1] - t.data_offsets[0] == bytes else { throw PhononVoiceFile.Problem.damaged }
        let start = body.startIndex + t.data_offsets[0]
        let values: [Float] = body[start..<start + bytes].withUnsafeBytes { raw in
            (0..<bytes / 4).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self))) }
        }
        guard values.allSatisfy(\.isFinite) else { throw PhononVoiceFile.Problem.damaged }
        return values
    }
}
