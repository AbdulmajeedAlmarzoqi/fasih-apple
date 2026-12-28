import Foundation
import FasihEngine
import FasihPhonon
import FasihTinyVoca

public typealias TinyCatalogModel = TinyModel
public typealias TinyOptions = TinyReading

public struct TinyVoice: Identifiable, Sendable {
    public let model: TinyModel
    public let speaker: TinyModel.Voice
    public var id: String { model.name(speaker) }
    public var language: String { model.code }
    public var isMain: Bool { model.main }
    public var label: String { model.label(speaker) }
    public var fullName: String { label + " (Tiny-voca)" }
}

/// The app installs verified models into the shared container. The speech extension is read-only.
/// Never instantiate a session just to list a voice, including when the system refreshes its rotor.
public final class TinyHost: TinyVoiceProvider, @unchecked Sendable {
    public static let shared = TinyHost()
    public let folder: URL
    private let lock = NSLock()
    // Loading an ONNX graph may take hundreds of milliseconds. VoiceOver can enumerate
    // voices while a model is loading; only other loads should wait for it.
    private let loading = NSLock()
    private let background: Bool
    private let reading: () -> TinyReading
    private var listed: [TinyVoice] = []
    private var checked: ContinuousClock.Instant?
    private var open = [String: (speaker: TinySpeaker, used: ContinuousClock.Instant)]()
    private var eviction: DispatchSourceTimer?
    private var generation: UInt64 = 0

    public init(
        folder: URL = FasihPaths.shared.tinyVoices, background: Bool = false,
        reading: @escaping () -> TinyReading = { SettingsStore.shared.current.tinyReading }
    ) {
        self.folder = folder
        self.background = background
        self.reading = reading
    }

    private func path(_ m: TinyModel) -> URL { folder.appendingPathComponent(m.key + "-" + m.sha256 + ".onnx") }

    public static func discover(excluding models: [TinyModel]) async throws -> [TinyModel] {
        try await TinyDiscovery.search(excluding: Set(models.map(\.repo)))
    }

    private func manifest(_ model: TinyModel) -> URL {
        path(model).deletingPathExtension().appendingPathExtension("json")
    }

    /// The manifest is the last file published for an untested model. Keep all
    /// measurements private until the last speaker succeeded.
    private func measuredManifest(_ model: TinyModel, session: TinySpeaker) throws -> Data {
        var measured = model
        for i in model.voices.indices {
            try Task.checkCancellation()
            measured.voices[i].cal = try session.measure(model.voices[i])
        }
        try Task.checkCancellation()
        return try JSONEncoder().encode(measured)
    }

    private func publish(_ data: Data, for model: TinyModel) throws {
        let target = manifest(model)
        try data.write(to: target, options: .atomic)
        FasihPaths.shared.unprotect(target)
    }

    public func measureAgain() throws {
        var seen = Set<String>()
        var replacements: [(TinyModel, Data)] = []
        for v in voices where v.model.untested && seen.insert(v.model.key).inserted {
            try Task.checkCancellation()
            let session = try TinySpeaker(model: v.model, file: path(v.model), threads: 1)
            replacements.append((v.model, try measuredManifest(v.model, session: session)))
        }
        guard !replacements.isEmpty else { throw TinyError.missing }
        try Task.checkCancellation()
        defer { refresh() }
        for (model, data) in replacements {
            guard FileManager.default.fileExists(atPath: path(model).path) else { throw TinyError.missing }
            try publish(data, for: model)
        }
    }

