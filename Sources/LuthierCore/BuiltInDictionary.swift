import Foundation

/// The English–Chinese and English–English dictionary that comes with the app (from open-learner-dict, CC BY-SA, and ECDICT, MIT). Works offline.
public final class BuiltInDictionary: @unchecked Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public var word = "", phonetic = "", chinese: [String] = [], english: [String] = []
        /// Its meanings one by one, as `EntryLayout` reads them. Rare words have none; `chinese` and `english` then say all there is.
        var senses = ""
        /// "past tense of go", when that is what the word looked up is.
        public var forms: [String] = []
        /// Place in a list of words by frequency; 1 is the most common.
        public var rank: Int?
        public var id: String { word }
        /// Whether it is explained in English under this very form, as "glasses" is.
        var isListed = false
        /// The part of speech to show first.
        public var part: String?
        public var layout: EntryLayout { EntryLayout(senses: senses, explains: true, chinese: chinese, english: english).leading(with: part) }
        /// All of it in a few lines, for a card.
        public func summary(inChinese: Bool) -> String {
            let l = layout
            let lines = l.groups.flatMap { g in inChinese ? g.chinese.map { ($0.label.isEmpty ? g.short : $0.label) + " " + $0.words.joined(separator: "，") } : g.english.filter { !$0.isExtra }.map { g.short + " " + $0.text } }
            return lines.isEmpty && inChinese ? summary(inChinese: false) : lines.prefix(8).joined(separator: "\n")
        }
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

    /// What to search pictures for: the meaning that fits first, then the others.
    /// A name alone is not enough, as "grunt" gives soldiers from a game; its explanation alone gives diagrams. Results of both are mixed.
    public func pictureSearches(for term: String, as part: String?) -> [PictureSearch] {
        guard let e = lookup(term, as: part).first else { return [] }
        var out: [PictureSearch] = []
        for g in e.layout.groups {
            for m in g.english where !m.isDated {
                let whole = m.text.replacing(#/^\([^)]*\)\s*/#, with: "").prefix { !";(:".contains($0) }, start = whole.prefix { $0 != "," }
                // A comma may stand between two adjectives, as in "a grunting, low, animal-like noise".
                var words = (start.split(separator: " ").count > 3 || !whole.contains(",") ? String(start) : whole.replacingOccurrences(of: ",", with: "")).split(separator: " ").drop { ["a", "an", "the", "to"].contains($0.lowercased()) }.map(String.init)
                if words.count > 8 {
                    words = Array(words.prefix(8))
                    // Not cut off after "used for".
                    while words.count > 1, ["a", "an", "the", "of", "or", "and", "in", "on", "at", "to", "for", "with", "by", "from", "as", "that", "which", "used", "is", "are", "especially"].contains(words.last!) { words.removeLast() }
                }
                let gloss = words.joined(separator: " ")
                guard !gloss.isEmpty, !out.contains(where: { $0.label == gloss }) else { continue }
                var searches = [e.word + " " + gloss]
                // Only the first meaning is likely to be what the word alone finds.
                if out.isEmpty {
                    switch g.part {
                    case "verb": if let doing = doing(e.word) { searches.insert("person " + doing, at: 0) }
                    // Alone, these find names: "furious" gives films, "tawny" an actress.
                    case "adjective", "adverb": break
                    default: searches.insert(e.word, at: 0)
                    }
                }
                out.append(PictureSearch(label: gloss, words: searches))
                if out.count == 8 { return out }
            }
        }
        return out.isEmpty ? [PictureSearch(label: e.word, words: [e.word])] : out
    }

    /// "peeping" for "peep"
    private func doing(_ word: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        var out: String?
        try? db.run("SELECT form FROM form WHERE base=? AND form LIKE '%ing' LIMIT 1", [Tokenizer.key(word)]) { out = $0.string(0) }
        return out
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
            if let first = out.first?.english.first, !e.english.contains(first) { out[0].isListed = true }
            if !out.isEmpty, !Set(out[0].english).isDisjoint(with: e.english) { out[0].english = [] }
            out.append(e)
        }
        return out
    }

    /// Puts what a reader most likely means first.
    private static func arranged(_ found: [Entry], _ part: String?) -> [Entry] {
        var out = found
        guard let own = out.first else { return out }
        var forms = own.layout.forms
        // "fell" is nearly always the past of "fall", and only rarely a word of its own.
        if out.count > 1, forms.contains(where: { $0.contains("past") || $0.contains("third") }), part == nil || part == "verb", let base = out[1].rank, part == "verb" || base * 2 < own.rank ?? .max { out.remove(at: 0); out.append(own) }
        // "twitched" has an entry that says the same as "twitch", only shorter and without the English.
        if out.count == 2, let i = out.firstIndex(where: { $0.word == own.word }) {
            let l = own.layout, base = out[1 - i], known = Set(base.layout.groups.flatMap(\.chinese).flatMap(\.words)), verb = own.word.hasSuffix("ed") || own.word.hasSuffix("ing")
            if own.rank == nil, !own.isListed, verb || !forms.isEmpty || !l.groups.isEmpty && l.groups.flatMap(\.chinese).flatMap(\.words).allSatisfy(known.contains) {
                out.remove(at: i)
                if forms.isEmpty { forms = ["form of " + base.word] }
            } else if own.word.hasSuffix("s"), own.rank ?? .max > (base.rank ?? .max / 4) * 3, !["glasses", "spectacles", "goods", "customs", "manners"].contains(own.word) {
                // "wings" are first of all those of a bird.
                out = [base, own]
            }
        } else if out.count > 2, own.rank == nil, out[0].word == own.word {
            // "leaves" on a tree, unless someone leaves.
            func words(_ e: Entry) -> Set<String> { Set(e.layout.groups.flatMap(\.chinese).flatMap(\.words)) }
            let mine = words(own), near = out.dropFirst().filter { !words($0).isDisjoint(with: mine) }, far = out.dropFirst().filter { words($0).isDisjoint(with: mine) }
            out = part == "verb" ? far + near + [own] : [own] + near + far
        }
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
        try? db.run("SELECT shown,phonetic,zh,en,rank,senses FROM entry WHERE word=?", [key]) { r in
            e = Entry(word: r.string(0), phonetic: EntryLayout.saidInTwoWays[key] ?? (r.string(5).isEmpty ? EntryLayout.phonetic(r.string(1)) : r.string(1)), chinese: r.string(2).split(separator: "\n").map(String.init),
                      english: Self.senses(r.string(3)), senses: r.string(5), rank: r.isNull(4) ? nil : r.int(4))
            e?.isListed = !r.string(5).isEmpty
        }
        return e
    }

    /// Forms to be learned together with their base form: "wands" with "wand", "whispered" with "whisper".
    /// Left out are those that are, going by how common they are, words of their own ("evening", "ground"), and those of two words ("leaves").
    public func forms() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        var out: [String: String] = [:]
        try? db.run("""
            SELECT form.form, max(form.base) FROM form JOIN entry b ON b.word=form.base LEFT JOIN entry e ON e.word=form.form GROUP BY form.form
            HAVING count(*)=1 AND (e.rank IS NULL OR e.rank>=5000 AND e.rank>=3*b.rank OR e.rank>=2400 AND e.rank>=8*b.rank)
            """) { out[$0.string(0)] = $0.string(1) }
        return out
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
