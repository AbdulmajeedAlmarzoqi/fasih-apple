import Foundation

/// A release's notes as What's New shows them: an introduction, then sections, each with a heading and items, in one
/// language. Read from the Markdown of a GitHub release, which holds English first, then a line `---` and the Arabic in
/// `<div dir="rtl">…</div>`; or parts marked `<!-- lang:en -->`, `<!-- lang:ar -->`. The app has no notes of its own:
/// What's New shows the installed version's release, and only it.
public struct ReleaseNotes: Codable, Equatable, Sendable {
    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public var id: Int
        public var title: String?
        public var paragraphs: [String] = []
        /// Each item's Markdown (inline only: **bold**, *italic*, `code`, links).
        public var items: [String] = []
    }

    /// The language of the notes: "en", "ar" or "fr".
    public var language: String
    public var intro: [String] = []
    public var sections: [Section] = []

    public var isRightToLeft: Bool { language == "ar" }
    public var isEmpty: Bool { intro.isEmpty && sections.allSatisfy { $0.paragraphs.isEmpty && $0.items.isEmpty } }

    public init(language: String, intro: [String] = [], sections: [Section] = []) {
        self.language = language
        self.intro = intro
        self.sections = sections
    }

    // MARK: - reading

    /// The notes of a release body in a language ("ar", "en", "fr"), else in English, else in its only part.
    public static func parse(_ body: String, language: String) -> ReleaseNotes? {
        let parts = Self.parts(of: body)
        let lang = Self.baseLanguage(language)
        for candidate in [lang, "en"] {
            if let text = parts[candidate] {
                let notes = markdown(text, language: candidate)
                if !notes.isEmpty { return notes }
            }
        }
        if let (key, text) = parts.first {
            let notes = markdown(text, language: key)
            return notes.isEmpty ? nil : notes
        }
        return nil
    }

    /// Match the app language independently of region. Earlier releases fall back to English.
    public static func baseLanguage(_ language: String) -> String {
        switch language.prefix(while: { $0 != "-" && $0 != "_" }).lowercased() {
        case "ar": "ar"
        case "fr": "fr"
        default: "en"
        }
    }

    /// A release body's text by language.
    public static func parts(of body: String) -> [String: String] {
        let text = body.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // parts marked with their language
        let marker = try! NSRegularExpression(pattern: "<!--\\s*lang\\s*:\\s*([A-Za-z-]+)\\s*-->", options: .caseInsensitive)
        let ns = text as NSString
        let marks = marker.matches(in: text, range: NSRange(location: 0, length: ns.length))
        if !marks.isEmpty {
            var parts: [String: String] = [:]
            let before = ns.substring(to: marks[0].range.location)
            for (i, m) in marks.enumerated() {
                let lang = baseLanguage(ns.substring(with: m.range(at: 1)))
                let end = i + 1 < marks.count ? marks[i + 1].range.location : ns.length
                let start = NSMaxRange(m.range)
                parts[lang, default: ""] += ns.substring(with: NSRange(location: start, length: end - start))
            }
            if parts["en"] == nil, !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts["en"] = before }
            return parts.mapValues(stripHTML)
        }
        // English, then the Arabic in a right-to-left block
        let rtl = try! NSRegularExpression(pattern: "<div[^>]*\\bdir\\s*=\\s*[\"']?rtl[\"']?[^>]*>", options: .caseInsensitive)
        if let m = rtl.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) {
            let english = ns.substring(to: m.range.location)
            var arabic = ns.substring(from: NSMaxRange(m.range))
            if let close = arabic.range(of: "</div>", options: [.caseInsensitive, .backwards]) {
                arabic = String(arabic[..<close.lowerBound])
            }
            var parts = ["ar": stripHTML(arabic)]
            if !english.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts["en"] = stripHTML(english) }
            return parts
        }
        return ["en": stripHTML(text)]
    }

    /// Without HTML comments and tags (`<div>`, `<br>`, `<p dir="rtl">`), which the notes do not show.
    static func stripHTML(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "<!--[\\s\\S]*?-->", with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        out = out.replacingOccurrences(of: "</?(?:div|p|span|details|summary|sup|sub)\\b[^>]*>", with: "",
                                       options: [.regularExpression, .caseInsensitive])
        return out
    }

    /// The Markdown of one language: headings (`#`…`######`) start sections, list items (`-`, `*`, `+`, `•`, `1.`)
    /// are items, other lines are paragraphs (lines in a row are one paragraph), rules (`---`) are left out.
    public static func markdown(_ text: String, language: String) -> ReleaseNotes {
        var notes = ReleaseNotes(language: language)
        var section: Section?
        var paragraph: [String] = []
        var lastWasItem = false

        func endParagraph() {
            guard !paragraph.isEmpty else { return }
            let p = paragraph.joined(separator: " ")
            if section != nil { section!.paragraphs.append(p) } else { notes.intro.append(p) }
            paragraph = []
        }
        func endSection() {
            endParagraph()
            if let s = section, !(s.paragraphs.isEmpty && s.items.isEmpty) || s.title != nil { notes.sections.append(s) }
            section = nil
        }

        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                endParagraph()
                lastWasItem = false
                continue
            }
            if line.range(of: "^(?:-{3,}|\\*{3,}|_{3,})$", options: .regularExpression) != nil {
                endParagraph()
                lastWasItem = false
                continue
            }
            if let h = line.range(of: "^#{1,6}\\s+", options: .regularExpression) {
                endSection()
                let title = String(line[h.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "# "))
                section = Section(id: notes.sections.count, title: title.isEmpty ? nil : title)
                lastWasItem = false
                continue
            }
            if let b = line.range(of: "^(?:[-*+•]|\\d{1,3}[.)])\\s+", options: .regularExpression) {
                endParagraph()
                if section == nil { section = Section(id: notes.sections.count, title: nil) }
                section!.items.append(String(line[b.upperBound...]))
                lastWasItem = true
                continue
            }
            // a line right under an item, indented or not, continues it (as Markdown reads it)
            if lastWasItem, let s = section, !s.items.isEmpty {
                section!.items[s.items.count - 1] += " " + line
                continue
            }
            paragraph.append(line)
        }
        endSection()
        // sections numbered in order
        for i in notes.sections.indices { notes.sections[i].id = i }
        return notes
    }

    // MARK: - GitHub

    public static let apiHost = "api.github.com"

    /// The release of a version on GitHub (`v2.2`).
    public static func releaseURL(version: String, repository: String = "AbdulmajeedAlmarzoqi/fasih-apple",
                                  host: String = apiHost) -> URL {
        var components = URLComponents()
        components.scheme = host == apiHost ? "https" : "http"
        let parts = host.split(separator: ":", maxSplits: 1)
        components.host = String(parts[0])
        if parts.count == 2 { components.port = Int(parts[1]) }
        components.path = "/repos/\(repository)/releases/tags/v\(version)"
        return components.url ?? URL(string: "https://\(apiHost)")!
    }

    public enum FetchError: Error, Equatable {
        /// There is no release for this version (yet).
        case notFound
        case badResponse(Int)
    }

    /// Why a version's notes can't be shown.
    public enum Unavailable: Equatable, Sendable {
        /// The device isn't connected, or GitHub can't be reached from it.
        case offline
        /// The version has no notes on GitHub: What's New isn't offered.
        case notPublished
        /// GitHub answered with an error (busy, limited): another time.
        case failed
    }

    /// What a failed fetch means for What's New.
    public static func unavailable(_ error: Error) -> Unavailable {
        if let e = error as? FetchError { return e == .notFound ? .notPublished : .failed }
        if error is URLError { return .offline }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain ? .offline : .failed
    }

    /// The body of a version's release, from GitHub's API: no account, no cookies, nothing stored, a short timeout; the
    /// request says only that it is Fasih ("User-Agent: Fasih") and which version it asks for.
    public static func fetchBody(version: String, timeout: TimeInterval = 8, host: String = apiHost) async throws -> String {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout * 2
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: releaseURL(version: version, host: host))
        request.setValue("Fasih", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        // not the device's languages, which the system would otherwise send: the notes hold both languages
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 { throw FetchError.notFound }
        guard status == 200 else { throw FetchError.badResponse(status) }
        struct Release: Decodable { var body: String?; var draft: Bool?; var tag_name: String? }
        let release = try JSONDecoder().decode(Release.self, from: data)
        guard let body = release.body, release.draft != true, !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw FetchError.notFound }
        return body
    }
}

