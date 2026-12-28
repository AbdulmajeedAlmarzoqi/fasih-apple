import FasihEngine
import FasihKit
import FasihPhononImport
import SwiftUI
import UniformTypeIdentifiers

// Fasih 2.1's voice files, as the add-on has them: Install a Voice from a File (a voice pack from
// Fasih's trainer or its voices release, official or not, a voice saved as a ready add-on, or a zip
// of a voice folder), and Save (voices as voice packs, to keep, to install on another device, or to
// share, Fasih on Windows included). 3.0: the same importer takes a Phonon voice (.safetensors).

enum VoiceFileTypes {
    /// A voice pack (.zip) or a voice saved as an NVDA add-on (.nvda-addon, a zip too), or a Phonon voice.
    static let all: [UTType] = [.zip, UTType(filenameExtension: "nvda-addon", conformingTo: .zip) ?? .zip, phonon]
    /// A Phonon voice (Gradium's .safetensors), a type this app declares (Info-iOS.plist, Info-macOS.plist).
    static let phonon = UTType(filenameExtension: "safetensors") ?? .data
}

/// What is asked for: a voice file of any kind (Install a Voice from a File…), a Phonon voice (Add Voice File…), or the
/// voices in files already here (shared with Fasih from another app, or opened with it).
enum VoiceFileRequest: Equatable { case any, phonon, files([URL]) }

extension VoicePackFile.Problem {
    var message: String {
        switch self {
        case .notAZip: String(localized: "This file is damaged or isn’t a voice.")
        case .noVoice: String(localized: "No voice was found in this file.")
        case .unknownLanguage(let name): String(localized: "This voice speaks \(name), a language Fasih doesn’t have.")
        case .incomplete: String(localized: "This voice is incomplete: it has neither a voice model nor recordings.")
        case .invalidName: String(localized: "This voice’s name can’t be used, so it can’t be installed.")
        }
    }
}

extension VoicePackFile.Candidate {
    /// The voice's language as the user knows it.
    var languageDisplayName: String {
        switch languageName.lowercased() {
        case "englishgb": String(localized: "British English")
        case "arabicenglish": String(localized: "Arabic and English")
        default: Format.language(pack.language ?? "ar")
        }
    }

    /// What the add-on shows before installing: the voice, its language and kind, who made it, the
    /// source of its recordings and its licence.
    var details: [String] {
        var lines = [String(localized: "Language: \(languageDisplayName)"),
                     String(localized: "Quality: \(Format.voiceKind(premium: pack.isPremium))"),
                     String(localized: "Size: \(Format.bytes(Int64(pack.size)))")]
        if let author { lines.append(String(localized: "Made by: \(author)")) }
        if let source { lines.append(String(localized: "Source of the recordings: \(source)")) }
        if let license { lines.append(String(localized: "Licence: \(license)")) }
        return lines
    }
}

extension View {
    /// Install a Voice from a File, and Add Voice File: the file to choose, then what it holds, to install or not.
    func installVoiceFile(_ request: Binding<VoiceFileRequest?>) -> some View {
        modifier(InstallVoiceFile(request: request))
    }

    /// Save: what `request` names is written as voice packs, then the folder to keep them in is chosen.
    /// Rows ask for it with the `saveVoices` action, which this sets.
    func saveVoices(_ request: Binding<[VoicePack]?>) -> some View {
        modifier(SaveVoices(request: request))
    }
}

/// Takes voice files in, one voice after the other: what a file holds is told from its content (`VoiceFileContents`), a
/// voice of Fasih's kinds is shown, then installed or not, and a Phonon voice is named, then added or not.
private struct InstallVoiceFile: ViewModifier {
    @Binding var request: VoiceFileRequest?
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @State private var choosing = false
    @State private var types = VoiceFileTypes.all
    /// What was found in the files and is not shown yet, and the folder the files are kept in meanwhile.
    @State private var waiting: [Found] = []
    @State private var workspace: URL?
    @State private var candidate: VoicePackFile.Candidate?
    @State private var phononCandidate: PhononVoiceCandidate?
    /// What failed was a Phonon voice, which is added to a model, not installed.
    @State private var adding = false
    @State private var error: String?
    @State private var busy: Busy?
    /// The voice just installed or added, offered for Fasih to speak with once nothing else is to be asked.
    @State private var offer: OfferedVoice?
    /// `showWaiting` is at work.
    @State private var showing = false

    private enum Busy { case reading, installing }

