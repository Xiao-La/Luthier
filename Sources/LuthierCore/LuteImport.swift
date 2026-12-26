import Foundation

/// Reads a Lute v3 database. Lute's file is only ever opened for reading.
public enum LuteImport {
    public static var defaultPath: String {
        URL.applicationSupportDirectory.appending(path: "Lute3/lute.db").path
    }

    public struct Contents: Sendable { public var books: [ImportedBook]; public var terms: [Term]
        /// Pictures by word.
        public var pictures: [String: Data] = [:]
        /// Web dictionaries by language, with %s where the word goes.
        public var dictionaries: [(language: Language, address: String)] = []
    }

    public static func read(path: String = defaultPath) throws -> Contents {
        let db = try Database(path: path, readOnly: true)
        var languages: [Int: Language] = [:]
        try db.run("SELECT LgID,LgName,(SELECT TxText FROM texts JOIN books ON BkID=TxBkID WHERE BkLgID=LgID ORDER BY TxOrder DESC LIMIT 1) FROM languages") { r in
            languages[r.int(0)] = Language.named(r.string(1)) ?? Language.detect(r.isNull(2) ? "" : r.string(2))
        }
        var tags: [Int: [String]] = [:], parents: [Int: String] = [:]
        try db.run("SELECT WtWoID,TgText FROM wordtags JOIN tags ON TgID=WtTgID ORDER BY TgText") { tags[$0.int(0), default: []].append($0.string(1)) }
        try db.run("SELECT WpWoID,WoText FROM wordparents JOIN words ON WoID=WpParentWoID") { parents[$0.int(0)] = $0.string(1) }
        var terms: [String: Term] = [:]
        try db.run("SELECT WoID,WoText,WoStatus,WoTranslation,WoCreated,WoStatusChanged,WoLgID FROM words WHERE WoStatus<>0") { r in
            guard let status = Status(rawValue: r.int(2)) else { return }
            var t = Term(text: r.string(1).replacingOccurrences(of: "\u{200B}", with: ""), status: status, language: languages[r.int(6)] ?? .english)
            t.translation = r.string(3)
            t.parent = parents[r.int(0)] ?? ""
            t.tags = tags[r.int(0)] ?? []
            t.created = date(r.string(4), utc: true) ?? .now
            t.updated = date(r.string(5), utc: true) ?? t.created
            terms[t.key] = t
        }
        var books: [ImportedBook] = []
        try db.run("SELECT BkID,BkTitle,BkSourceURI,BkArchived,BkCurrentTxID,BkLgID FROM books ORDER BY BkID") { r in
            let current = r.int(4)
            var book = Book(title: r.string(1)), pages: [String] = [], last: String?
            book.language = languages[r.int(5)] ?? .english
            book.id = "lute-\(r.int(0))"
            book.source = r.string(2)
            book.archived = r.int(3) == 1
            try db.run("SELECT TxID,TxText,max(coalesce(TxReadDate,''),coalesce(TxStartDate,'')) FROM texts WHERE TxBkID=? ORDER BY TxOrder", [r.int(0)]) { t in
                pages.append(t.string(1).split(whereSeparator: \.isNewline).joined(separator: "\n"))
                if t.int(0) == current { book.page = pages.count }
                if !t.string(2).isEmpty { last = max(last ?? "", t.string(2)) }
            }
            book.lastRead = last.flatMap { date($0, utc: false) }
            if let read = book.lastRead { book.moved = read }
            if !pages.isEmpty { books.append(ImportedBook(book: book, pages: pages)) }
        }
        var out = Contents(books: books, terms: Array(terms.values))
        let images = URL(fileURLWithPath: path).deletingLastPathComponent().appending(path: "userimages")
        try db.run("SELECT WoText,WoLgID,WiSource FROM wordimages JOIN words ON WoID=WiWoID") { r in
            let file = images.appending(path: "\(r.int(1))").appending(path: URL(fileURLWithPath: r.string(2)).lastPathComponent)
            if let data = try? Data(contentsOf: file) { out.pictures[Tokenizer.key(r.string(0), language: languages[r.int(1)] ?? .english)] = Pictures.reduced(data) ?? data }
        }
        try db.run("SELECT DISTINCT LdDictURI,LdLgID FROM languagedicts WHERE LdUseFor='terms' AND LdIsActive=1 ORDER BY LdSortOrder") { r in
            let url = r.string(0).replacingOccurrences(of: "[LUTE]", with: "%s").replacingOccurrences(of: "###", with: "%s")
            // Lute's own local pages have an equivalent here, and Youdao is built in.
            if url.hasPrefix("http"), url.contains("%s"), !url.contains("youdao.com"), !url.contains("bing.com") { out.dictionaries.append((languages[r.int(1)] ?? .english, url)) }
        }
        return out
    }

    private static func date(_ s: String, utc: Bool) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utc ? TimeZone(identifier: "UTC") : .current
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: String(s.prefix(19)))
    }
}
