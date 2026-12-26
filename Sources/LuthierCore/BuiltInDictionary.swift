import Foundation

/// The English–Chinese and English–English dictionary that comes with the app (from ECDICT, MIT). Works offline.
public final class BuiltInDictionary: @unchecked Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public var word = "", phonetic = "", chinese: [String] = [], english: [String] = []
        /// "past tense of go", when that is what the word looked up is.
        public var forms: [String] = []
        /// Place in a list of words by frequency; 1 is the most common.
        public var rank: Int?
        public var id: String { word }
        /// The part of speech to show first.
        public var part: String?
        public var layout: EntryLayout { EntryLayout(chinese: chinese, english: english).leading(with: part) }
    }

    public nonisolated(unsafe) static var shared: BuiltInDictionary?
    private let db: Database
    private let lock = NSLock()

    public init(_ url: URL) throws { db = try Database(path: url.path, readOnly: true) }

    /// The word itself and the words it is a form of: "went" gives "go". What fits the part of speech, if known, comes first.
    public func lookup(_ term: String, as part: String? = nil) -> [Entry] { Self.arranged(find(term), part) }

    /// The word this one is a form of, if any.
    public func base(of term: String) -> String? { let key = Tokenizer.key(term); return find(term).first { Tokenizer.key($0.word) != key }?.word }

    /// How the word itself is said, not the one it is a form of.
    public func phonetic(of term: String) -> String? { let key = Tokenizer.key(term); return find(term).first { Tokenizer.key($0.word) == key }?.phonetic }

    /// What to search pictures for. A thing is found by its name, but "peep" gives charts of breathing machines until it is "peep look furtively".
    public func pictureWords(for term: String, as part: String?) -> String? {
        guard let part, ["verb", "adjective", "adverb"].contains(part) else { return nil }
        for e in lookup(term, as: part) {
            guard let meaning = e.layout.groups.first(where: { $0.part == part })?.english.first(where: { !$0.isDated && $0.field.isEmpty })?.text else { continue }
            let words = meaning.prefix { !",;(:".contains($0) }.split(separator: " ")
            if (1...7).contains(words.count) { return ([e.word] + words.map(String.init)).joined(separator: " ") }
        }
        return nil
    }

    private func find(_ term: String) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        let key = Tokenizer.key(term)
        guard !key.isEmpty else { return [] }
        var out: [Entry] = []
        for k in [key, key.replacingOccurrences(of: "-", with: " "), key.replacingOccurrences(of: "-", with: "")] where out.isEmpty { if let e = entry(k) { out.append(e) } }
        var bases: [String] = []
        try? db.run("SELECT form.base FROM form JOIN entry ON entry.word=form.base WHERE form.form=? ORDER BY entry.rank IS NULL, entry.rank LIMIT 2", [key]) { bases.append($0.string(0)) }
        if bases.isEmpty, out.isEmpty || out[0].rank == nil, let b = AppleDictionary.baseForms(key).lazy.compactMap({ self.entry($0) }).first(where: { $0.rank != nil || out.isEmpty }) { bases = [Tokenizer.key(b.word)] }
        // "feeling" is from "feel", hardly from "felt" the cloth.
        if bases.count == 2, let a = entry(bases[0])?.rank, entry(bases[1])?.rank.map({ $0 > a * 40 }) ?? true { bases.removeLast() }
        for b in bases where !out.contains(where: { Tokenizer.key($0.word) == b }) {
            guard let e = entry(b) else { continue }
            // "went" repeats what stands under "go".
            if !out.isEmpty, !Set(out[0].english).isDisjoint(with: e.english) { out[0].english = [] }
            out.append(e)
        }
        return out
    }

    /// Puts what a reader most likely means first.
    private static func arranged(_ found: [Entry], _ part: String?) -> [Entry] {
        var out = found
        guard let own = out.first else { return out }
        let forms = own.layout.forms
        // "fell" is nearly always the past of "fall", and only rarely a word of its own.
        if out.count > 1, forms.contains(where: { $0.contains("past") || $0.contains("third") }), part == nil || part == "verb", let base = out[1].rank, part == "verb" || base * 2 < own.rank ?? .max { out.remove(at: 0); out.append(own) }
        // Nothing left to say about "went" itself.
        if out.count > 1 { out.removeAll { e in e.word == own.word && e.layout.groups.isEmpty && e.layout.fields.isEmpty } }
        // Stands with the word it is a form of, not with "wound" in the arm.
        let base = out.firstIndex { e in forms.contains { $0.hasSuffix(" of " + e.word) } }
        out[base ?? 0].forms = forms
        for i in out.indices { out[i].part = part ?? (i == 0 && forms.first.map { !$0.hasPrefix("plural") && !$0.hasPrefix("comp") && !$0.hasPrefix("super") } == true ? "verb" : nil) }
        return out
    }

    private func entry(_ key: String) -> Entry? {
        var e: Entry?
        try? db.run("SELECT shown,phonetic,zh,en,rank FROM entry WHERE word=?", [key]) { r in
            e = Entry(word: r.string(0), phonetic: EntryLayout.saidInTwoWays[key] ?? EntryLayout.phonetic(r.string(1)), chinese: r.string(2).split(separator: "\n").map(String.init),
                      english: Self.senses(r.string(3)), rank: r.isNull(4) ? nil : r.int(4))
        }
        return e
    }

    /// The most common words with all their forms, for telling the app what you already know.
    public func common(_ count: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        var out: [String] = []
        try? db.run("""
            WITH top AS (SELECT word FROM entry WHERE rank IS NOT NULL AND word NOT LIKE '% %' ORDER BY rank LIMIT ?)
            SELECT word FROM top UNION SELECT form FROM form WHERE base IN top AND form NOT LIKE '% %'
            """, [count]) { out.append($0.string(0)) }
        // Forms the frequency lists leave out. Contractions are kept under the part before the apostrophe.
        return out + ["am", "is", "are", "was", "were", "been", "being", "has", "had", "having", "does", "did", "done", "me", "him", "her", "us", "them", "an", "these", "those",
                      "don", "doesn", "didn", "isn", "aren", "wasn", "weren", "hasn", "haven", "hadn", "won", "wouldn", "couldn", "shouldn", "mustn", "needn", "ain", "shan", "mightn", "o'clock"]
    }

    /// Rejoins lines the source broke in two and writes the parts of speech one way.
    static func senses(_ text: String) -> [String] {
        let parts = ["n": "n.", "v": "v.", "a": "a.", "adj": "a.", "s": "a.", "r": "adv.", "vt": "vt.", "vi": "vi.", "adv": "adv.", "prep": "prep.", "conj": "conj.", "pron": "pron.", "interj": "interj.", "interrog": "adv."]
        var out: [String] = [], skipping = false
        for line in text.split(separator: "\n").map(String.init) {
            var line = line
            if let m = line.prefixMatch(of: #/imp\., p\. p\., or auxi /#) { line = "v. " + line[m.range.upperBound...] }
            // "n.", "v. t.", "pron., a., & adv."; or a bare "n", "v", "s", "r" in newer entries.
            if let m = line.prefixMatch(of: #/(?:(?<part>[a-z]+)\.(?:[,;]?\s*(?:&|and|or)?\s*(?:[a-z]{1,8}\.|auxiliary\.))*|(?<bare>[nvsr]))\s+/#), let part = parts[String(m.part ?? m.bare ?? "")] {
                skipping = false
                out.append(part + " " + line[m.range.upperBound...])
            } else if line.contains(#/^(imp\.|p\. ?p\.|p\. ?pr\.|pl\.|pres\.|obj\.|superl\.|of )/#) { skipping = true } else if skipping { continue }
            else if let last = out.last, last.contains(#/^[a-z]+\. /#) { out[out.count - 1] = last + " " + line } else { out.append(line) }
        }
        return out
    }
}
