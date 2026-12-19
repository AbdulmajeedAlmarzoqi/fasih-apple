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
    /// A Phonon voice (Gradium's .safetensors), a type no system declares.
    static let phonon = UTType(filenameExtension: "safetensors") ?? .data

    static func isPhonon(_ url: URL) -> Bool { url.pathExtension.lowercased() == "safetensors" }
}

/// What is asked for: a voice file of any kind (Install a Voice from a File…), or a Phonon voice (Add Voice File…).
enum VoiceFileRequest { case any, phonon }

extension VoicePackFile.Problem {
    var message: String {
        switch self {
        case .notAZip: String(localized: "This file is not a voice: it is not a zip file.")
        case .noVoice: String(localized: "No voice was found in this file (it has no voice.info).")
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

private struct InstallVoiceFile: ViewModifier {
    @Binding var request: VoiceFileRequest?
    @Environment(AppModel.self) private var model
    @Environment(VoiceStore.self) private var store
    @State private var choosing = false
    @State private var types = VoiceFileTypes.all
    @State private var candidate: VoicePackFile.Candidate?
    @State private var phononCandidate: PhononVoiceCandidate?
    /// What failed was a Phonon voice, which is added to a model, not installed.
    @State private var adding = false
    @State private var error: String?
    @State private var reading = false

    func body(content: Content) -> some View {
        content
            .onChange(of: request, initial: true) { _, asked in
                guard let asked else { return }
                request = nil
                adding = asked == .phonon
                // no model to add it to: said before a file is chosen
                if asked == .phonon, let problem = store.phonon.targets().problem {
                    error = problem
                    return
                }
                types = asked == .phonon ? [VoiceFileTypes.phonon] : VoiceFileTypes.all
                choosing = true
            }
            .fileImporter(isPresented: $choosing, allowedContentTypes: types) { result in
                if case .success(let url) = result {
                    adding = VoiceFileTypes.isPhonon(url)
                    if adding { readPhonon(url) } else { read(url) }
                }
            }
            .sheet(item: $phononCandidate) { PhononVoiceFileSheet(candidate: $0) }
            .alert(candidate.map { replacing($0) ? Text("Replace “\($0.pack.displayName)”?") : Text("Install “\($0.pack.displayName)”?") }
                   ?? Text(verbatim: ""),
                   isPresented: Binding(get: { candidate != nil }, set: { if !$0 { discard() } }),
                   presenting: candidate) { c in
                Button(replacing(c) ? "Replace" : "Install") { install(c) }
                Button("Cancel", role: .cancel) { discard() }
            } message: { c in
                Text((c.details + [replacing(c)
                    ? String(localized: "A voice with this name is already installed. The new one replaces it.")
                    : String(localized: "The voice is installed on this device.")]).joined(separator: "\n"))
            }
            .alert(adding ? "The Voice Couldn’t Be Added" : "The Voice Couldn’t Be Installed",
                   isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: {
                Text(error ?? "")
            }
            .overlay {
                if reading { ProgressView("Reading the File…").padding().background(.regularMaterial, in: .rect(cornerRadius: 12)) }
            }
    }

    /// Reads a Phonon voice (a quarter of a megabyte, into memory), then shows what it holds; says why when no model on
    /// this device can speak with it.
    private func readPhonon(_ url: URL) {
        reading = true
        Task {
            defer { reading = false }
            do {
                let file = try await Task.detached(priority: .userInitiated) { () throws -> PhononVoiceFile in
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    return try PhononVoiceFile(contentsOf: url)
                }.value
                let targets = store.phonon.targets(for: file)
                if case .models(let models) = targets {
                    phononCandidate = PhononVoiceCandidate(file: file, fileName: url.lastPathComponent, models: models)
                } else {
                    error = targets.problem
                }
            } catch {
                self.error = PhononVoiceStore.addingProblem(error)
            }
        }
    }

    private func replacing(_ c: VoicePackFile.Candidate) -> Bool { store.installed[c.pack.id] != nil }

    /// Copies the chosen file out of where it is (another app's folder, iCloud), then reads it.
    private func read(_ url: URL) {
        reading = true
        Task {
            defer { reading = false }
            do {
                let c = try await Task.detached(priority: .userInitiated) { () throws -> VoicePackFile.Candidate in
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fasih-import-\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let copy = folder.appendingPathComponent(url.lastPathComponent)
                    try FileManager.default.copyItem(at: url, to: copy)
                    do { return try VoicePackFile.inspect(copy) } catch {
                        try? FileManager.default.removeItem(at: folder)
                        throw error
                    }
                }.value
                if store.nameConflict(for: c.pack) {
                    try? FileManager.default.removeItem(at: c.file.deletingLastPathComponent())
                    error = String(localized: "Another voice named \(c.pack.name) is already on this device. Delete it first, or rename this voice.")
                } else {
                    candidate = c
                }
            } catch let problem as VoicePackFile.Problem {
                error = problem.message
            } catch {
                self.error = VoiceStore.reason(error)
            }
        }
    }

    private func install(_ c: VoicePackFile.Candidate) {
        candidate = nil
        Task {
            defer { try? FileManager.default.removeItem(at: c.file.deletingLastPathComponent()) }
            do {
                try await store.install(file: c, quality: model.settings.engineQuality)
            } catch {
                self.error = VoiceStore.reason(error)
            }
        }
    }

    private func discard() {
        if let c = candidate { try? FileManager.default.removeItem(at: c.file.deletingLastPathComponent()) }
        candidate = nil
    }
}

/// Asks to save voices as voice packs (a row's Save Voice action, or several selected voices).
struct SaveVoicesAction {
    let save: ([VoicePack]) -> Void
    func callAsFunction(_ packs: [VoicePack]) { save(packs) }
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

    func body(content: Content) -> some View {
        content
            .environment(\.saveVoices, SaveVoicesAction { request = $0 })
            .task(id: request?.map(\.id)) {
                guard let packs = request, !packs.isEmpty else { return }
                AccessibilityNotification.Announcement(packs.count == 1
                    ? String(localized: "Preparing \(packs[0].displayName)…")
                    : String(localized: "Preparing \(packs.count) voices…")).post()
                do {
                    files = try await store.prepareSave(packs)
                    choosing = true
                } catch {
                    if case Downloader.DownloadError.cancelled = error {} else { self.error = VoiceStore.reason(error) }
                }
                request = nil
            }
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
                    ProgressView("Preparing Voices…").padding().background(.regularMaterial, in: .rect(cornerRadius: 12))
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
