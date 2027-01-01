import Foundation
import Observation

/// The library: books, their text, and the words you know. All of it lives in one SQLite file.
@MainActor @Observable
public final class Store {
    public private(set) var books: [Book] = []
    public private(set) var terms: [String: Term] = [:]
    /// Changes whenever any word does, so views know when to redraw highlights.
    public private(set) var termsVersion = 0
    private struct Phrase { let key: String, words: [String] }
    /// Phrases by first word, longest first.
    @ObservationIgnored private var phrases: [String: [Phrase]] = [:]
    /// Words of languages without spaces, by language and first letter, longest first.
    @ObservationIgnored private var unspaced: [String: [Character: [String]]] = [:]
    @ObservationIgnored var bookWords: [String: [(word: String, count: Int, name: Bool)]] = [:] {
        didSet { for id in oldValue.keys where bookWords[id] == nil { uses[id] = nil; allUses = nil } }
    }
    /// Changes with every bookmark or highlight.
    public internal(set) var marksVersion = 0
    @ObservationIgnored var coverageCache: [String: (version: Int, value: Coverage)] = [:]
    @ObservationIgnored let db: Database

    public nonisolated static var defaultFolder: URL {
        if let path = ProcessInfo.processInfo.environment["LUTHIER_DATA"] { return URL(fileURLWithPath: path) }
        return URL.applicationSupportDirectory.appending(path: "Luthier")
    }

