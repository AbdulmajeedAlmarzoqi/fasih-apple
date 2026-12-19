import CPhononVoice
import CryptoKit
import FasihPhonon
import Foundation

/// A Phonon model's speaker projection: the one tensor of its checkpoint that makes a voice as Gradium publishes it (its
/// speaker latents) into that model's voice. Gradium's own runtimes hold it; a Core ML bundle does not, and its core
/// refuses a voice file for that reason, so the app carries the projection of every model it offers
/// (`PhononProjectionData.swift`, projections/: made by Tools/phonon/make_projections.py).
public struct PhononProjection: Equatable, Sendable {
    /// The width of a voice's latents and of the model.
    public static let width = 512

    /// The model's key, as `PhononCatalogModel.key`.
    public let key: String
    /// The SHA-256 of its file in projections/.
    public let sha256: String
    /// The bundle.json of the Core ML bundle it belongs to (`PhononCatalogModel.bundleSHA256`): a voice is added to that
    /// export of the model and no other.
    public let bundleSHA256: String
    /// What a voice already projected for this model records of it (`model_ext`: Gradium's create_voice).
    public let modelExt: String
    /// The speaker encoders whose latents it takes (the checkpoint's config.json, `embeddings_ext`).
    public let embeddingsExt: [String]
    /// The folder of its file: nil, the app's own (another for a projection made in tests).
    public let folder: URL?

    public init(key: String, sha256: String, bundleSHA256: String, modelExt: String, embeddingsExt: [String], folder: URL? = nil) {
        self.key = key
        self.sha256 = sha256
        self.bundleSHA256 = bundleSHA256
        self.modelExt = modelExt
        self.embeddingsExt = embeddingsExt
        self.folder = folder
    }

    public static func of(_ key: String) -> PhononProjection? { all.first { $0.key == key } }

    public enum Failure: Error, Equatable {
        /// The app's copy of the projection is missing or damaged.
        case unreadable(String)
    }

    /// Its weights, [width, width]: a row for each value of the model's voice. BF16 in the file, checked against `sha256`.
    public func weights() throws -> [Float] {
        let file = folder?.appendingPathComponent(key + ".bf16")
            ?? Bundle.module.url(forResource: key, withExtension: "bf16", subdirectory: "projections")
        guard let file, let data = try? Data(contentsOf: file), data.count == Self.width * Self.width * 2,
              SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else { throw Failure.unreadable(key) }
        return data.withUnsafeBytes { raw in
            (0..<Self.width * Self.width).map {
                Float(bitPattern: UInt32(UInt16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: UInt16.self))) << 16)
            }
        }
    }

    /// A voice's latents ([width, frames]: each channel over time) made into the model's voice ([frames, width]), as
    /// Gradium's loader projects them, bit for bit as its exporter writes the voices of a bundle (CPhononVoice's
    /// `fasih_phonon_project`).
    public static func project(_ latents: [Float], frames: Int, weights: [Float]) -> [Float] {
        precondition(latents.count == width * frames && weights.count == width * width)
        var byChannel = [Float](repeating: 0, count: width * width)
        return [Float](unsafeUninitializedCapacity: width * frames) { out, count in
            fasih_phonon_project(latents, frames, weights, width, &byChannel, out.baseAddress!)
            count = width * frames
        }
    }
}