    public func install(_ model: TinyModel, from source: URL) throws {
        guard
            model.untested
                ? model.validDiscovery : TinyModel.all.contains(where: { $0.key == model.key && $0.sha256 == model.sha256 })
        else { throw TinyError.badDownload }
        try Task.checkCancellation()
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let stage = folder.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: stage) }
        try fm.copyItem(at: source, to: stage)
        try Task.checkCancellation()
        guard isComplete(stage, model: model), try DownloadSafety.matches(stage, [.sha256(model.sha256)]) else {
            throw TinyError.badDownload
        }
        try Task.checkCancellation()
        let session = try TinySpeaker(model: model, file: stage, threads: 1)
        let data = model.untested ? try measuredManifest(model, session: session) : nil
        FasihPaths.shared.unprotect(stage)

        // From this point commit or roll back: a late cancellation must never announce
        // that an install was cancelled when it actually completed.
        try Task.checkCancellation()
        let to = path(model)
        let replacing = fm.fileExists(atPath: to.path)
        if replacing {
            _ = try fm.replaceItemAt(to, withItemAt: stage)
        } else {
            try fm.moveItem(at: stage, to: to)
        }
        if let data {
            do { try publish(data, for: model) }
            catch {
                // A replacement has the same pinned bytes and a previous manifest.
                if !replacing { try? fm.removeItem(at: to) }
                throw error
            }
        }
        refresh()
    }
    public func remove(_ model: TinyModel) throws {
        try FileManager.default.removeItem(at: path(model))
        if model.untested { try? FileManager.default.removeItem(at: manifest(model)) }
        refresh()
    }

    private func isComplete(_ file: URL, model: TinyModel) -> Bool {
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]) else { return false }
        return info.isRegularFile == true && info.fileSize.map(Int64.init) == model.size
    }

    private func relist() {
        let files = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        var models = TinyModel.all.filter { files.contains(path($0).lastPathComponent) }
        for file in files.sorted() where file.hasPrefix("x-") && file.hasSuffix(".json") {
            let url = folder.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url), data.count < 2_000_000,
                let model = try? JSONDecoder().decode(TinyModel.self, from: data),
                model.validDiscovery, manifest(model).lastPathComponent == file,
                files.contains(path(model).lastPathComponent), !models.contains(where: { $0.key == model.key })
            else { continue }
            models.append(model)
        }
        models = models.filter { isComplete(path($0), model: $0) }
        listed = models.flatMap { m in m.voices.map { TinyVoice(model: m, speaker: $0) } }
        checked = .now
        open = open.filter { entry in
            let old = entry.value.speaker.model
            return models.contains { $0.key == entry.key && $0.sha256 == old.sha256 && $0.voices == old.voices }
        }
    }
    public func refresh() { lock.withLock { relist() } }
    public var voices: [TinyVoice] {
        lock.withLock {
            if checked.map({ $0.duration(to: .now) >= .seconds(3) }) ?? true { relist() }
            return listed
        }
    }
    public func voice(_ id: String) -> TinyVoice? {
        guard id.hasPrefix("tinyvoca:") else { return nil }
        return voices.first { $0.id == id }
    }
    public func language(of voice: String) -> String? { self.voice(voice)?.language }
    public func secondaryVoices() -> [(voice: String, language: String)] {
        // The engine also asks here for a voice matching an explicit xml:lang.
        // Urdu and Persian are main choices in the UI and can read such a passage.
        voices.filter { $0.language != "ar" }.map { ($0.id, $0.language) }
    }
    public func bilingual(_ voice: String) -> Bool { self.voice(voice)?.model.bilingual == true && reading().bilingual }
    public func readsFrench(_ voice: String) -> Bool { self.voice(voice)?.model.dialect == "apc" }
    public func ownDiacritics(_ voice: String) -> Bool {
        guard voice.hasPrefix("tinyvoca:") else { return false }
        let r = reading()
        return r.dialects && r.harakat == .own && self.voice(voice)?.model.dialect != nil
    }
    public func fit(_ input: String, given: String, voice: String, pausal: Bool) -> String {
        guard let v = self.voice(voice), v.language == "ar" else { return given }
        return reading().fit(input, given: given, model: v.model, pausal: pausal)
    }

    /// Release idle sessions even if the user never switches voices again. A caller holds a strong
    /// reference for the entire utterance, including when memory pressure clears the cache.
    private func expire() {
        lock.withLock {
            let now = ContinuousClock.now
            open = open.filter { $0.value.used.duration(to: now) < .seconds(60) }
            schedule()
        }
    }

    /// One reschedulable timer per host. A rapid sequence of VoiceOver requests
    /// must not leave a minute's worth of cancelled work items in the queue.
    private func schedule() {
        guard let first = open.values.map(\.used).min() else {
            eviction?.cancel()
            eviction = nil
            return
        }
        if eviction == nil {
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.setEventHandler { [weak self] in self?.expire() }
            timer.activate()
            eviction = timer
        }
        let remaining = ContinuousClock.now.duration(to: first.advanced(by: .seconds(60)))
        eviction?.schedule(deadline: .now() + .seconds(max(1, Int(remaining.components.seconds) + 1)))
    }

    private func speaker(_ model: TinyModel) throws -> TinySpeaker {
        let key = model.key
        // Serialize opening models to bound peak memory, without holding the list lock.
        return try loading.withLock {
            let state = lock.withLock { () -> (TinySpeaker?, UInt64) in
                if let cached = open[key]?.speaker, cached.model.sha256 == model.sha256,
                   cached.model.voices == model.voices {
                    open[key]?.used = .now
                    return (cached, generation)
                }
                #if os(iOS)
                let limit = FasihPaths.isExtension ? 1 : 2
                #else
                let limit = 3
                #endif
                if open.count >= limit, let stale = open.min(by: { $0.value.used < $1.value.used })?.key {
                    open.removeValue(forKey: stale)
                }
                return (nil, generation)
            }
            if let session = state.0 { return session }
            let session = try TinySpeaker(model: model, file: path(model), threads: background ? 1 : 3)
            lock.withLock {
                guard generation == state.1,
                      listed.contains(where: { $0.model.key == key && $0.model.sha256 == model.sha256
                          && $0.model.voices == model.voices }) else { return }
                open[key] = (session, .now)
                schedule()
            }
            return session
        }
    }
    public func warm(_ voice: String) { try? start(voice) }
    public func start(_ voice: String) throws {
        guard let v = self.voice(voice) else { throw TinyError.missing }
        _ = try speaker(v.model)
    }
    public func close() {
        lock.withLock {
            generation &+= 1
            open.removeAll()
            schedule()
        }
    }
    public func speak(
        _ text: String, voice: String, rate: Int, pitch: Int, volume: Int, rateBoost: Bool, sampleRate: Int,
        pieceLimit: Int, ends: Bool, shouldStop: () -> Bool, audio: (UnsafeBufferPointer<Int16>) -> Void
    ) throws {
        guard sampleRate == 24000, let v = self.voice(voice) else { throw TinyError.missing }
        if shouldStop() { return }
        let session = try speaker(v.model)
        let options = reading()
        let pieces = PhononSpeaker.pieces(text, limit: max(0, pieceLimit))
        for (index, piece) in pieces.enumerated() {
            if shouldStop() { return }
            if index > 0 {
                let pause = PhononSpeaker.pauseMilliseconds(afterPiece: pieces[index - 1])
                let ms = PhononProsody.pauseMilliseconds(afterPieceMilliseconds: pause, rate: rate, rateBoost: rateBoost)
                if ms > 0 {
                    let silence = [Int16](repeating: 0, count: PhononProsody.pauseSamples(milliseconds: ms))
                    silence.withUnsafeBufferPointer(audio)
                }
            }
            try session.speak(
                piece, speaker: v.speaker, reading: options, rate: rate, pitch: pitch, volume: volume, rateBoost: rateBoost,
                ends: ends && index == pieces.count - 1, shouldStop: shouldStop, audio: audio)
        }
    }
}
