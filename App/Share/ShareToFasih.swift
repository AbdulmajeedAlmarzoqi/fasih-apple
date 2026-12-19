import AppKit
import UniformTypeIdentifiers

/// Share > Fasih on Mac, for voice files (Finder, WhatsApp, Mail): leaves a copy of each in the App Group and opens Fasih
/// with them, which installs the voices as it does any file opened with it. There is nothing to ask here, so no window is
/// shown. (On iPhone and iPad the share sheet opens Fasih with the file itself, and no extension is needed.)
final class ShareToFasih: NSViewController {
    override func loadView() { view = NSView(frame: .zero) }

    override func beginRequest(with context: NSExtensionContext) {
        super.beginRequest(with: context)
        let attachments = context.inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
        Task { @MainActor in
            var files: [URL] = []
            for a in attachments {
                if let file = await Self.copy(a) { files.append(file) }
            }
            do {
                guard !files.isEmpty else { throw CocoaError(.fileReadUnknown) }
                // FasihShare.appex is in Fasih.app/Contents/PlugIns
                let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                _ = try await NSWorkspace.shared.open(files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                context.completeRequest(returningItems: nil)
            } catch {
                context.cancelRequest(withError: error)
            }
        }
    }

    /// Where the app looks for what is shared with it (`FasihPaths.sharedFiles`).
    private static var inbox: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "FasihAppGroup") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return container.appendingPathComponent("Library/Application Support/Fasih/Shared")
    }

    /// A copy of a shared file, under its own name (a Phonon voice is named after it).
    private static func copy(_ attachment: NSItemProvider) async -> URL? {
        // the file itself, when a file is shared: the copy the system would make of it loses its name
        if let file = await original(attachment), let copy = keep(file, as: file.lastPathComponent) { return copy }
        // an app that shares what a file holds, without a file
        let types = attachment.registeredTypeIdentifiers.filter { id in
            UTType(id).map { $0.conforms(to: .zip) || $0.identifier == "co.huggingface.safetensors" } ?? false
        }
        guard let type = types.first else { return nil }
        return await withCheckedContinuation { done in
            attachment.loadFileRepresentation(forTypeIdentifier: type) { file, _ in
                // the file is gone once this returns
                done.resume(returning: file.flatMap { f in keep(f, as: attachment.suggestedName.map { named($0, like: f) } ?? f.lastPathComponent) })
            }
        }
    }

    /// The file an attachment is, where it lies.
    private static func original(_ attachment: NSItemProvider) async -> URL? {
        let type = UTType.fileURL.identifier
        guard attachment.hasItemConformingToTypeIdentifier(type) else { return nil }
        return await withCheckedContinuation { done in
            attachment.loadItem(forTypeIdentifier: type) { item, _ in
                done.resume(returning: (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) })
            }
        }
    }

    /// Copies a file into a folder of its own in the inbox.
    private static func keep(_ file: URL, as name: String) -> URL? {
        guard let folder = inbox?.appendingPathComponent(UUID().uuidString) else { return nil }
        let access = file.startAccessingSecurityScopedResource()
        defer { if access { file.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appendingPathComponent(name)
            try FileManager.default.copyItem(at: file, to: copy)
            return copy
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
    }

    /// The name the sharing app gives the file, with the file's extension when it has none.
    private static func named(_ suggested: String, like file: URL) -> String {
        let name = suggested.replacingOccurrences(of: "/", with: "-")
        let ext = file.pathExtension
        return ext.isEmpty || (name as NSString).pathExtension.lowercased() == ext.lowercased() ? name : name + "." + ext
    }
}
