import Foundation

/// The English–Chinese and English–English dictionary that comes with the app (from ECDICT, MIT). Works offline.
public final class BuiltInDictionary: @unchecked Sendable {
    public struct Entry: Equatable, Sendable, Identifiable {
        public var word = "", phonetic = "", chinese: [String] = [], english: [String] = []
        /// Place in a list of words by frequency; 1 is the most common.
        public var rank: Int?
        public var id: String { word }
    }

    public nonisolated(unsafe) static var shared: BuiltInDictionary?
    private let db: Database
    private let lock = NSLock()

    public init(_ url: URL) throws { db = try Database(path: url.path, readOnly: true) }

    /// The word itself, then the words it is a form of: "went" also gives "go".
    public func lookup(_ term: String) -> [Entry] {
        lock.lock()
        defer { lock.unlock() }
        let key = Tokenizer.key(term)
        guard !key.isEmpty else { return [] }
        var out: [Entry] = []
        for k in [key, key.replacingOccurrences(of: "-", with: " "), key.replacingOccurrences(of: "-", with: "")] where out.isEmpty { if let e = entry(k) { out.append(e) } }
        var bases: [String] = []
        try? db.run("SELECT form.base FROM form JOIN entry ON entry.word=form.base WHERE form.form=? ORDER BY entry.rank IS NULL, entry.rank LIMIT 2", [key]) { bases.append($0.string(0)) }
        if bases.isEmpty, out.isEmpty || out[0].rank == nil, let b = AppleDictionary.baseForms(key).lazy.compactMap({ self.entry($0) }).first(where: { $0.rank != nil || out.isEmpty }) { bases = [Tokenizer.key(b.word)] }
        for b in bases where !out.contains(where: { Tokenizer.key($0.word) == b }) { if let e = entry(b) { out.append(e) } }
        return out
    }

    private func entry(_ key: String) -> Entry? {
        var e: Entry?
        try? db.run("SELECT shown,phonetic,zh,en,rank FROM entry WHERE word=?", [key]) { r in
            e = Entry(word: r.string(0), phonetic: r.string(1), chinese: r.string(2).split(separator: "\n").map(String.init),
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

    /// Rejoins lines the source broke in two, writes the parts of speech one way, and leaves out "imp. & p. p. of Wonder", since the base form is shown as well.
    static func senses(_ text: String) -> [String] {
        var out: [String] = []
        for line in text.split(separator: "\n").map(String.init) {
            let word = line.prefix { $0 != " " }, rest = line.dropFirst(word.count)
            if let part = ["n": "n.", "v": "v.", "a": "a.", "s": "a.", "r": "adv.", "vt": "vt.", "vi": "vi.", "adv": "adv.", "prep": "prep.", "conj": "conj.", "pron": "pron.", "interj": "interj."][word.hasSuffix(".") ? String(word.dropLast()) : ["n", "v", "s", "r"].contains(String(word)) ? String(word) : ""], !rest.isEmpty {
                out.append(part + rest)
            } else if line.contains(#/^(imp\.|p\. ?p\.|p\. ?pr\.|pl\.|pres\.|of )/#) { continue } else if let last = out.last, line.first?.isLowercase == true { out[out.count - 1] = last + " " + line } else { out.append(line) }
        }
        return out
    }
}
