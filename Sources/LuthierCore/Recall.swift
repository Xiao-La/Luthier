import Foundation

/// A sentence from a book with a word you are learning left out.
public struct Recall: Identifiable, Hashable, Sendable {
    public var term: Term
    /// The word as it stands in the sentence.
    public var text: String
    public var sentence: String
    /// Where it stands, which may be more than once.
    public var gaps: [NSRange]
    public var id: String { term.key }
}

extension Store {
    /// Words you are learning that occur in a chapter, those saved last before others, in the order of the text.
    public func recalls(in section: Section, tokens: [Token], limit: Int = 8) -> [Recall] {
        var found: [String: (term: Term, places: [Int])] = [:]
        for t in tokens {
            guard let term = term(for: t.key), term.status.isLearning else { continue }
            found[baseForm(of: t.key) ?? t.key, default: (term, [])].places.append(t.range.location)
        }
        let text = section.text as NSString
        var out: [(place: Int, recall: Recall)] = []
        for (_, word) in found.sorted(by: { ($1.value.term.created, $0.key) < ($0.value.term.created, $1.key) }) where out.count < limit {
            // Headings have too little around the word.
            let places = word.places.filter { !text.substring(with: text.paragraphRange(for: NSRange(location: $0, length: 0))).hasPrefix("# ") }
            let sentences = places.prefix(6).map { (place: $0, text: Tokenizer.sentence(around: $0, in: section.text, language: section.language).text) }
            if let s = best(sentences.map(\.text), section.language), let r = recall(word.term, in: sentences[s].text) { out.append((sentences[s].place, r)) }
        }
        return out.sorted { $0.place < $1.place }.map(\.recall)
    }

    /// The same for words from anywhere, with sentences from one book or from all. Words no longer in any book are passed over.
    public func recalls(of terms: some Sequence<Term>, in book: String? = nil, limit: Int = 8) -> [Recall] {
        var out: [Recall] = []
        for term in terms where out.count < limit {
            let sentences = examples(of: term.key, limit: 6, pages: 12, in: book).map(\.sentence).filter { !$0.hasPrefix("# ") }
            if let s = best(sentences, term.language), let r = recall(term, in: sentences[s]) { out.append(r) }
        }
        return out
    }

    /// The first sentence that says enough to recall a word by without being long, or else the first that says enough, or the longest.
    private func best(_ sentences: [String], _ language: Language) -> Int? {
        let lengths = sentences.map { Tokenizer.tokens(in: $0, language: language).count }
        return lengths.firstIndex { (6...35).contains($0) } ?? lengths.firstIndex { $0 >= 6 } ?? lengths.indices.max { lengths[$0] < lengths[$1] }
    }

    private func recall(_ term: Term, in sentence: String) -> Recall? {
        // Pictures among the text.
        let sentence = sentence.replacingOccurrences(of: "\u{FFFC}", with: ""), root = baseForm(of: term.key) ?? term.key
        let gaps = tokens(in: sentence, language: term.language).filter { (baseForm(of: $0.key) ?? $0.key) == root }.map(\.range)
        return gaps.first.map { Recall(term: term, text: (sentence as NSString).substring(with: $0), sentence: sentence, gaps: gaps) }
    }
}
