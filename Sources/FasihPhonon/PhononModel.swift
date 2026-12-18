import Foundation
#if arch(arm64)
import PhononCore
#endif

/// Where a Phonon model runs: the Neural Engine (the app; the first load on a device compiles the model for it, about
/// 7 s on a Mac, then half a second), or the CPU (the speech extension: a load takes 0.2 to 0.9 s and compiles nothing).
public enum PhononComputeUnit: String, Sendable {
    case neuralEngine
    case cpu
}

public enum PhononError: Error, Equatable, CustomStringConvertible {
    /// An Intel Mac: Gradium's core is built for Apple silicon only.
    case unsupported
    /// The model's Core ML packages are not compiled yet (`PhononModel.needsCompiling`): the app compiles them
    /// (`PhononStore.compile`); the speech extension never writes the bundle.
    case needsCompiling(String)
    /// The model, a voice or the language could not be loaded or set (Phonon's message).
    case load(String)
    case voice(String)
    case language(String)
    /// The voice is not installed (or not compiled yet).
    case notInstalled(String)
    /// The model could not read a text (Phonon's message; never the text itself).
    case speak(String)
    /// The request's parameters are out of range (upstream's host refuses them).
    case parameters
    /// The model made only silence (`PhononChain.silentFrames`): it cannot speak on this compute unit (Gradium's Italian
    /// model on the CPU).
    case silent

    public var description: String {
        switch self {
        case .unsupported: return "Phonon voices need a Mac with Apple silicon"
        case let .needsCompiling(m): return "\(m) is not compiled yet"
        case let .load(m): return "the Phonon model could not be loaded: \(m)"
        case let .voice(m): return "the Phonon voice could not be set: \(m)"
        case let .language(m): return "the language could not be set: \(m)"
        case let .notInstalled(v): return "\(v) is not installed"
        case let .speak(m): return "the Phonon voice could not read this text: \(m)"
        case .parameters: return "the request's parameters are out of range"
        case .silent: return "the model made no sound"
        }
    }
}

/// One Phonon model loaded from a Core ML bundle (Gradium's export: `bundle.json`, the Core ML models, the tokenizer and
/// the voices), through Gradium's C interface (ptts.h, the `ptts` package's compiled core), as upstream's phonon_host
/// calls it: `ptts_new`, `ptts_set_voice`, `ptts_set_language`, `ptts_set_temperature`, `ptts_speak` with a frame callback
/// that may stop it, `ptts_last_error`.
///
/// Calls are serialized (the core is not reentrant) and run on the caller's thread: `speak` returns once the model has
/// finished, or soon after `frame` returned false.
public final class PhononModel: @unchecked Sendable {
    /// Every sample is mono Float32 at this rate, in frames of 80 ms (1920 samples).
    public static let sampleRate = 24000

    public let folder: URL
    public let computeUnit: PhononComputeUnit
    /// The voices the bundle was exported with, as the core lists them ("default" included when the bundle has one).
    public let voices: [String]
    /// The languages the model was trained for ("ar"; "en"...).
    public let languages: [String]
    private let lock = NSLock()
    #if arch(arm64)
    private let handle: OpaquePointer
    #endif

    /// Whether the bundle's Core ML packages still need compiling for this device (a `.mlpackage` without its
    /// `.mlmodelc`), which only the app does: as Gradium's `Phonon.needsCompiling`.
    public static func needsCompiling(_ folder: URL) -> Bool {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return items.contains { name in
            name.hasSuffix(".mlpackage") && !items.contains(String(name.dropLast(".mlpackage".count)) + ".mlmodelc")
        }
    }

    /// Whether this device can run Phonon at all (Apple silicon).
    public static var isSupported: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

    /// Loads the bundle in `folder`, its text normalized as `language` (a code Phonon knows: ar, en, fr, de, es, pt, hi,
    /// ko, pl, sv, fi, no, it, nl, ja; anything else reads the text as written). With `compile` false (the speech
    /// extension), a bundle that is not compiled yet is refused (`PhononError.needsCompiling`) instead of compiled:
    /// compiling writes beside the packages.
    public init(folder: URL, language: String, computeUnit: PhononComputeUnit, compile: Bool = false) throws {
        self.folder = folder
        self.computeUnit = computeUnit
        if !compile && Self.needsCompiling(folder) { throw PhononError.needsCompiling(folder.lastPathComponent) }
        #if arch(arm64)
        let unit = UInt32(computeUnit == .neuralEngine ? PTTS_UNIT_ANE : PTTS_UNIT_CPU)
        let lang = Self.coreLanguage(language)
        guard let h = folder.path.withCString({ p in lang.withCString { ptts_new(p, unit, $0) } }) else {
            throw PhononError.load(Self.lastError(nil))
        }
        handle = h
        voices = Self.names(ptts_voices(h))
        languages = Self.names(ptts_languages(h))
        #else
        throw PhononError.unsupported
        #endif
    }

