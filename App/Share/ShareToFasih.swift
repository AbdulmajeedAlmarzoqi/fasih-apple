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

    /// A copy of a shared file, under its own name (a Phonon voice is named after it), in a folder of its own.
    private static func copy(_ attachment: NSItemProvider) async -> URL? {
        let types = attachment.registeredTypeIdentifiers.filter { id in
            UTType(id).map { $0.conforms(to: .zip) || $0.identifier == "co.huggingface.safetensors" } ?? false
        }
        guard let type = types.first ?? attachment.registeredTypeIdentifiers.first, let inbox else { return nil }
        return await withCheckedContinuation { done in
            attachment.loadFileRepresentation(forTypeIdentifier: type) { file, _ in
                // the file is gone once this returns
                guard let file else { return done.resume(returning: nil) }
                do {
                    let folder = inbox.appendingPathComponent(UUID().uuidString)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let copy = folder.appendingPathComponent(attachment.suggestedName.map { named($0, like: file) } ?? file.lastPathComponent)
                    try FileManager.default.copyItem(at: file, to: copy)
                    done.resume(returning: copy)
                } catch {
                    done.resume(returning: nil)
                }
            }
        }
    }

    /// The name the sharing app gives the file, with the file's extension when it has none.
    private static func named(_ suggested: String, like file: URL) -> String {
        let name = suggested.replacingOccurrences(of: "/", with: "-")
        let ext = file.pathExtension
        return ext.isEmpty || (name as NSString).pathExtension.lowercased() == ext.lowercased() ? name : name + "." + ext
    }
}
