import XCTest
import FasihTextSupport
@testable import FasihText

/// The whole text pipeline (`arabic_pipeline.process`) against the original Python, with
/// each of the add-on's options.
final class PipelineTests: XCTestCase {
    static let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
    static let pipeline = ArabicPipeline(textResources: resources.appendingPathComponent("Text"),
                                         models: resources.appendingPathComponent("Models"))

    /// The goldens are made with ref.py's default diacritizer, Rawi (the add-on's default is
    /// Rawi + Barq since 2.1).
    func run(_ golden: String, diacritize: Bool = true, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi
        change(&o)
        let p = Self.pipeline
        try Golden.check(golden) { p.process($0, diacritize: diacritize, options: o) }
    }

    func testRawi() throws { try run("pipeline_rawi") }
    func testBarq() throws { try run("pipeline_barq") { $0.diacritizer = .barq } }
    func testCharacters() throws { try run("pipeline_chars", diacritize: false) }
    func testCharactersAsWords() throws { try run("pipeline_chars_word") }
    func testFullCase() throws { try run("pipeline_fullcase") { $0.fullCase = true } }
    func testNoWaqf() throws { try run("pipeline_nowaqf") { $0.pausalEnding = false } }
    func testNoEmoji() throws { try run("pipeline_noemoji") { $0.readEmojis = false } }
    func testMixedArabic() throws { try run("pipeline_mixed_arabic") { $0.mixedPriority = .arabic } }
    func testMixedSecondary() throws { try run("pipeline_mixed_secondary") { $0.mixedPriority = .secondary } }

    func testSpeed() throws {
        let p = Self.pipeline
        let o = ArabicPipeline.Options()
        _ = p.process("تهيئة", options: o)
        let text = "أعلنت وزارة الصحة اليوم عن تسجيل 1234 إصابة جديدة بالفيروس، فيما تعافى 567 شخصا خلال الأربع والعشرين ساعة الماضية."
        measure { _ = p.process(text + String(Int.random(in: 0...99)), options: o) }
    }
}

/// A large real-world corpus: the add-ons' own Arabic documentation and translations.
final class PipelineDocsTests: XCTestCase {
    func run(_ golden: String, _ change: (inout ArabicPipeline.Options) -> Void = { _ in }) throws {
        var o = ArabicPipeline.Options()
        o.diacritizer = .rawi
        change(&o)
        let p = PipelineTests.pipeline
        try Golden.check(golden) { p.process($0, options: o) }
    }
    func testDocsRawi() throws { try run("pipeline_docs_rawi") }
    func testDocsBarq() throws { try run("pipeline_docs_barq") { $0.diacritizer = .barq } }
    func testDocsFullCaseArabic() throws { try run("pipeline_docs_fullcase_arabic") { $0.fullCase = true; $0.mixedPriority = .arabic } }
}
