import CoreTransferable
import FasihKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings > Diagnostics: the switch, and what was recorded, to share, view or delete (`Diagnostics`). Shown while
/// diagnostics are on, and while anything recorded is left after they were turned off (kept 14 days at most).
struct DiagnosticsSettingsSection: View {
    @Binding var settings: FasihSettings
    @State private var confirmDelete = false
    @State private var recorded = DiagnosticsFile.shared.size > 0
    #if os(macOS)
    @State private var showLog = false
    #endif

    var body: some View {
        Section {
            Toggle("Record Diagnostics", isOn: Binding(
                get: { settings.detailedDiagnostics },
                set: { DiagnosticsSwitch.set($0, settings: &settings) }))
            if settings.detailedDiagnostics || recorded {
                ShareLink(item: DiagnosticsReport(), preview: SharePreview(Text("Fasih Diagnostics"))) {
                    Text("Share Diagnostics")
                }
                #if os(macOS)
                Button("View Diagnostics") { showLog = true }
                #else
                NavigationLink("View Diagnostics") { DiagnosticsLogView() }
                #endif
                Button("Delete Diagnostics", role: .destructive) { confirmDelete = true }
            }
        } header: {
            Text("Diagnostics").headerStyle()
        } footer: {
            Text("Diagnostics are kept only on this \(DeviceKind.current.name) and never include what Fasih reads. They’re shared only if you choose.")
                .footnoteStyle()
        }
        .alert("Delete Diagnostics?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                DiagnosticsFile.shared.clear()
                recorded = false
                #if os(iOS)
                // the speech extension's, in its own container
                Task.detached(priority: .userInitiated) { _ = await ExtensionDiagnostics.ask(.delete) }
                #endif
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The diagnostics recorded on this \(DeviceKind.current.name) will be deleted.")
        }
        .onAppear { recorded = DiagnosticsFile.shared.size > 0 }
        #if os(macOS)
        .sheet(isPresented: $showLog) {
            NavigationStack {
                DiagnosticsLogView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showLog = false }
                        }
                    }
            }
            .frame(minWidth: 640, idealWidth: 720, minHeight: 480, idealHeight: 560)
        }
        #endif
    }
}

/// Turning diagnostics on and off, from Settings or Help Improve Fasih.
@MainActor
enum DiagnosticsSwitch {
    static func set(_ on: Bool, settings: inout FasihSettings) {
        guard on != settings.detailedDiagnostics else { return }
        // a choice made: Help Improve Fasih does not ask again
        UserDefaults.standard.set(true, forKey: LaunchFlow.helpImproveKey)
        if on {
            settings.detailedDiagnostics = true
            // saved now, so what follows is recorded; the files made for the speech extension to write into
            SettingsStore.shared.save(settings)
            DiagnosticsFile.shared.prepare()
            Diagnostics.always(.app, "diagnostics turned on: \(Diagnostics.versions), language \(Bundle.main.preferredLocalizations.first ?? "-")")
            Diagnostics.log(.app, "settings: \(Diagnostics.settingsSummary(settings))")
            Diagnostics.log(.voices, "voices: \(Diagnostics.voicesSummary())")
        } else {
            Diagnostics.always(.app, "diagnostics turned off")
            settings.detailedDiagnostics = false
        }
    }
}

/// The report as a file, assembled when it is shared: `Fasih Diagnostics.txt`.
struct DiagnosticsReport: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .plainText) { _ in
            SentTransferredFile(try await Task.detached(priority: .userInitiated) { try await DiagnosticsReport.write() }.value)
        }
        .suggestedFileName("Fasih Diagnostics.txt")
    }

    /// The report's text now: the app's events and the speech extension's, in time order. On iPhone and iPad the
    /// extension is asked for its own (`ExtensionDiagnostics`); if it can't be, the report says so.
    static func text() async -> String {
        var lists = [DiagnosticsFile.shared.lines()]
        var notes: [String] = []
        #if os(iOS)
        switch await ExtensionDiagnostics.ask(.read) {
        case .lines(let lines): lists.append(lines)
        case .failed(let reason): notes.append("Speech extension: its events could not be read (\(reason)).")
        }
        #endif
        return Diagnostics.report(lines: DiagnosticsFile.merge(lists),
                                  appLanguage: Bundle.main.preferredLocalizations.first ?? "en",
                                  deviceLanguage: Locale.preferredLanguages.first ?? "-", notes: notes)
    }

    /// Writes the report into a new temporary folder (the reports shared before are removed).
    static func write() async throws -> URL {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory
        for old in (try? fm.contentsOfDirectory(atPath: tmp.path)) ?? [] where old.hasPrefix("diagnostics-") {
            try? fm.removeItem(at: tmp.appendingPathComponent(old))
        }
        let folder = tmp.appendingPathComponent("diagnostics-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Fasih Diagnostics.txt")
        try await text().write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

/// View Diagnostics: exactly what Share Diagnostics sends, to read before sharing.
struct DiagnosticsLogView: View {
    @State private var lines: [String]?

    var body: some View {
        Group {
            if let lines {
                ScrollView([.vertical]) {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(lines.indices, id: \.self) { i in
                            Text(verbatim: lines[i])
                                .font(.caption.monospaced())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                // the fields apart, as they are seen
                                .accessibilityLabel(Text(verbatim: lines[i].replacingOccurrences(of: "\t", with: ", ")))
                        }
                    }
                    .textSelection(.enabled)
                    .padding()
                }
                // the file is in English, written left to right
                .environment(\.layoutDirection, .leftToRight)
            } else {
                ProgressView()
                    .accessibilityLabel(Text("Loading"))
            }
        }
        .navigationTitle("Diagnostics")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: DiagnosticsReport(), preview: SharePreview(Text("Fasih Diagnostics")))
            }
        }
        .task {
            let text = await Task.detached(priority: .userInitiated) { await DiagnosticsReport.text() }.value
            lines = text.components(separatedBy: "\n")
        }
    }
}
