import Foundation

/// One piece of a text to convert: a voice speaks it as one utterance.
public struct TextPiece: Equatable, Sendable {
    public var text: String
    /// Whether it ends its paragraph (a longer pause follows).
    public var endsParagraph: Bool

    public init(_ text: String, endsParagraph: Bool) {
        self.text = text
        self.endsParagraph = endsParagraph
    }
}

/// The text cut into pieces (Fasih 2.2's `book_text.pieces`): every line is a paragraph, and a paragraph is cut at the
/// ends of its sentences into pieces of at most about `longest` characters; a sentence longer than that is cut at a
/// comma (Arabic or Latin) or an Arabic semicolon in its last two thirds, else at a space. Characters are counted as
/// Python counts them (Unicode scalars), so the pieces are the add-on's.
public enum TextPieces {
    public static let longest = 600

    public static func split(_ text: String, longest: Int = longest) -> [TextPiece] {
        var out: [TextPiece] = []
        for line in text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false) {
            let para = strip(Array(line))
            if para.isEmpty { continue }
            var cur: [Unicode.Scalar] = []
            for sentence in sentences(para) {
                // the rest of the sentence is sentence[from...] (a book may hold one sentence of a megabyte:
                // it is cut by moving `from`, never by copying what is left)
                var from = 0
                while sentence.count - from > longest {
                    // a sentence with no end in sight: cut at a comma, else a space (positions from `from`)
                    var cut = max(rfind("،", in: sentence, from: from, length: longest),
                                  rfind(",", in: sentence, from: from, length: longest),
                                  rfind("؛", in: sentence, from: from, length: longest))
                    if cut < longest / 3 { cut = rfind(" ", in: sentence, from: from, length: longest) }
                    if cut <= 0 { cut = longest }
                    if !cur.isEmpty {
                        out.append(TextPiece(string(cur), endsParagraph: false))
                        cur = []
                    }
                    let end = min(from + cut + 1, sentence.count)
                    out.append(TextPiece(string(strip(Array(sentence[from..<end]))), endsParagraph: false))
                    from = end
                    while from < sentence.count && isSpace(sentence[from]) { from += 1 }
                }
                let s = from == 0 ? sentence : strip(Array(sentence[from...]))
                if !cur.isEmpty && cur.count + 1 + s.count > longest {
                    out.append(TextPiece(string(cur), endsParagraph: false))
                    cur = s
                } else {
                    cur = strip(cur + [" "] + s)
                }
            }
            if !cur.isEmpty {
                out.append(TextPiece(string(cur), endsParagraph: true))
            } else if !out.isEmpty {
                out[out.count - 1].endsParagraph = true
            }
        }
        return out.filter { !$0.text.isEmpty }
    }

    /// `re.split(r"(?<=[.!?؟。])\s+", para)`.
    static func sentences(_ para: [Unicode.Scalar]) -> [[Unicode.Scalar]] {
        var out: [[Unicode.Scalar]] = []
        var start = 0
        var i = 0
        while i < para.count {
            if i > 0, isSpace(para[i]), sentenceEnds.contains(para[i - 1]) {
                var j = i
                while j < para.count && isSpace(para[j]) { j += 1 }
                out.append(Array(para[start..<i]))
                start = j
                i = j
                continue
            }
            i += 1
        }
        out.append(Array(para[start...]))
        return out
    }

    static let sentenceEnds: Set<Unicode.Scalar> = [".", "!", "?", "؟", "。"]

    /// `s[from:].rfind(c, 0, length)`: the last position of `c` in the `length` characters from `from`, counted from
    /// `from`, or -1.
    static func rfind(_ c: Unicode.Scalar, in s: [Unicode.Scalar], from: Int, length: Int) -> Int {
        var i = min(from + length, s.count) - 1
        while i >= from {
            if s[i] == c { return i - from }
            i -= 1
        }
        return -1
    }

    /// Python's `str.isspace` for one character.
    static func isSpace(_ c: Unicode.Scalar) -> Bool {
        c.properties.isWhitespace || (0x1C...0x1F).contains(c.value)
    }

    static func strip(_ s: [Unicode.Scalar]) -> [Unicode.Scalar] {
        guard let first = s.firstIndex(where: { !isSpace($0) }), let last = s.lastIndex(where: { !isSpace($0) }) else { return [] }
        return Array(s[first...last])
    }

    static func string(_ s: [Unicode.Scalar]) -> String {
        var v = String.UnicodeScalarView()
        v.append(contentsOf: s)
        return String(v)
    }
}