    public init(folder: URL = Store.defaultFolder) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let existed = FileManager.default.fileExists(atPath: folder.appending(path: "library.db").path)
        db = try Database(path: folder.appending(path: "library.db").path)
        if existed { Self.backUp(db, in: folder) }
        try db.run("PRAGMA journal_mode=WAL")
        for sql in [
            """
            CREATE TABLE IF NOT EXISTS book(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, source TEXT NOT NULL,
              added REAL NOT NULL, page INTEGER NOT NULL, pages INTEGER NOT NULL, words INTEGER NOT NULL, read_at REAL,
              finished INTEGER NOT NULL, archived INTEGER NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)
            """,
            "CREATE TABLE IF NOT EXISTS page(book TEXT NOT NULL, n INTEGER NOT NULL, text TEXT NOT NULL, read_at REAL, PRIMARY KEY(book, n))",
            "CREATE TABLE IF NOT EXISTS chapter(book TEXT NOT NULL, page INTEGER NOT NULL, title TEXT NOT NULL, PRIMARY KEY(book, page))",
            "CREATE TABLE IF NOT EXISTS book_word(book TEXT NOT NULL, word TEXT NOT NULL, n INTEGER NOT NULL, PRIMARY KEY(book, word)) WITHOUT ROWID",
            """
            CREATE TABLE IF NOT EXISTS term(key TEXT PRIMARY KEY, text TEXT NOT NULL, status INTEGER NOT NULL, translation TEXT NOT NULL,
              parent TEXT NOT NULL, tags TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)
            """,
            "CREATE TABLE IF NOT EXISTS image(book TEXT NOT NULL, name TEXT NOT NULL, data BLOB NOT NULL, PRIMARY KEY(book, name))",
            """
            CREATE TABLE IF NOT EXISTS mark(id TEXT PRIMARY KEY, book TEXT NOT NULL, page INTEGER NOT NULL, offset INTEGER NOT NULL, length INTEGER NOT NULL,
              text TEXT NOT NULL, note TEXT NOT NULL, created REAL NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)
            """,
            "CREATE TABLE IF NOT EXISTS term_image(key TEXT PRIMARY KEY, data BLOB NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)",
            "CREATE TABLE IF NOT EXISTS reading(day TEXT NOT NULL, book TEXT NOT NULL, seconds REAL NOT NULL, words INTEGER NOT NULL, PRIMARY KEY(day, book))",
            // What other devices have read, kept apart so that it is never counted twice.
            "CREATE TABLE IF NOT EXISTS reading_elsewhere(device TEXT NOT NULL, day TEXT NOT NULL, book TEXT NOT NULL, seconds REAL NOT NULL, words INTEGER NOT NULL, PRIMARY KEY(device, day, book))",
            "CREATE TABLE IF NOT EXISTS setting(key TEXT PRIMARY KEY, value TEXT NOT NULL)",
            // The settings devices share, as they were when last looked at. One that was removed has no value.
            "CREATE TABLE IF NOT EXISTS shared_setting(key TEXT PRIMARY KEY, value TEXT, updated REAL NOT NULL)",
        ] { try db.run(sql) }
        var version = 0
        try db.run("PRAGMA user_version") { version = $0.int(0) }
        if version < 2 {
            var columns = Set<String>()
            for table in ["book", "page", "book_word"] { try db.run("PRAGMA table_info(\(table))") { columns.insert(table + "." + $0.string(1)) } }
            try db.transaction {
                if !columns.contains("book.offset") { try db.run("ALTER TABLE book ADD COLUMN offset INTEGER NOT NULL DEFAULT 0") }
                if !columns.contains("page.spans") { try db.run("ALTER TABLE page ADD COLUMN spans TEXT NOT NULL DEFAULT ''") }
                if !columns.contains("book_word.name") { try db.run("ALTER TABLE book_word ADD COLUMN name INTEGER NOT NULL DEFAULT 0") }
                try findNames()
                try db.run("PRAGMA user_version=2")
            }
        }
        if version < 3 {
            var columns = Set<String>()
            try db.run("PRAGMA table_info(book)") { columns.insert($0.string(1)) }
            try db.transaction {
                if !columns.contains("language") { try db.run("ALTER TABLE book ADD COLUMN language TEXT NOT NULL DEFAULT 'en'") }
                try db.run("PRAGMA user_version=3")
            }
        }
        if version < 4 {
            var columns = Set<String>()
            for table in ["book", "term_image"] { try db.run("PRAGMA table_info(\(table))") { columns.insert(table + "." + $0.string(1)) } }
            try db.transaction {
                // When the place in the book last changed. Opening a book is not moving in it, so it must not outdo another device.
                if !columns.contains("book.moved") {
                    try db.run("ALTER TABLE book ADD COLUMN moved REAL NOT NULL DEFAULT 0")
                    try db.run("UPDATE book SET moved=COALESCE(read_at, added)")
                }
                if !columns.contains("term_image.hash") { try db.run("ALTER TABLE term_image ADD COLUMN hash TEXT NOT NULL DEFAULT ''") }
                try db.run("PRAGMA user_version=4")
            }
        }
        try load()
    }

    /// For books added before names were told apart.
    private func findNames() throws {
        var pages: [String: [String]] = [:]
        try db.run("SELECT book,text FROM page ORDER BY book,n") { pages[$0.string(0), default: []].append($0.string(1)) }
        for (book, text) in pages { try db.runMany("UPDATE book_word SET name=1 WHERE book=? AND word=?", Names.find(in: text).map { [book, $0] }) }
    }

    func load() throws {
        var books: [Book] = [], terms: [String: Term] = [:]
        try db.run("SELECT id,title,author,source,added,page,pages,words,read_at,finished,archived,updated,offset,language,moved FROM book WHERE deleted=0") { r in
            var b = Book(title: r.string(1))
            b.id = r.string(0); b.author = r.string(2); b.source = r.string(3); b.added = r.date(4) ?? .now
            b.page = r.int(5); b.pageCount = r.int(6); b.wordCount = r.int(7); b.lastRead = r.date(8)
            b.finished = r.int(9) == 1; b.archived = r.int(10) == 1; b.updated = r.date(11) ?? .now; b.offset = r.int(12); b.language = Language(r.string(13)); b.moved = r.date(14) ?? .now
            books.append(b)
        }
        try db.run("SELECT text,status,translation,parent,tags,created,updated,key FROM term WHERE deleted=0") { r in
            var t = Term(text: r.string(0), status: Status(rawValue: r.int(1)) ?? .new)
            t.key = r.string(7); t.translation = r.string(2); t.parent = r.string(3)
            t.tags = r.string(4).split(separator: "\n").map(String.init)
            t.created = r.date(5) ?? .now; t.updated = r.date(6) ?? .now
            terms[t.key] = t
        }
        var pictured = Set<String>()
        try db.run("SELECT key FROM term_image WHERE deleted=0") { pictured.insert($0.string(0)) }
        self.pictured = pictured
        self.books = books
        self.terms = terms
        phrases = [:]; unspaced = [:]; phrasesVersion += 1
        for key in terms.keys { index(phrase: key) }
        stored = [:]
        gather()
        termsVersion += 1
    }

    // MARK: Words

    /// What is known about a word on the page; nil means it is new to you.
    public func term(for key: String) -> Term? {
        if let t = terms[key] { return t }
        // "couldn't" counts as "couldn", the way it was learned in Lute.
        if let i = key.firstIndex(of: "'"), let t = terms[String(key[..<i])] { return t }
        let root = root(of: key)
        if root != key, let t = terms[root], t.status != .ignored { return t }
        return families[root].flatMap(newest)
    }

    // MARK: One word in several forms

    /// "wands" → "wand": forms that aren't words of their own, from the dictionary.
    @ObservationIgnored public var forms: [String: String] = [:] { didSet { gather(); termsVersion += 1 } }
    /// The saved forms of a word, by its base form. They are learned as one: the status given last counts for all of them.
    /// A word marked as ignored stands alone, as "wood" the name says nothing about "woods".
    @ObservationIgnored private var families: [String: [String]] = [:]
    /// What the database says for words that show the status of another form.
    @ObservationIgnored private var stored: [String: Status] = [:]

    /// The base form filled in, or else the one the dictionary knows. A word that is its own base form is kept apart.
    private func base(of key: String) -> String? {
        guard let t = terms[key], !t.parent.isEmpty else { return forms[key] }
        let parent = Tokenizer.key(t.parent, language: t.language)
        return parent == key ? nil : parent
    }

    private func root(of key: String) -> String {
        var path = [key]
        while let next = base(of: path[path.count - 1]) {
            // Two words may name each other.
            if let i = path.firstIndex(of: next) { return path[i...].min()! }
            path.append(next)
        }
        return path[path.count - 1]
    }

    private func newest(_ keys: [String]) -> Term? {
        keys.compactMap { terms[$0] }.filter { $0.status != .ignored }.max { ($0.updated, $0.key) < ($1.updated, $1.key) }
    }

    private func gather() {
        for (key, status) in stored { terms[key]?.status = status }
        stored = [:]; families = [:]; uses = [:]; allUses = nil
        for key in terms.keys { families[root(of: key), default: []].append(key) }
        for (root, keys) in families where keys.count > 1 { share(root) }
    }

    private func share(_ root: String) {
        guard let keys = families[root], keys.count > 1, let status = newest(keys)?.status else { return }
        for key in keys {
            guard let old = terms[key]?.status, old != .ignored, old != status else { continue }
            if stored[key] == nil { stored[key] = old } else if stored[key] == status { stored[key] = nil }
            terms[key]!.status = status
        }
    }

    /// The word this one is learned as a form of, if any.
    public func baseForm(of key: String) -> String? { let root = root(of: key); return root == key ? nil : root }

    /// Other forms learned together with a word, the base form first.
    public func otherForms(of key: String) -> [String] {
        _ = termsVersion
        if terms[key]?.status == .ignored { return [] }
        let root = root(of: key), saved = (families[root] ?? []).filter { terms[$0]?.status != .ignored }.sorted()
        return ((terms[root]?.status == .ignored ? [] : [root]) + saved.filter { $0 != root }).filter { $0 != key }.map { terms[$0]?.text ?? Language.word(ofKey: $0) }
    }

    /// A word as it is saved, or ready to be. What is known of its other forms holds for it too.
    public func draft(_ key: String, text: String, language: Language) -> Term {
        terms[key] ?? Term(text: text, status: term(for: key)?.status ?? .new, language: language)
    }

    // MARK: How often a word occurs

    /// All forms of a word taken together. `key` is the base form if it occurs itself, or else the most frequent form.
    struct Use { var key: String, count = 0, top = 0, isName = true }
    /// By base form, for each book and for all of them. They last until words are grouped differently.
    @ObservationIgnored private var uses: [String: [String: Use]] = [:]
    @ObservationIgnored private var allUses: (books: [String], value: [String: Use])?

    private func uses(in book: String) -> [String: Use] {
        if let u = uses[book] { return u }
        var out: [String: Use] = [:]
        for (word, n, name) in words(of: book) {
            // The boy Piers isn't a pier.
            let root = name ? word : root(of: word)
            var u = out[root] ?? Use(key: word)
            u.count += n
            if !name { u.isName = false }
            if word == root { u.key = word; u.top = .max } else if n > u.top { u.key = word; u.top = n }
            out[root] = u
        }
        uses[book] = out
        return out
    }

    private func usesInAllBooks() -> [String: Use] {
        let ids = books.map(\.id)
        if let a = allUses, a.books == ids { return a.value }
        var out: [String: Use] = [:]
        for id in ids {
            out.merge(uses(in: id)) { a, b in var u = a.top >= b.top ? a : b; u.count = a.count + b.count; u.isName = a.isName && b.isName; return u }
        }
        allUses = (ids, out)
        return out
    }

    /// How often a word occurs in a book, or in all of them, in any of its forms. Phrases aren't counted.
    public func occurrences(of key: String, in book: String? = nil) -> Int {
        _ = termsVersion
        let root = root(of: key)
        func count(_ id: String) -> Int { let u = uses(in: id); return (u[key] ?? u[root])?.count ?? 0 }
        if let book { return count(book) }
        return books.reduce(0) { $0 + ($1.language.code == Language(ofKey: key).code ? count($1.id) : 0) }
    }

    public struct WordRow: Identifiable, Hashable, Sendable {
        public var term: Term, count: Int
        /// Nothing is saved about it yet.
        public var isNew: Bool
        public var id: String { term.key }
        /// New words come before the others.
        public var rank: Int { isNew ? 0 : term.status.rawValue }
    }

    /// The words that were saved, and on request those that are new. In one book, the forms of a word share a row.
    public func wordRows(in book: String?, new: Bool) -> [WordRow] {
        let uses = book.map { self.uses(in: $0) } ?? usesInAllBooks()
        var out: [WordRow] = []
        if book == nil { out = terms.values.map { WordRow(term: $0, count: (uses[$0.key] ?? uses[root(of: $0.key)])?.count ?? 0, isNew: false) } }
        for (root, use) in uses {
            if let saved = families[root] {
                guard book != nil else { continue }
                let term = terms[root] ?? saved.compactMap { terms[$0] }.filter { !$0.translation.isEmpty }.max { $0.updated < $1.updated } ?? newest(saved) ?? terms[saved[0]]!
                out.append(WordRow(term: term, count: use.count, isNew: false))
            } else if let name = terms[root] {
                if book != nil { out.append(WordRow(term: name, count: use.count, isNew: false)) }
            } else if new, !use.isName, term(for: use.key) == nil, case let word = Language.word(ofKey: use.key), word.count > 1 || !word.allSatisfy(\.isASCII) {
                // The "o" of "o'clock" is no word to learn.
                out.append(WordRow(term: Term(text: Language.word(ofKey: use.key), status: .new, language: Language(ofKey: use.key)), count: use.count, isNew: true))
            }
        }
        return out
    }

    /// Every saved form of a word.
    public func savedForms(of key: String) -> [String] { families[root(of: key)] ?? [] }

    // MARK: Pictures for words

    /// Words that have a picture.
    public private(set) var pictured: Set<String> = []

    public func picture(for key: String) -> Data? {
        guard pictured.contains(key) else { return nil }
        var data: Data?
        try? db.run("SELECT data FROM term_image WHERE key=? AND deleted=0", [key]) { data = $0.data(0) }
        return data
    }

    /// Attaches a picture to a word, or removes it. The word is saved too if it wasn't yet.
    public func setPicture(_ data: Data?, for term: Term) throws {
        try db.run("INSERT OR REPLACE INTO term_image(key,data,updated,deleted,hash) VALUES(?,?,?,?,?)", [term.key, data ?? Data([0]), Date.now, data == nil, data.map(SyncFolder.hash) ?? ""])
        if data == nil { pictured.remove(term.key) } else { pictured.insert(term.key) }
        if data != nil, terms[term.key] == nil { try save(term) } else { termsVersion += 1 }
    }

    /// A word's own translation, or that of another of its forms.
    public func meaning(of term: Term) -> String {
        if !term.translation.isEmpty { return term.translation }
        return relatives(of: term).lazy.compactMap { self.terms[$0]?.translation }.first { !$0.isEmpty } ?? ""
    }

    /// The key whose picture to show: the word's own, or that of another of its forms.
    public func pictureKey(for term: Term) -> String? { ([term.key] + relatives(of: term)).first(where: pictured.contains) }

    private func relatives(of term: Term) -> [String] {
        let root = root(of: term.key), parent = term.parent.isEmpty ? root : Tokenizer.key(term.parent, language: term.language)
        return [parent, root] + (families[root] ?? []).sorted()
    }

    // MARK: Backups

    /// Copies the library once a day before anything is changed, keeping the last five.
    private static func backUp(_ db: Database, in folder: URL) {
        let backups = folder.appending(path: "Backups"), files = FileManager.default
        let today = backups.appending(path: "library \(dayFormat.string(from: .now)).db")
        guard !files.fileExists(atPath: today.path) else { return }
        try? files.createDirectory(at: backups, withIntermediateDirectories: true)
        guard (try? db.run("VACUUM INTO ?", [today.path])) != nil else { return }
        let old = ((try? files.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)) ?? []).filter { $0.lastPathComponent.hasPrefix("library ") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.dropLast(5)
        for file in old { try? files.removeItem(at: file) }
    }

    /// Marks words as known unless something is already noted about them. Returns how many were new.
    @discardableResult
    public func addKnown(_ words: some Sequence<String>, language: Language = .english) throws -> Int {
        let texts = Dictionary(words.map { (Tokenizer.key($0, language: language), $0) }, uniquingKeysWith: { a, _ in a }), new = Set(texts.keys).subtracting(terms.keys)
        // A guess at what someone knows. Dated long ago, it never replaces what they noted themselves on another device.
        var removed = Set<String>()
        try db.run("SELECT key FROM term WHERE deleted=1") { removed.insert($0.string(0)) }
        try save(new.filter(removed.contains).map { Term(text: texts[$0]!, status: .known, language: language) })
        try save(new.subtracting(removed).map { Term(text: texts[$0]!, status: .known, language: language) }, at: Date(timeIntervalSince1970: 1))
        return new.count
    }

    /// The words of all books in a language, by key, without names.
    public func words(in language: Language) -> [String] {
        var out: [String] = []
        try? db.run("SELECT DISTINCT word FROM book_word WHERE name=0 AND word LIKE ?", [language.prefix + "%"]) { out.append($0.string(0)) }
        return out
    }

    public func save(_ term: Term) throws { try save([term]) }

    public func save(_ changed: [Term]) throws { try save(changed, at: .now) }

    private func save(_ changed: [Term], at now: Date) throws {
        guard !changed.isEmpty else { return }
        var rows = changed.map { t in
            var t = t
            let old = terms[t.key]
            t.updated = now
            // Given a base form, a word goes on from what is known of that one.
            if !t.parent.isEmpty, t.parent != old?.parent, t.status == old?.status ?? t.status, t.status != .ignored {
                let parent = Tokenizer.key(t.parent, language: t.language)
                if parent != t.key, let known = newest((families[root(of: parent)] ?? []).filter { $0 != t.key }) { t.status = known.status }
            }
            return t
        }
        rows += settled(without: rows.filter { $0.status == .ignored }.map(\.key), except: Set(rows.map(\.key)), at: now)
        try db.transaction { try write(rows) }
        var regroup = false
        for t in rows {
            let old = terms[t.key]
            if old == nil { index(phrase: t.key) }
            stored[t.key] = nil
            terms[t.key] = t
            if old?.parent ?? "" != t.parent { regroup = true } else if old == nil { families[root(of: t.key), default: []].append(t.key) }
        }
        if regroup { gather() } else { for root in Set(rows.map { root(of: $0.key) }) { share(root) } }
        termsVersion += 1
    }

    /// When a form is no longer there to share its status, the others keep what they show.
    private func settled(without keys: [String], except: Set<String>, at now: Date) -> [Term] {
        guard !stored.isEmpty else { return [] }
        return Set(keys.map(root)).flatMap { families[$0] ?? [] }.filter { stored[$0] != nil && !except.contains($0) }.map { var t = terms[$0]!; t.updated = now; return t }
    }

    public func delete(terms keys: [String]) throws {
        let kept = settled(without: keys, except: Set(keys), at: .now)
        try db.transaction {
            try write(kept)
            try db.runMany("UPDATE term SET deleted=1, updated=? WHERE key=?", keys.map { [Date.now, $0] })
        }
        for t in kept { terms[t.key] = t; stored[t.key] = nil }
        for key in keys {
            stored[key] = nil
            terms[key] = nil
            unindex(phrase: key)
        }
        gather()
        termsVersion += 1
    }

    func write(_ rows: [Term]) throws {
        try db.runMany(
            "INSERT OR REPLACE INTO term(key,text,status,translation,parent,tags,created,updated,deleted) VALUES(?,?,?,?,?,?,?,?,0)",
            rows.map { [$0.key, $0.text, $0.status.rawValue, $0.translation, $0.parent, $0.tags.joined(separator: "\n"), $0.created, $0.updated] })
    }

    /// Changes when a phrase is added or removed, which changes how text is split into words.
    @ObservationIgnored public private(set) var phrasesVersion = 0
    /// Anything the splitting into words wouldn't find by itself: "broad daylight", "well-known".
    private func index(phrase key: String) {
        // Most words are single; don't split those.
        guard key.unicodeScalars.contains(where: { !$0.properties.isAlphabetic || $0.value > 0xE00 }) else { return }
        let language = Language(ofKey: key), word = Language.word(ofKey: key)
        if language.isUnspaced {
            guard word.count > 1, let c = word.first else { return }
            phrasesVersion += 1
            unspaced[language.code, default: [:]][c, default: []].append(word)
            unspaced[language.code]![c]!.sort { $0.count > $1.count }
            return
        }
        let words = Tokenizer.tokens(in: word, language: language).map(\.key)
        guard words.count > 1 else { return }
        phrasesVersion += 1
        phrases[words[0], default: []].append(Phrase(key: key, words: words))
        phrases[words[0]]!.sort { $0.words.count > $1.words.count }
    }

    private func unindex(phrase key: String) {
        let language = Language(ofKey: key), word = Language.word(ofKey: key)
        if language.isUnspaced {
            guard let c = word.first, unspaced[language.code]?[c]?.contains(word) == true else { return }
            unspaced[language.code]![c]!.removeAll { $0 == word }
            phrasesVersion += 1
        } else if let first = Tokenizer.tokens(in: word, language: language).first?.key, phrases[first]?.contains(where: { $0.key == key }) == true {
            phrases[first]!.removeAll { $0.key == key }
            phrasesVersion += 1
        }
    }

    /// The words of a page, with saved phrases joined into one.
    public func tokens(in text: String, language: Language = .english) -> [Token] {
        let words = Tokenizer.tokens(in: text, language: language)
        if language.isUnspaced { return joined(words, text, language) }
        guard !phrases.isEmpty else { return words }
        let s = text as NSString
        var out: [Token] = [], i = 0
        while i < words.count {
            let match = phrases[words[i].key]?.first { p in
                guard i + p.words.count <= words.count, zip(p.words, words[i...]).allSatisfy({ $0 == $1.key }) else { return false }
                let gap = NSRange(location: words[i].range.location, length: NSMaxRange(words[i + p.words.count - 1].range) - words[i].range.location)
                return !s.substring(with: gap).contains("\n")
            }
            if let p = match {
                let start = words[i].range.location, end = NSMaxRange(words[i + p.words.count - 1].range)
                out.append(Token(range: NSRange(location: start, length: end - start), key: p.key))
                i += p.words.count
            } else { out.append(words[i]); i += 1 }
        }
        return out
    }

    /// Without spaces the system may split a word you saved whole. Yours wins.
    private func joined(_ words: [Token], _ text: String, _ language: Language) -> [Token] {
        guard let mine = unspaced[language.code], !mine.isEmpty else { return words }
        let s = text as NSString
        var out: [Token] = [], left = Array(words.reversed())
        while let t = left.popLast() {
            let saved = Language.word(ofKey: t.key).first.flatMap { mine[$0] }?.first { w in
                let length = (w as NSString).length
                return length > t.range.length && t.range.location + length <= s.length
                    && Tokenizer.normalize(s.substring(with: NSRange(location: t.range.location, length: length)), language) == w
            }
            guard let saved else { out.append(t); continue }
            let range = NSRange(location: t.range.location, length: (saved as NSString).length), end = NSMaxRange(range)
            out.append(Token(range: range, key: language.prefix + saved))
            while let next = left.last, next.range.location < end {
                left.removeLast()
                // What is left of a word that was cut in two.
                if NSMaxRange(next.range) > end {
                    let rest = NSRange(location: end, length: NSMaxRange(next.range) - end)
                    left += Tokenizer.tokens(in: s.substring(with: rest), language: language).reversed().map { Token(range: NSRange(location: $0.range.location + end, length: $0.range.length), key: $0.key) }
                    break
                }
            }
        }
        return out
    }

    // MARK: Books

    public func text(of book: String, page: Int) -> String {
        var text = ""
        try? db.run("SELECT text FROM page WHERE book=? AND n=?", [book, page]) { text = $0.string(0) }
        return text
    }

    /// The chapter around a page. Very long ones are cut, so laying out stays quick.
    public func section(of book: Book, page: Int, limit: Int = 60) -> Section {
        let chapters = chapters(of: book.id), page = min(max(1, page), max(1, book.pageCount))
        let start = chapters.last { $0.page <= page }?.page ?? 1
        let end = (chapters.first { $0.page > page }?.page ?? book.pageCount + 1) - 1
        let first = start + (page - start) / limit * limit, last = max(first, min(first + limit - 1, end))
        var text = "", length = 0, starts: [Int] = [], spans: [Span] = []
        try? db.run("SELECT text,spans FROM page WHERE book=? AND n BETWEEN ? AND ? ORDER BY n", [book.id, first, last]) { r in
            if !starts.isEmpty { text += "\n"; length += 1 }
            let page = r.string(0)
            starts.append(length)
            text += page
            if let more = try? JSONDecoder().decode([Span].self, from: Data(r.string(1).utf8)) { spans += more.map { var s = $0; s.start += length; return s } }
            length += (page as NSString).length
        }
        return Section(book: book.id, language: book.language, first: first, last: last, title: chapters.last { $0.page <= page }?.title ?? "", text: text, spans: spans, starts: starts.isEmpty ? [0] : starts)
    }

    public func image(_ name: String, in book: String) -> Data? {
        var data: Data?
        try? db.run("SELECT data FROM image WHERE book=? AND name=?", [book, name]) { data = $0.data(0) }
        return data
    }

    private static let cover = "cover"
    @ObservationIgnored var coverCache: [String: Data?] = [:]
    public func cover(of book: String) -> Data? {
        if let known = coverCache[book] { return known }
        let data = image(Self.cover, in: book)
        coverCache[book] = .some(data)
        return data
    }

    // MARK: Bookmarks and highlights

    public func marks(in book: String) -> [Mark] {
        _ = marksVersion
        var out: [Mark] = []
        try? db.run("SELECT id,page,offset,length,text,note,created FROM mark WHERE book=? AND deleted=0 ORDER BY page,offset", [book]) { r in
            var m = Mark(book: book, page: r.int(1), offset: r.int(2), length: r.int(3), text: r.string(4))
            m.id = r.string(0); m.note = r.string(5); m.created = r.date(6) ?? .now
            out.append(m)
        }
        return out
    }

    public func save(_ m: Mark) throws {
        try db.run("INSERT OR REPLACE INTO mark(id,book,page,offset,length,text,note,created,updated,deleted) VALUES(?,?,?,?,?,?,?,?,?,0)",
                   [m.id, m.book, m.page, m.offset, m.length, m.text, m.note, m.created, Date.now])
        marksVersion += 1
    }

    public func delete(mark id: String) throws {
        try db.run("UPDATE mark SET deleted=1, updated=? WHERE id=?", [Date.now, id])
        marksVersion += 1
    }

    // MARK: Search

    /// Places in a book where the words appear, whatever the case or style of quotation marks.
    public func search(_ words: String, in book: String, limit: Int = 200) -> [Match] {
        let query = words.trimmingCharacters(in: .whitespacesAndNewlines).map { "'’‘".contains($0) ? "['’‘]" : "\"“”".contains($0) ? "[\"“”]" : $0.isWhitespace ? "\\s+" : NSRegularExpression.escapedPattern(for: String($0)) }.joined()
        guard !query.isEmpty, let regex = try? NSRegularExpression(pattern: query, options: .caseInsensitive) else { return [] }
        var out: [Match] = []
        try? db.run("SELECT n,text FROM page WHERE book=? ORDER BY n", [book]) { r in
            guard out.count < limit else { return }
            let text = r.string(1), s = text as NSString
            for m in regex.matches(in: text, range: NSRange(location: 0, length: s.length)) where out.count < limit {
                let line = s.paragraphRange(for: m.range), end = NSMaxRange(m.range)
                let from = max(line.location, m.range.location - 40), to = min(NSMaxRange(line), end + 60)
                let before = s.substring(with: s.rangeOfComposedCharacterSequences(for: NSRange(location: from, length: m.range.location - from)))
                let after = s.substring(with: s.rangeOfComposedCharacterSequences(for: NSRange(location: end, length: max(0, to - end)))).trimmingCharacters(in: .newlines)
                out.append(Match(page: r.int(0), offset: m.range.location, length: m.range.length,
                                 before: from > line.location ? "…" + Self.wholeWords(before, cutAtStart: true) : before.replacing(#/^#+ /#, with: ""),
                                 found: s.substring(with: m.range),
                                 after: to < NSMaxRange(line) ? Self.wholeWords(after) + "…" : after))
            }
        }
        return out
    }

    /// Leaves out the word a passage was cut in the middle of. Languages without spaces keep everything.
    public nonisolated static func wholeWords(_ s: String, cutAtStart: Bool = false) -> String {
        if cutAtStart { return s.firstIndex(of: " ").map { String(s[s.index(after: $0)...]) } ?? s }
        return s.lastIndex(of: " ").map { String(s[..<$0]) } ?? s
    }

    // MARK: Reading time

    nonisolated static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = Calendar(identifier: .gregorian); f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public func addReading(book: String, seconds: Double, words: Int, on day: Date = .now) throws {
        try db.run("INSERT INTO reading(day,book,seconds,words) VALUES(?,?,?,?) ON CONFLICT(day,book) DO UPDATE SET seconds=seconds+excluded.seconds, words=words+excluded.words",
                   [Self.dayFormat.string(from: day), book, seconds, words])
    }

    /// Days with any reading, oldest first.
    public func readingDays() -> [ReadingDay] {
        var out: [ReadingDay] = []
        try? db.run("SELECT day,SUM(seconds),SUM(words) FROM (SELECT day,seconds,words FROM reading UNION ALL SELECT day,seconds,words FROM reading_elsewhere) GROUP BY day ORDER BY day") { r in
            if let d = Self.dayFormat.date(from: r.string(0)) { out.append(ReadingDay(day: d, seconds: r.double(1), words: r.int(2))) }
        }
        return out
    }

    /// Days in a row with reading, up to today or yesterday.
    public nonisolated static func streak(_ days: [ReadingDay], today: Date = .now, calendar: Calendar = .current) -> Int {
        let read = Set(days.filter { $0.seconds >= 60 }.map { calendar.startOfDay(for: $0.day) })
        var day = calendar.startOfDay(for: today), n = 0
        if !read.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        while read.contains(day) { n += 1; day = calendar.date(byAdding: .day, value: -1, to: day)! }
        return n
    }

    /// Words per minute lately, once there is enough reading to tell.
    public func readingSpeed() -> Double? {
        let recent = readingDays().suffix(14), seconds = recent.reduce(0) { $0 + $1.seconds }, words = recent.reduce(0) { $0 + $1.words }
        guard seconds > 300, words > 500 else { return nil }
        return Double(words) / seconds * 60
    }

    public func chapters(of book: String) -> [Chapter] {
        var out: [Chapter] = []
        try? db.run("SELECT page,title FROM chapter WHERE book=? ORDER BY page", [book]) { out.append(Chapter(page: $0.int(0), title: $0.string(1))) }
        return out
    }

    public func update(_ book: Book) throws {
        var b = book
        // Each part has its own time, so that turning a page here keeps a title changed elsewhere, and the other way round.
        let old = books.first { $0.id == b.id }
        // The times are those of the library: the copy a view holds may be older when pages are turned quickly.
        b.updated = old.flatMap { ($0.title, $0.author, $0.archived) == (b.title, b.author, b.archived) ? $0.updated : nil } ?? .now
        b.moved = old.flatMap { ($0.page, $0.offset, $0.finished) == (b.page, b.offset, b.finished) ? $0.moved : nil } ?? .now
        try db.run("UPDATE book SET title=?,author=?,page=?,offset=?,read_at=?,finished=?,archived=?,updated=?,moved=? WHERE id=?",
                   [b.title, b.author, b.page, b.offset, b.lastRead, b.finished, b.archived, b.updated, b.moved, b.id])
        if let i = books.firstIndex(where: { $0.id == b.id }) { books[i] = b }
    }

    /// Splits a book into words again under another language.
    public func setLanguage(_ language: Language, of book: Book) throws {
        let count = try db.inTransaction { try split(book.id, in: language, updated: Date.now.timeIntervalSince1970) }
        if let i = books.firstIndex(where: { $0.id == book.id }) { books[i].language = language; books[i].wordCount = count; books[i].updated = .now }
    }

    func split(_ id: String, in language: Language, updated: Double) throws -> Int {
        var pages: [String] = []
        try db.run("SELECT text FROM page WHERE book=? ORDER BY n", [id]) { pages.append($0.string(0)) }
        let words = ImportedBook.words(in: pages, language), names = Names.find(in: pages, language: language), count = words.values.reduce(0, +)
        try db.run("UPDATE book SET language=?,words=?,updated=? WHERE id=?", [language.tag, count, updated, id])
        try db.run("DELETE FROM book_word WHERE book=?", [id])
        try db.runMany("INSERT INTO book_word(book,word,n,name) VALUES(?,?,?,?)", words.map { [id, $0.key, $0.value, names.contains($0.key)] })
        bookWords[id] = nil
        coverageCache[id] = nil
        return count
    }

    /// Languages of the books here, the one read last first.
    public var languages: [Language] {
        var out: [Language] = []
        for b in books.sorted(by: { ($0.lastRead ?? $0.added) > ($1.lastRead ?? $1.added) }) where !out.contains(where: { $0.code == b.language.code }) { out.append(b.language) }
        return out
    }

    /// Languages you have words in.
    public var termLanguages: [Language] {
        if termLanguagesCache?.version != termsVersion { termLanguagesCache = (termsVersion, Set(terms.keys.map { Language(ofKey: $0) }).sorted { $0.name < $1.name }) }
        return termLanguagesCache!.value
    }
    @ObservationIgnored private var termLanguagesCache: (version: Int, value: [Language])?

    public func markRead(_ book: String, page: Int) throws {
        try db.run("UPDATE page SET read_at=? WHERE book=? AND n=?", [Date.now, book, page])
    }

    /// Removes a book and its text. Words you saved from it stay.
    public func delete(book id: String) throws {
        let now = Date.now.timeIntervalSince1970
        try db.transaction {
            try remove(id, at: now)
            try db.run("UPDATE mark SET deleted=1, updated=? WHERE book=? AND deleted=0", [now, id])
        }
        books.removeAll { $0.id == id }
        bookWords[id] = nil
        coverageCache[id] = nil
    }

    func remove(_ id: String, at date: Double) throws {
        try db.run("UPDATE book SET deleted=1, updated=? WHERE id=?", [date, id])
        for table in ["page", "chapter", "book_word", "image"] { try db.run("DELETE FROM \(table) WHERE book=?", [id]) }
    }

    public func add(_ imported: ImportedBook) throws {
        try db.transaction { try insert(imported) }
        bookWords[imported.book.id] = nil
        coverageCache[imported.book.id] = nil
        books.removeAll { $0.id == imported.book.id }
        books.append(imported.book)
    }

    func insert(_ i: ImportedBook) throws {
        let b = i.book
        try db.run("INSERT OR REPLACE INTO book(id,title,author,source,added,page,pages,words,read_at,finished,archived,updated,offset,language,moved,deleted) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,0)",
                   [b.id, b.title, b.author, b.source, b.added, b.page, b.pageCount, b.wordCount, b.lastRead, b.finished, b.archived, b.updated, b.offset, b.language.tag, b.moved])
        for table in ["page", "chapter", "book_word", "image"] { try db.run("DELETE FROM \(table) WHERE book=?", [b.id]) }
        try db.runMany("INSERT INTO page(book,n,text,spans) VALUES(?,?,?,?)", i.pages.enumerated().map { n, text in
            [b.id, n + 1, text, i.spans[n].map { String(decoding: (try? JSONEncoder().encode($0)) ?? Data(), as: UTF8.self) } ?? ""]
        })
        var images = i.images.map { (name: $0.key, data: $0.value) }
        if let cover = i.cover { images.append((Self.cover, cover)) }
        try db.runMany("INSERT OR REPLACE INTO image(book,name,data) VALUES(?,?,?)", images.map { [b.id, $0.name, $0.data] })
        coverCache[b.id] = nil

        try db.runMany("INSERT INTO chapter(book,page,title) VALUES(?,?,?)", i.chapters.map { [b.id, $0.page, $0.title] })
        try db.runMany("INSERT INTO book_word(book,word,n,name) VALUES(?,?,?,?)", i.words.map { [b.id, $0.key, $0.value, i.names.contains($0.key)] })
    }

    private func words(of book: String) -> [(word: String, count: Int, name: Bool)] {
        if let rows = bookWords[book] { return rows }
        var rows: [(word: String, count: Int, name: Bool)] = []
        try? db.run("SELECT word,n,name FROM book_word WHERE book=?", [book]) { rows.append(($0.string(0), $0.int(1), $0.int(2) == 1)) }
        bookWords[book] = rows
        return rows
    }

    /// Names in a book. They aren't highlighted as new words, but can be looked up and saved like any other.
    public func names(in book: String) -> Set<String> { Set(words(of: book).filter(\.name).map(\.word)) }

    public func coverage(of book: String) -> Coverage {
        let version = termsVersion
        if let c = coverageCache[book], c.version == version { return c.value }
        var c = Coverage()
        for (word, n, name) in words(of: book) {
            switch term(for: word)?.status {
            case nil where name: c.known += n
            case nil: c.unknown += n
            case .known, .ignored: c.known += n
            case let s?: c.learning[s.rawValue - 1] += n
            }
        }
        coverageCache[book] = (version, c)
        return c
    }

    /// Sentences from your own books that contain a word.
    public func examples(of key: String, limit: Int = 30, pages: Int = -1, in book: String? = nil) -> [Example] {
        let language = Language(ofKey: key), word = Language.word(ofKey: key), wanted = Tokenizer.tokens(in: word, language: language).map(\.key)
        guard let start = language.isUnspaced ? word : wanted.first.map(Language.word) else { return [] }
        let titles = Dictionary(uniqueKeysWithValues: books.filter { $0.language.code == language.code && (book == nil || $0.id == book) }.map { ($0.id, $0.title) })
        guard !titles.isEmpty else { return [] }
        // LIKE only ignores the case of plain letters, so the first one is left open.
        let pattern = "%" + (start.first.map { $0.isASCII ? String($0) : "_" } ?? "") + start.dropFirst().map { $0 == "'" ? "_" : String($0) }.joined() + "%"
        var out: [Example] = []
        try? db.run("SELECT book,n,text FROM page WHERE text LIKE ? AND book IN (\(titles.keys.map { _ in "?" }.joined(separator: ","))) ORDER BY read_at IS NULL, book, n LIMIT ?", [pattern] + Array(titles.keys) + [pages]) { r in
            guard out.count < limit, let title = titles[r.string(0)] else { return }
            for line in r.string(2).split(separator: "\n").map(String.init) {
                for range in Tokenizer.sentences(in: line, language: language) where out.count < limit {
                    let sentence = (line as NSString).substring(with: range).trimmingCharacters(in: .whitespaces)
                    let found = language.isUnspaced ? sentence.contains(word) : (" " + Tokenizer.tokens(in: sentence, language: language).map(\.key).joined(separator: " ") + " ").contains(" \(wanted.joined(separator: " ")) ")
                    if found { out.append(Example(sentence: sentence, book: title, page: r.int(1))) }
                }
            }
        }
        return out
    }

    // MARK: Bringing in another library

    public struct MergeResult: Equatable, Sendable { public var books = 0, terms = 0, pictures = 0 }

    /// Adds what is missing and, where both sides have something, keeps the newer. Safe to repeat.
    @discardableResult
    public func merge(books incoming: [ImportedBook], terms incomingTerms: [Term], pictures: [String: Data] = [:]) throws -> MergeResult {
        var result = MergeResult()
        var known: [String: (Date, Bool)] = [:], removed = Set<String>()
        try db.run("SELECT key,updated,deleted FROM term") { known[$0.string(0)] = ($0.date(1) ?? .distantPast, $0.int(2) == 1) }
        try db.run("SELECT id FROM book WHERE deleted=1") { removed.insert($0.string(0)) }
        let newer = incomingTerms.filter { t in known[t.key].map { t.updated > $0.0 } ?? true }
        try db.transaction {
            try write(newer)
            try db.runMany("INSERT OR IGNORE INTO term_image(key,data,updated,deleted,hash) VALUES(?,?,?,0,?)", pictures.map { [$0.key, $0.value, Date.now, SyncFolder.hash($0.value)] })
            for item in incoming where !removed.contains(item.book.id) {
                if let mine = books.first(where: { $0.id == item.book.id }) {
                    if let theirs = item.book.lastRead, theirs > mine.lastRead ?? .distantPast {
                        try db.run("UPDATE book SET page=?,offset=0,read_at=?,moved=? WHERE id=?", [item.book.page, theirs, theirs, mine.id])
                        result.books += 1
                    }
                } else { try insert(item); result.books += 1 }
            }
        }
        result.terms = newer.count
        let before = pictured.count
        bookWords = [:]
        coverageCache = [:]
        try load()
        result.pictures = pictured.count - before
        return result
    }
}
