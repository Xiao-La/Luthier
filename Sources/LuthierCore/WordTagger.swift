import Foundation
import NaturalLanguage

/// Makes the system's taggers for word classes, names and base forms.
enum WordTagger {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var asked = Set<NLLanguage>()

    /// On an iPhone the system loads what it knows of a language only once asked what there is. A tagger made before that finds nothing for as long as the app runs.
    static func make(_ scheme: NLTagScheme, for text: String, in language: NLLanguage) -> NLTagger {
        lock.withLock {
            guard asked.insert(language).inserted else { return }
            let there = NLTagger.availableTagSchemes(for: .word, language: language)
            // Fetched by the system in the background, for the next time.
            for s in [NLTagScheme.lexicalClass, .nameType, .lemma] where !there.contains(s) { NLTagger.requestAssets(for: language, tagScheme: s) { _, _ in } }
        }
        let tagger = NLTagger(tagSchemes: [scheme])
        tagger.string = text
        tagger.setLanguage(language, range: text.startIndex..<text.endIndex)
        return tagger
    }
}