/// What the app shows when it opens: the welcome on the first launch, What's New after an update, then (once) Help
/// Improve Fasih while diagnostics are off.
public enum LaunchSheet: String, Codable, Sendable, Identifiable, CaseIterable {
    case welcome, whatsNew, helpImprove
    public var id: String { rawValue }

    /// The sheets for this launch, in order.
    /// - lastVersion: the version that last showed its welcome or What's New (nil: none ever did).
    /// - existingInstall: Fasih was used before on this device (settings, voices or preferences of an earlier version).
    /// - helpImproveAnswered: Help Improve Fasih was shown and answered (or dismissed) before.
    public static func plan(lastVersion: String?, currentVersion: String, existingInstall: Bool,
                            helpImproveAnswered: Bool, diagnosticsOn: Bool) -> [LaunchSheet] {
        var sheets: [LaunchSheet] = []
        if let lastVersion {
            if isVersion(currentVersion, newerThan: lastVersion) { sheets.append(.whatsNew) }
        } else {
            sheets.append(existingInstall ? .whatsNew : .welcome)
        }
        if !helpImproveAnswered && !diagnosticsOn { sheets.append(.helpImprove) }
        return sheets
    }

    /// "2.2" newer than "2.1.1": compared number by number, a missing number being 0.
    public static func isVersion(_ a: String, newerThan b: String) -> Bool {
        func numbers(_ v: String) -> [Int] {
            v.split(whereSeparator: { !$0.isNumber }).map { Int($0) ?? 0 }
        }
        var x = numbers(a), y = numbers(b)
        let n = max(x.count, y.count)
        x += Array(repeating: 0, count: n - x.count)
        y += Array(repeating: 0, count: n - y.count)
        return x.lexicographicallyPrecedes(y) == false && x != y
    }
}