    /// A voice to show, or why a file is none.
    private enum Found: Sendable {
        case voice(VoiceFileContents.Voice)
        case problem(String)
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: request, initial: true) { _, asked in
                guard let asked else { return }
                request = nil
                if case .files(let urls) = asked { return receive(urls) }
                types = asked == .phonon ? [VoiceFileTypes.phonon] : VoiceFileTypes.all
                choosing = true
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: types) { result in
                if case .success(let url) = result { receive([url]) }
            }
            .sheet(item: $phononCandidate) { c in
                PhononVoiceFileSheet(candidate: c) { offer = $0 }
            }
            .alert(candidate.map { replacing($0) ? Text("Replace “\($0.pack.displayName)”?") : Text("Install “\($0.pack.displayName)”?") }
                   ?? Text(verbatim: ""),
                   isPresented: Binding(get: { candidate != nil }, set: { if !$0 { candidate = nil } }),
                   presenting: candidate) { c in
                Button(replacing(c) ? "Replace" : "Install") { install(c) }
                Button("Cancel", role: .cancel) { candidate = nil }
            } message: { c in
                Text((c.details + [replacing(c)
                    ? String(localized: "A voice with this name is already installed. The new one replaces it.")
                    : String(localized: "The voice will be installed on this device.")]).joined(separator: "\n"))
            }
            .alert(adding ? "The Voice Couldn’t Be Added" : "The Voice Couldn’t Be Installed",
                   isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: {
                Text(error ?? "")
            }
            .overlay {
                if let busy {
                    ProgressView(busy == .reading ? "Reading the File…" : "Installing…")
                        .padding().background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
    }

    /// Copies the files out of where they are (another app's folder, iCloud, this app's inbox), finds the voices in them,
    /// then shows the first, unless others are being shown: these wait for their turn.
    private func receive(_ urls: [URL]) {
        let folder = workspace ?? FileManager.default.temporaryDirectory.appendingPathComponent("fasih-import-\(UUID().uuidString)")
        workspace = folder
        busy = .reading
        Task {
            let found = await Task.detached(priority: .userInitiated) { Self.read(urls, into: folder) }.value
            Diagnostics.always(.voices, "\(urls.count) files read: \(found.count) voices or problems")
            waiting += found
            busy = nil
            await showWaiting()
        }
    }

    private nonisolated static func read(_ urls: [URL], into folder: URL) -> [Found] {
        urls.flatMap { url -> [Found] in
            do {
                // a folder for each: the file keeps its name, which may be the voice's
                let place = folder.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
                let copy = place.appendingPathComponent(url.lastPathComponent)
                try SharedFiles.take(url, to: copy)
                return try VoiceFileContents.voices(in: copy, workspace: folder).map(Found.voice)
            } catch is VoiceFileContents.Problem {
                return [.problem(String(localized: "“\(url.lastPathComponent)” isn’t a voice Fasih can use."))]
            } catch {
                return [.problem(VoiceStore.reason(error))]
            }
        }
    }

    /// Shows what is waiting, one after the other, each once the one before is answered and gone from the screen: nothing
    /// can be shown over an alert or a sheet still closing. After the last, the files are deleted and the voice just
    /// installed is offered.
    private func showWaiting() async {
        guard !showing else { return }
        showing = true
        defer { showing = false }
        while true {
            while busy != nil || candidate != nil || phononCandidate != nil || error != nil || SharedFiles.isSomethingInFront {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard !waiting.isEmpty else { break }
            // one offer, for a voice that came alone or last
            offer = nil
            switch waiting.removeFirst() {
            case .voice(.pack(let file, let info)): await show(file, info)
            case .voice(.phonon(let file)): await showPhonon(file)
            case .problem(let message): fail(message, adding: false)
            }
        }
        if let workspace { try? FileManager.default.removeItem(at: workspace) }
        workspace = nil
        if let offer { store.offeredVoice = offer }
        offer = nil
    }

    private func fail(_ message: String, adding: Bool) {
        self.adding = adding
        error = message
    }

    /// Reads a Phonon voice (a quarter of a megabyte, into memory), then shows what it holds; says why when no model this
    /// device can have speaks with it.
    private func showPhonon(_ url: URL) async {
        busy = .reading
        defer { busy = nil }
        do {
            let file = try await Task.detached(priority: .userInitiated) { try PhononVoiceFile(contentsOf: url) }.value
            switch store.phonon.place(for: file) {
            case .success(let place): phononCandidate = PhononVoiceCandidate(file: file, fileName: url.lastPathComponent, place: place)
            case .failure(let problem): fail(problem.message, adding: true)
            }
        } catch {
            fail(PhononVoiceStore.addingProblem(error), adding: true)
        }
    }

    private func replacing(_ c: VoicePackFile.Candidate) -> Bool { store.installed[c.pack.id] != nil }

    private func show(_ url: URL, _ voiceInfo: String?) async {
        busy = .reading
        defer { busy = nil }
        do {
            let c = try await Task.detached(priority: .userInitiated) { try VoicePackFile.inspect(url, voiceInfo: voiceInfo) }.value
            if store.nameConflict(for: c.pack) {
                fail(String(localized: "Another voice named \(c.pack.name) is already on this device. Delete it first, or rename this voice."), adding: false)
            } else {
                candidate = c
            }
        } catch let problem as VoicePackFile.Problem {
            fail(problem.message, adding: false)
        } catch {
            fail(VoiceStore.reason(error), adding: false)
        }
    }

    private func install(_ c: VoicePackFile.Candidate) {
        let new = !replacing(c)
        candidate = nil
        busy = .installing
        Task {
            do {
                try await store.install(file: c, quality: model.settings.engineQuality)
                if new, let v = store.installed[c.pack.id]?.voice, v.isArabic { offer = OfferedVoice(v) }
                busy = nil
            } catch {
                busy = nil
                fail(VoiceStore.reason(error), adding: false)
            }
        }
    }
}

/// Asks to save voices as voice packs (a row's Save Voice action, or several selected voices).
struct SaveVoicesAction {
    let request: Binding<[VoicePack]?>
    func callAsFunction(_ packs: [VoicePack]) { request.wrappedValue = packs }
}

extension EnvironmentValues {
    @Entry var saveVoices: SaveVoicesAction? = nil
}

private struct SaveVoices: ViewModifier {
    @Binding var request: [VoicePack]?
    @Environment(VoiceStore.self) private var store
    @State private var files: [URL] = []
    @State private var choosing = false
    @State private var error: String?

    @State private var pending: [VoicePack] = []
    @State private var preparing: Task<Void, Never>?

    private func prepare(_ packs: [VoicePack], as format: VoicePackFile.ExportFormat) {
        guard !packs.isEmpty, preparing == nil else { return }
        AccessibilityNotification.Announcement(packs.count == 1
            ? String(localized: "Preparing \(packs[0].displayName)…")
            : String(localized: "Preparing \(packs.count) voices…")).post()
        preparing = Task {
            defer { preparing = nil }
            do {
                files = try await store.prepareSave(packs, format: format)
                choosing = true
            } catch is CancellationError {
            } catch Downloader.DownloadError.cancelled {
            } catch {
                self.error = VoiceStore.reason(error)
            }
        }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.saveVoices, SaveVoicesAction(request: $request))
            .onChange(of: request) { _, requested in
                guard let packs = requested, !packs.isEmpty else { return }
                request = nil
                if packs.allSatisfy({ store.isLocal($0) }) { pending = packs }
                else { prepare(packs, as: .pack) }
            }
            .alert("Save As", isPresented: Binding(get: { !pending.isEmpty }, set: { if !$0 { pending = [] } }),
                   presenting: pending) { packs in
                Button("Voice Pack (.zip)") { prepare(packs, as: .pack) }
                Button("NVDA Add-on (.nvda-addon)") { prepare(packs, as: .addOn) }
                Button("Cancel", role: .cancel) {}
            }
            .onDisappear { preparing?.cancel() }
            .fileMover(isPresented: $choosing, files: files) { result in
                switch result {
                case .success(let moved):
                    AccessibilityNotification.Announcement(moved.count == 1
                        ? String(localized: "\(moved[0].lastPathComponent) was saved.")
                        : String(localized: "\(moved.count) voices were saved.")).post()
                case .failure(let e):
                    if (e as? CocoaError)?.code != .userCancelled { error = e.localizedDescription }
                }
                VoiceStore.discardSaved(files)
                files = []
            }
            .onChange(of: choosing) { _, now in
                // dismissed without choosing a folder: nothing is kept
                if !now && !files.isEmpty {
                    let left = files
                    Task { try? await Task.sleep(for: .seconds(1)); if !choosing { VoiceStore.discardSaved(left) } }
                }
            }
            .alert("The Voices Couldn’t Be Saved", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: {
                Text(error ?? "")
            }
            .overlay {
                if store.saving > 0 {
                    VStack(spacing: 12) {
                        ProgressView("Preparing Voices…")
                        Button("Cancel", role: .cancel) { preparing?.cancel() }
                    }
                    .padding()
                    .background(.regularMaterial, in: .rect(cornerRadius: 12))
                }
            }
    }
}

/// A voice while voices are being chosen (Select): its name and details, and whether it is chosen.
/// Activating it chooses it, or no longer.
struct SelectableVoiceRow: View {
    let name: String
    let details: String
    let isSelected: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.headline)
                    if !details.isEmpty { Text(details).font(.subheadline).foregroundStyle(.fasihSecondary) }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(name))
        .accessibilityValue(Text(details))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(isSelected ? Text("Deselects the voice.") : Text("Selects the voice."))
    }
}