    deinit {
        #if arch(arm64)
        ptts_free(handle)
        #endif
    }

    /// The codes `ptts_new` and `ptts_set_language` take; any other language is read as written ("none").
    public static let coreLanguages: Set<String> = ["en", "fr", "de", "es", "pt", "ar", "hi", "ko", "pl", "sv", "fi", "no",
                                                    "it", "nl", "ja"]

    static func coreLanguage(_ code: String) -> String {
        let c = String(code.lowercased().replacingOccurrences(of: "_", with: "-").split(separator: "-").first ?? "")
        if c == "nb" || c == "nn" { return "no" }
        return coreLanguages.contains(c) ? c : "none"
    }

    #if arch(arm64)
    private static func names(_ block: UnsafePointer<CChar>?) -> [String] {
        var out: [String] = []
        guard var p = block else { return out }
        while p.pointee != 0 {
            let s = String(cString: p)
            out.append(s)
            p = p.advanced(by: strlen(p) + 1)
        }
        return out
    }

    private static func lastError(_ h: OpaquePointer?) -> String {
        ptts_last_error(h).map { String(cString: $0) } ?? "unknown error"
    }
    #endif

    /// Sets the voice (one of `voices`): the model is conditioned on it. The name is given to the core as the core
    /// spells it: it lists a bundle's voices by their files' names, which a file system may keep in another Unicode
    /// form than bundle.json's ("Débora" written by Foundation is decomposed, e + U+0301, and the core compares bytes).
    public func setVoice(_ name: String) throws {
        #if arch(arm64)
        let coreName = voices.first { $0 == name } ?? name     // Swift compares the canonical forms
        lock.lock()
        defer { lock.unlock() }
        guard coreName.withCString({ ptts_set_voice(handle, $0) }) else { throw PhononError.voice(Self.lastError(handle)) }
        #else
        throw PhononError.unsupported
        #endif
    }

    /// Normalizes text as `language` from the next utterance on (nothing is reloaded).
    public func setLanguage(_ language: String) throws {
        #if arch(arm64)
        lock.lock()
        defer { lock.unlock() }
        guard Self.coreLanguage(language).withCString({ ptts_set_language(handle, $0) }) else {
            throw PhononError.language(Self.lastError(handle))
        }
        #else
        throw PhononError.unsupported
        #endif
    }

    /// Samples at `temperature` from the next utterance on: 0 removes the randomness; upstream allows 0 to 2.
    public func setTemperature(_ temperature: Float) throws {
        #if arch(arm64)
        lock.lock()
        defer { lock.unlock() }
        guard temperature.isFinite, temperature >= 0, temperature <= 2, ptts_set_temperature(handle, temperature) else {
            throw PhononError.load("temperature \(temperature)")
        }
        #else
        throw PhononError.unsupported
        #endif
    }

    /// Seeds the sampling from the next utterance on: the same seed gives the same take of a text.
    public func setSeed(_ seed: UInt64) {
        #if arch(arm64)
        lock.lock()
        ptts_set_seed(handle, seed)
        lock.unlock()
        #endif
    }

    /// How a call to `speak` ended.
    public enum End: Equatable, Sendable {
        /// The model made the whole utterance.
        case done
        /// `frame` returned false.
        case stopped
        /// Nothing was left to say once the text was normalized (a lone symbol): not a failure, as upstream.
        case nothingToSay
    }

    /// Speaks `text`, giving each frame (80 ms of samples) to `frame` as it is made, on this thread; `frame` returns
    /// false to stop the model there. Throws when the model fails.
    @discardableResult
    public func speak(_ text: String, frame: (UnsafeBufferPointer<Float>) -> Bool) throws -> End {
        #if arch(arm64)
        lock.lock()
        defer { lock.unlock() }
        final class Box {
            let frame: (UnsafeBufferPointer<Float>) -> Bool
            var stopped = false
            init(_ f: @escaping (UnsafeBufferPointer<Float>) -> Bool) { frame = f }
        }
        return try withoutActuallyEscaping(frame) { f in
            let box = Box(f)
            var result = PttsResult()
            let ok = text.withCString { t in
                ptts_speak(handle, t, { pcm, n, user in
                    guard let pcm, let user else { return false }
                    let b = Unmanaged<Box>.fromOpaque(user).takeUnretainedValue()
                    if b.stopped { return false }
                    if !b.frame(UnsafeBufferPointer(start: pcm, count: n)) {
                        b.stopped = true
                        return false
                    }
                    return true
                }, Unmanaged.passUnretained(box).toOpaque(), &result)
            }
            withExtendedLifetime(box) {}
            if box.stopped { return .stopped }
            if !ok {
                let e = Self.lastError(handle)
                if e.contains("nothing to synthesize") { return .nothingToSay }
                throw PhononError.speak(e)
            }
            return .done
        }
        #else
        throw PhononError.unsupported
        #endif
    }
}
