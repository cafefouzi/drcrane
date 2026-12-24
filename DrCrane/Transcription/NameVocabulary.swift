import Foundation

/// Teaches the recognizer the user's name. Spelling is passed to the analyzer as contextual
/// strings; because it can't take pronunciations, common mishearings of the sounds
/// ("Foe-zee", "Who-Say-Knee") are also corrected after the fact.
enum NameVocabulary {
    static let terms = ["Fouzi", "Husaini", "Fouzi Husaini"]

    private static let corrections: [(pattern: String, replacement: String)] = [
        (#"\b(?:fouzy|fozzie|fozi|fauzi|fawzi|fawzy|foozy|foozie|fowzi|foe\s?zee|fo\s?zee)\b"#, "Fouzi"),
        (#"\b(?:hussaini|husseini|hussani|husayni|hosseini|hussayni|hu\s?sani|who\s?say\s?knee|who\s?sainy|who\s?sane\s?e)\b"#, "Husaini"),
    ]

    static func correct(_ text: String) -> String {
        corrections.reduce(text) { result, rule in
            result.replacingOccurrences(of: rule.pattern, with: rule.replacement,
                                        options: [.regularExpression, .caseInsensitive])
        }
    }
}
