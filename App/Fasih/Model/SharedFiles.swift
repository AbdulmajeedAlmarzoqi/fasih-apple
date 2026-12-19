import FasihKit
import Foundation
import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The files opened with Fasih, until a window installs the voices in them.
@MainActor @Observable
final class OpenedFiles {
    static let shared = OpenedFiles()
    /// The files opened on Mac and not taken by a window yet. (On iPhone and iPad each window is given its own.)
    var waiting: [URL] = []
}

#if os(macOS)
/// Receives the files opened with Fasih on Mac, all of them: SwiftUI's onOpenURL is given only the first of several. (It
/// still sees to a window being open for them: RootView's handlesExternalEvents.)
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The shared files given to a window already.
    private var taken: Set<String> = []

    func application(_ application: NSApplication, open urls: [URL]) {
        // Share > Fasih leaves every file before it opens the app, which may be told of one of them, or of each on its own:
        // all are taken at once, each one time (its folder's name is its own)
        let shared = SharedFiles.leftByExtension().filter { taken.insert($0.path).inserted }
        let opened = urls.filter { $0.isFileURL && !SharedFiles.isLeftByExtension($0) }
        Diagnostics.always(.app, "\(opened.count) files opened, \(shared.count) shared")
        OpenedFiles.shared.waiting += opened + shared
    }
}
#endif

/// Files shared with Fasih from another app, or opened with it: voice files, which the window that receives them installs
/// (`RootView`, `InstallVoiceFile`).
///
/// On iPhone and iPad the system copies a shared file into the app's inbox and opens Fasih with it. On
/// Mac a file is opened where it is, or comes from Share > Fasih (App/Share), which leaves a copy in the App Group and
/// opens Fasih with that. The copies are this app's to delete.
enum SharedFiles {
    /// Copies a file to `copy`, and deletes it when it was a copy left for this app.
    nonisolated static func take(_ url: URL, to copy: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try FileManager.default.copyItem(at: url, to: copy)
        guard isLeftForUs(url) else { return }
        // the share extension gives each file a folder of its own
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.removeItem(at: inboxes.contains { path($0) == path(folder) } ? url : folder)
    }

    /// Where those copies are left: by the system (in the temporary folder for an app with scenes, else in Documents), and by
    /// the Mac's share extension.
    private nonisolated static var inboxes: [URL] {
        let fm = FileManager.default
        return [fm.temporaryDirectory.appendingPathComponent((Bundle.main.bundleIdentifier ?? "") + "-Inbox"),
                fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Inbox"),
                FasihPaths.shared.sharedFiles]
    }

    private nonisolated static func path(_ url: URL) -> String { url.resolvingSymlinksInPath().path }

    private nonisolated static func isLeftForUs(_ url: URL) -> Bool { inboxes.contains { path(url).hasPrefix(path($0) + "/") } }

    nonisolated static func isLeftByExtension(_ url: URL) -> Bool { path(url).hasPrefix(path(FasihPaths.shared.sharedFiles) + "/") }

    /// The files the Mac's share extension left and no window has taken: each in a folder of its own.
    nonisolated static func leftByExtension() -> [URL] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: FasihPaths.shared.sharedFiles, includingPropertiesForKeys: nil)) ?? []
        return folders.sorted { $0.path < $1.path }.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [] }
    }

    /// Deletes what earlier launches left unopened (the app was quit before it took them), a day later.
    nonisolated static func clean() {
        let fm = FileManager.default
        for folder in inboxes {
            let items = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for item in items {
                let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                if date < Date(timeIntervalSinceNow: -86400) { try? fm.removeItem(at: item) }
            }
        }
    }

    /// Whether a sheet or an alert is in front, which nothing else can be shown over.
    @MainActor static var isSomethingInFront: Bool {
        #if os(macOS)
        NSApp.modalWindow != nil || NSApp.windows.contains { $0.attachedSheet != nil }
        #else
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.isKeyWindow && $0.rootViewController?.presentedViewController != nil }
        #endif
    }
}
