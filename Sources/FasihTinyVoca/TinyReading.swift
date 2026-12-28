public struct TinyReading: Codable, Equatable, Sendable {
    public enum Harakat: String, Codable, CaseIterable, Sendable { case own, both, diacritizer }
    public var dialects = true
    public var harakat = Harakat.own
    public var bilingual = true
    public var liveliness = 100
    public init() {}
    public func fit(_ input: String, given: String, model: TinyModel, pausal: Bool) -> String {
        Arabic.fit(input, given, pausal: pausal, dialect: dialects ? model.dialect : nil, harakat: harakat)
    }
}
