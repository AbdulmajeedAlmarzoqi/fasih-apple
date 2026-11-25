#if DEBUG && os(iOS)
import UIKit

/// Development check (debug builds only, with the `-FasihAXDump` launch argument): writes what
/// VoiceOver would find on each screen visited, with every element's custom actions, to
/// `axdump.txt` in the app's Documents folder, so duplicate actions can be caught.
@MainActor
enum AccessibilityDump {
    private static var seen: [String] = []
    private static var known = Set<String>()

    static func startIfRequested() {
        guard ProcessInfo.processInfo.arguments.contains("-FasihAXDump") else { return }
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            Task { @MainActor in write() }
        }
    }

    private static func write() {
        for scene in UIApplication.shared.connectedScenes {
            for window in (scene as? UIWindowScene)?.windows ?? [] { walk(window, depth: 0) }
        }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("axdump.txt")
        try? seen.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private static func walk(_ object: NSObject, depth: Int) {
        guard depth < 80 else { return }
        if object.isAccessibilityElement {
            let actions = (object.accessibilityCustomActions ?? []).map(\.name)
            let line = "\(object.accessibilityLabel ?? "") | value=\(object.accessibilityValue ?? "") | traits=\(object.accessibilityTraits.rawValue) | actions=\(actions)"
            if known.insert(line).inserted { seen.append(line) }
            return   // VoiceOver does not look inside an element
        }
        var children: [NSObject] = []
        if let elements = object.accessibilityElements as? [NSObject], !elements.isEmpty {
            children = elements
        } else {
            let n = object.accessibilityElementCount()
            if n != NSNotFound, n > 0 {
                for i in 0..<n { if let c = object.accessibilityElement(at: i) as? NSObject { children.append(c) } }
            }
        }
        if children.isEmpty, let view = object as? UIView { children = view.subviews }
        for c in children { walk(c, depth: depth + 1) }
    }
}
#endif
