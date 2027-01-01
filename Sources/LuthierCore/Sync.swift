import CryptoKit
import Foundation

/// Everything small one device knows, as it is written to the shared folder. Of each row the newer one wins, whichever device it is from.
public struct SyncSnapshot: Codable, Equatable, Sendable {
    public static let version = 1
    public struct BookRow: Codable, Equatable, Sendable {
        var id: String, title: String, author: String, language: String, pages: Int, words: Int, archived: Bool, updated: Double, deleted: Bool
        var page: Int, offset: Int, finished: Bool, moved: Double, read: Double?
    }
    public struct TermRow: Codable, Equatable, Sendable { var key: String, text: String, status: Int, translation: String, parent: String, tags: String, created: Double, updated: Double, deleted: Bool }
    public struct MarkRow: Codable, Equatable, Sendable { var id: String, book: String, page: Int, offset: Int, length: Int, text: String, note: String, created: Double, updated: Double, deleted: Bool }
    public struct PictureRow: Codable, Equatable, Sendable { var key: String, hash: String, updated: Double, deleted: Bool }
    public struct ReadingRow: Codable, Equatable, Sendable { var day: String, book: String, seconds: Double, words: Int }
    /// Without a value it was removed.
    public struct SettingRow: Codable, Equatable, Sendable { var key: String, value: String?, updated: Double }

    public var version = SyncSnapshot.version
    /// An identifier made up by Luthier, and what kind of device it is.
    public var device: String, name: String
    public var books: [BookRow] = [], terms: [TermRow] = [], marks: [MarkRow] = [], pictures: [PictureRow] = [], reading: [ReadingRow] = []
    /// Missing in files from before version 0.5, which in turn pass over it.
    public var settings: [SettingRow]?
}

/// The settings of a device that the others should have too, each as a text.
public struct SyncSettingsValues: Equatable, Sendable {
    public var values: [String: String]
    /// Of keys that begin like this all are given, so one that is missing was removed. Others were just never set.
    public var complete: String?
    public init(_ values: [String: String], complete: String? = nil) { self.values = values; self.complete = complete }
}

/// The text and pictures of a book. They never change, so they are written once.
public struct SyncBook: Codable, Equatable, Sendable {
    var version = SyncSnapshot.version
    var id: String, source: String, added: Double, language: String, words: Int
    var pages: [String], spans: [String], chapterPages: [Int], chapterTitles: [String]
    var wordList: [String], wordCounts: [Int], names: [String]
    var imageNames: [String], images: [Data]
}

/// Where another device is in a book.
public struct SyncPlace: Equatable, Sendable {
    public let page: Int, offset: Int, moved: Date, device: String
}

public struct SyncResult: Equatable, Sendable {
    /// Books that turned out to be the same as one on another device, old identifier to new.
    public var renamed: [String: String] = [:]
    /// By book, the newest place on another device.
    public var places: [String: SyncPlace] = [:]
    /// Books and pictures that are listed but haven't arrived yet.
    public var missing = 0
    public var problem: String?
    /// Settings that are newer on another device.
    var settings: [String: String?] = [:]
}

// MARK: The library's side

extension Store {
    /// Made up once per library, so that every device writes only its own file.
    public func deviceID() throws -> String {
        var id: String?
        try db.run("SELECT value FROM setting WHERE key='device'") { id = $0.string(0) }
        if let id { return id }
        let new = UUID().uuidString
        try db.run("INSERT INTO setting(key,value) VALUES('device',?)", [new])
        return new
    }

    public func snapshot(name: String) throws -> SyncSnapshot {
        var s = SyncSnapshot(device: try deviceID(), name: name)
        try db.run("SELECT id,title,author,language,pages,words,archived,updated,deleted,page,offset,finished,moved,read_at FROM book ORDER BY id") { r in
            s.books.append(.init(id: r.string(0), title: r.string(1), author: r.string(2), language: r.string(3), pages: r.int(4), words: r.int(5), archived: r.int(6) == 1, updated: r.double(7), deleted: r.int(8) == 1,
                                 page: r.int(9), offset: r.int(10), finished: r.int(11) == 1, moved: r.double(12), read: r.isNull(13) ? nil : r.double(13)))
        }
        try db.run("SELECT key,text,status,translation,parent,tags,created,updated,deleted FROM term ORDER BY key") { r in
            s.terms.append(.init(key: r.string(0), text: r.string(1), status: r.int(2), translation: r.string(3), parent: r.string(4), tags: r.string(5), created: r.double(6), updated: r.double(7), deleted: r.int(8) == 1))
        }
        try db.run("SELECT id,book,page,offset,length,text,note,created,updated,deleted FROM mark ORDER BY id") { r in
            s.marks.append(.init(id: r.string(0), book: r.string(1), page: r.int(2), offset: r.int(3), length: r.int(4), text: r.string(5), note: r.string(6), created: r.double(7), updated: r.double(8), deleted: r.int(9) == 1))
        }
        // Pictures from before there was sync.
        var plain: [(String, Data)] = []
        try db.run("SELECT key,data FROM term_image WHERE deleted=0 AND hash=''") { plain.append(($0.string(0), $0.data(1))) }
        try db.runMany("UPDATE term_image SET hash=? WHERE key=?", plain.map { [SyncFolder.hash($0.1), $0.0] })
        try db.run("SELECT key,hash,updated,deleted FROM term_image ORDER BY key") { s.pictures.append(.init(key: $0.string(0), hash: $0.string(1), updated: $0.double(2), deleted: $0.int(3) == 1)) }
        try db.run("SELECT day,book,seconds,words FROM reading ORDER BY day,book") { s.reading.append(.init(day: $0.string(0), book: $0.string(1), seconds: $0.double(2), words: $0.int(3))) }
        var settings: [SyncSnapshot.SettingRow] = []
        try db.run("SELECT key,value,updated FROM shared_setting WHERE updated>0 ORDER BY key") { settings.append(.init(key: $0.string(0), value: $0.isNull(1) ? nil : $0.string(1), updated: $0.double(2))) }
        if !settings.isEmpty { s.settings = settings }
        return s
    }

    /// Writes down which settings have changed since the last time. One seen for the first time has no date yet, so that a device that joins takes over what the others have.
    func note(_ settings: SyncSettingsValues, at now: Date = .now) throws {
        var known: [String: String?] = [:]
        try db.run("SELECT key,value FROM shared_setting") { known.updateValue($0.isNull(1) ? nil : $0.string(1), forKey: $0.string(0)) }
        for (key, value) in settings.values.sorted(by: { $0.key < $1.key }) {
            if let old = known[key] { if old != value { try db.run("UPDATE shared_setting SET value=?,updated=? WHERE key=?", [value, now, key]) } } else { try db.run("INSERT INTO shared_setting(key,value,updated) VALUES(?,?,0)", [key, value]) }
        }
        guard let complete = settings.complete else { return }
        for (key, value) in known where value != nil && key.hasPrefix(complete) && settings.values[key] == nil { try db.run("UPDATE shared_setting SET value=NULL,updated=? WHERE key=?", [now, key]) }
    }

    /// What no other device had anything newer for counts from now on.
    func dateSettings(_ now: Date = .now) throws { try db.run("UPDATE shared_setting SET updated=? WHERE updated=0", [now]) }

    /// The same book added on two devices has two identifiers. The smaller one stays, so all devices choose the same.
    private func twins(_ s: SyncSnapshot) throws -> [(theirs: String, mine: String)] {
        var known = Set<String>()
        try db.run("SELECT id FROM book") { known.insert($0.string(0)) }
        let theirs = Set(s.books.map(\.id))
        var out: [(String, String)] = [], used = Set<String>()
        for r in s.books where !r.deleted && !known.contains(r.id) {
            if let b = books.first(where: { $0.title == r.title && $0.pageCount == r.pages && $0.wordCount == r.words && !theirs.contains($0.id) && !used.contains($0.id) }) { out.append((r.id, b.id)); used.insert(b.id) }
        }
        return out
    }

    /// Books and pictures to fetch before the rest can be merged.
    func needs(_ s: SyncSnapshot) throws -> (books: [SyncSnapshot.BookRow], pictures: Set<String>) {
        let twins = Set(try twins(s).map(\.theirs))
        var mine: [String: (updated: Double, deleted: Bool)] = [:]
        try db.run("SELECT id,updated,deleted FROM book") { mine[$0.string(0)] = ($0.double(1), $0.int(2) == 1) }
        let books = s.books.filter { r in
            guard !r.deleted, !twins.contains(r.id) else { return false }
            guard let m = mine[r.id] else { return true }
            return m.deleted && r.updated > m.updated
        }
        var dates: [String: Double] = [:]
        try db.run("SELECT key,updated FROM term_image") { dates[$0.string(0)] = $0.double(1) }
        return (books, Set(s.pictures.filter { !$0.deleted && $0.updated > dates[$0.key] ?? 0 }.map(\.hash)))
    }

    /// Adds a book that was read in on another device, at the place it was left there.
    func add(_ c: SyncBook, _ r: SyncSnapshot.BookRow) throws {
        guard c.id == r.id, c.pages.count == r.pages, c.spans.count == c.pages.count, c.chapterPages.count == c.chapterTitles.count, c.wordList.count == c.wordCounts.count, c.imageNames.count == c.images.count else { throw DatabaseError(message: String(localized: "“\(r.title)” in the sync folder is damaged.")) }
        var b = Book(title: r.title)
        b.id = r.id; b.author = r.author; b.source = c.source; b.added = Date(timeIntervalSince1970: c.added); b.language = Language(c.language)
        b.pageCount = c.pages.count; b.wordCount = c.words; b.archived = r.archived; b.updated = Date(timeIntervalSince1970: r.updated)
        b.page = r.page; b.offset = r.offset; b.finished = r.finished; b.moved = Date(timeIntervalSince1970: r.moved); b.lastRead = r.read.map(Date.init(timeIntervalSince1970:))
        var spans: [Int: [Span]] = [:]
        for (n, text) in c.spans.enumerated() where !text.isEmpty { spans[n] = try? JSONDecoder().decode([Span].self, from: Data(text.utf8)) }
        let item = ImportedBook(book: b, pages: c.pages, spans: spans, chapters: zip(c.chapterPages, c.chapterTitles).map { Chapter(page: $0, title: $1) },
                                words: Dictionary(zip(c.wordList, c.wordCounts)) { $0 + $1 }, names: Set(c.names), images: Dictionary(zip(c.imageNames, c.images)) { a, _ in a })
        try db.transaction {
            try insert(item)
            if r.language != c.language { _ = try split(r.id, in: Language(r.language), updated: r.updated) }
            // Exactly as they were: a time that is off by a hair would seem newer to the other device.
            try db.run("UPDATE book SET added=?,updated=?,moved=?,read_at=? WHERE id=?", [c.added, r.updated, r.moved, r.read, r.id])
        }
        coverCache[r.id] = nil
    }

    func content(of id: String) throws -> SyncBook? {
        var c: SyncBook?
        try db.run("SELECT source,added,language,words FROM book WHERE id=? AND deleted=0", [id]) {
            c = SyncBook(id: id, source: $0.string(0), added: $0.double(1), language: $0.string(2), words: $0.int(3), pages: [], spans: [], chapterPages: [], chapterTitles: [], wordList: [], wordCounts: [], names: [], imageNames: [], images: [])
        }
        guard var c else { return nil }
        try db.run("SELECT text,spans FROM page WHERE book=? ORDER BY n", [id]) { c.pages.append($0.string(0)); c.spans.append($0.string(1)) }
        try db.run("SELECT page,title FROM chapter WHERE book=? ORDER BY page", [id]) { c.chapterPages.append($0.int(0)); c.chapterTitles.append($0.string(1)) }
        try db.run("SELECT word,n,name FROM book_word WHERE book=? ORDER BY word", [id]) { c.wordList.append($0.string(0)); c.wordCounts.append($0.int(1)); if $0.int(2) == 1 { c.names.append($0.string(0)) } }
        try db.run("SELECT name,data FROM image WHERE book=? ORDER BY name", [id]) { c.imageNames.append($0.string(0)); c.images.append($0.data(1)) }
        return c
    }

    func picture(hash: String) throws -> Data? {
        var data: Data?
        try db.run("SELECT data FROM term_image WHERE hash=? AND deleted=0 LIMIT 1", [hash]) { data = $0.data(0) }
        return data
    }

    func deletedBooks() throws -> [String] {
        var out: [String] = []
        try db.run("SELECT id FROM book WHERE deleted=1") { out.append($0.string(0)) }
        return out
    }

    /// Takes over whatever is newer on the other device. Safe to repeat.
    func merge(_ s: SyncSnapshot, pictures: [String: Data] = [:], added: Bool = false, shares: (String) -> Bool = { _ in true }) throws -> SyncResult {
        var result = SyncResult(), changed = added, marked = false
        let own = try deviceID() == s.device, twins = try twins(s)
        var names: [String: String] = [:]
        try db.transaction {
            for (theirs, mine) in twins {
                if mine < theirs { names[theirs] = mine } else { try rename(mine, to: theirs); result.renamed[mine] = theirs; changed = true }
            }
            for r in s.books {
                let id = names[r.id] ?? r.id
                var mine: (updated: Double, deleted: Bool, moved: Double, language: String, title: String, author: String, archived: Bool, read: Double?)?
                try db.run("SELECT updated,deleted,moved,language,title,author,archived,read_at FROM book WHERE id=?", [id]) { mine = ($0.double(0), $0.int(1) == 1, $0.double(2), $0.string(3), $0.string(4), $0.string(5), $0.int(6) == 1, $0.isNull(7) ? nil : $0.double(7)) }
                guard let m = mine else {
                    // Remembered, so that it doesn't come back from a third device.
                    if r.deleted { try db.run("INSERT INTO book(id,title,author,source,added,page,pages,words,finished,archived,updated,language,moved,deleted) VALUES(?,?,?,'',?,1,?,?,0,0,?,?,?,1)", [id, r.title, r.author, r.updated, r.pages, r.words, r.updated, r.language, r.moved]) }
                    continue
                }
                if !r.deleted, !own { result.places[id] = SyncPlace(page: r.page, offset: r.offset, moved: Date(timeIntervalSince1970: r.moved), device: s.name) }
                if r.updated > m.updated {
                    if r.deleted {
                        if m.deleted { try db.run("UPDATE book SET updated=? WHERE id=?", [r.updated, id]) } else { try remove(id, at: r.updated); bookWords[id] = nil; coverageCache[id] = nil }
                    } else if m.deleted { continue } else {
                        try db.run("UPDATE book SET title=?,author=?,archived=?,updated=? WHERE id=?", [r.title, r.author, r.archived, r.updated, id])
                        if r.language != m.language { _ = try split(id, in: Language(r.language), updated: r.updated) }
                    }
                    changed = true
                }
                if r.moved > m.moved { try db.run("UPDATE book SET page=?,offset=?,finished=?,moved=? WHERE id=?", [r.page, r.offset, r.finished, r.moved, id]); changed = true }
                if let read = r.read, read > m.read ?? 0 { try db.run("UPDATE book SET read_at=? WHERE id=?", [read, id]); changed = true }
            }

            var dates: [String: Double] = [:]
            try db.run("SELECT key,updated FROM term") { dates[$0.string(0)] = $0.double(1) }
            let terms = s.terms.filter { $0.updated > dates[$0.key] ?? 0 }
            try db.runMany("INSERT OR REPLACE INTO term(key,text,status,translation,parent,tags,created,updated,deleted) VALUES(?,?,?,?,?,?,?,?,?)",
                           terms.map { [$0.key, $0.text, $0.status, $0.translation, $0.parent, $0.tags, $0.created, $0.updated, $0.deleted] })

            dates = [:]
            try db.run("SELECT id,updated FROM mark") { dates[$0.string(0)] = $0.double(1) }
            let marks = s.marks.filter { $0.updated > dates[$0.id] ?? 0 }
            try db.runMany("INSERT OR REPLACE INTO mark(id,book,page,offset,length,text,note,created,updated,deleted) VALUES(?,?,?,?,?,?,?,?,?,?)",
                           marks.map { [$0.id, names[$0.book] ?? $0.book, $0.page, $0.offset, $0.length, $0.text, $0.note, $0.created, $0.updated, $0.deleted] })

            dates = [:]
            try db.run("SELECT key,updated FROM shared_setting") { dates[$0.string(0)] = $0.double(1) }
            for r in s.settings ?? [] where r.updated > dates[r.key] ?? 0 && shares(r.key) {
                try db.run("INSERT OR REPLACE INTO shared_setting(key,value,updated) VALUES(?,?,?)", [r.key, r.value, r.updated])
                result.settings.updateValue(r.value, forKey: r.key)
            }

            dates = [:]
            try db.run("SELECT key,updated FROM term_image") { dates[$0.string(0)] = $0.double(1) }
            for p in s.pictures where p.updated > dates[p.key] ?? 0 {
                guard let data = p.deleted ? Data([0]) : pictures[p.hash] else { result.missing += 1; continue }
                try db.run("INSERT OR REPLACE INTO term_image(key,data,updated,deleted,hash) VALUES(?,?,?,?,?)", [p.key, data, p.updated, p.deleted, p.deleted ? "" : p.hash])
                changed = true
            }

            if own {
                // What this library read before it was put back from a copy.
                try db.runMany("INSERT INTO reading(day,book,seconds,words) VALUES(?,?,?,?) ON CONFLICT(day,book) DO UPDATE SET seconds=max(seconds,excluded.seconds), words=max(words,excluded.words)", s.reading.map { [$0.day, $0.book, $0.seconds, $0.words] })
            } else {
                try db.run("DELETE FROM reading_elsewhere WHERE device=?", [s.device])
                try db.runMany("INSERT INTO reading_elsewhere(device,day,book,seconds,words) VALUES(?,?,?,?,?)", s.reading.map { [s.device, $0.day, $0.book, $0.seconds, $0.words] })
            }
            changed = changed || !terms.isEmpty
            marked = marked || !marks.isEmpty
        }
        if changed { try load() }
        if marked { marksVersion += 1 }
        return result
    }

    private func rename(_ old: String, to new: String) throws {
        try db.run("DELETE FROM book WHERE id=?", [new])
        try db.run("UPDATE book SET id=? WHERE id=?", [new, old])
        for table in ["page", "chapter", "book_word", "image", "mark"] { try db.run("UPDATE \(table) SET book=? WHERE book=?", [new, old]) }
        try db.run("INSERT INTO reading(day,book,seconds,words) SELECT day,?,seconds,words FROM reading WHERE book=? ON CONFLICT(day,book) DO UPDATE SET seconds=seconds+excluded.seconds, words=words+excluded.words", [new, old])
        try db.run("DELETE FROM reading WHERE book=?", [old])
        for id in [old, new] { bookWords[id] = nil; coverageCache[id] = nil; coverCache[id] = nil }
    }
}

// MARK: The folder's side

/// A folder all devices can open, such as one in iCloud Drive. Each device writes one file of its own there and only reads the others', so no two ever write the same.
public struct SyncFolder: Sendable {
    public let url: URL
    public init(_ url: URL) { self.url = url }

    /// The folder itself if it is one for sync, or else one named "Luthier" in it, so that nothing gets mixed up with other files.
    public static func inside(_ chosen: URL) throws -> SyncFolder {
        if chosen.lastPathComponent == "Luthier" { return SyncFolder(chosen) }
        if let there = try? SyncFolder(chosen).list(), !there.devices.isEmpty { return SyncFolder(chosen) }
        let own = chosen.appending(path: "Luthier", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        return SyncFolder(own)
    }

    public struct Stamp: Equatable, Sendable { let date: Date, size: Int }
    struct Listing: Sendable { var devices: [String: Stamp] = [:], books = Set<String>(), pictures = Set<String>() }

    public static func hash(_ data: Data) -> String { SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined() }

    private static func file(_ kind: String, _ id: String) throws -> String {
        guard !id.isEmpty, id.count < 100, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { throw DatabaseError(message: String(localized: "The sync folder has a file with an unusual name.")) }
        return "\(kind)-\(id).luthier"
    }

    private func coordinated<T>(reading: Bool, _ url: URL, _ body: (URL) throws -> T) throws -> T {
        var out: Result<T, Error>?, failure: NSError?
        let coordinator = NSFileCoordinator(), giveUp = DispatchWorkItem { [weak coordinator] in coordinator?.cancel() }
        // iCloud may never answer, for one if the app was put to sleep meanwhile. Later attempts must not wait for this one.
        DispatchQueue.global().asyncAfter(wallDeadline: .now() + patience, execute: giveUp)
        defer { giveUp.cancel() }
        if reading { coordinator.coordinate(readingItemAt: url, error: &failure) { u in out = Result { try body(u) } } } else { coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { u in out = Result { try body(u) } } }
        if let failure { throw failure }
        guard let out else { throw CocoaError(.userCancelled) }
        return try out.get()
    }

    /// Seconds to wait for one file.
    var patience = 60.0

    /// Lets iCloud fetch files at the same time, rather than each when it is read.
    func prepare(books: [String], pictures: [String]) {
        for (kind, ids) in [("book", books), ("picture", pictures)] {
            for id in ids { if let name = try? Self.file(kind, id) { try? FileManager.default.startDownloadingUbiquitousItem(at: url.appending(path: name)) } }
        }
    }

    func list() throws -> Listing {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let files = try coordinated(reading: true, url) { try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: keys) }
        var out = Listing()
        for f in files {
            var name = f.lastPathComponent
            // What iCloud shows for a file it hasn't downloaded, on older systems.
            if name.hasPrefix("."), name.hasSuffix(".icloud") { name = String(name.dropFirst().dropLast(7)) }
            guard name.hasSuffix(".luthier"), let dash = name.firstIndex(of: "-") else { continue }
            let id = String(name[name.index(after: dash)...].dropLast(8))
            // "… 2" is a copy iCloud made when two devices wrote the same book.
            guard (try? Self.file("x", id)) != nil else { continue }
            switch name[..<dash] {
            case "device": let v = try? f.resourceValues(forKeys: Set(keys)); out.devices[id] = Stamp(date: v?.contentModificationDate ?? .distantPast, size: v?.fileSize ?? 0)
            case "book": out.books.insert(id)
            case "picture": out.pictures.insert(id)
            default: break
            }
        }
        return out
    }

    private func read(_ kind: String, _ id: String) throws -> Data { try coordinated(reading: true, url.appending(path: Self.file(kind, id))) { try Data(contentsOf: $0) } }
    private func write(_ data: Data, _ kind: String, _ id: String) throws { try coordinated(reading: false, url.appending(path: Self.file(kind, id))) { try data.write(to: $0, options: .atomic) } }
    private func pack(_ value: some Encodable) throws -> Data {
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        return try (e.encode(value) as NSData).compressed(using: .zlib) as Data
    }
    private func unpack<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T { try PropertyListDecoder().decode(type, from: (data as NSData).decompressed(using: .zlib) as Data) }

    private struct Version: Decodable { var version: Int }
    func snapshot(_ id: String) throws -> SyncSnapshot {
        let data = try (read("device", id) as NSData).decompressed(using: .zlib) as Data
        guard try PropertyListDecoder().decode(Version.self, from: data).version <= SyncSnapshot.version else { throw DatabaseError(message: String(localized: "Another device has a newer Luthier. Update this one to sync with it.")) }
        return try PropertyListDecoder().decode(SyncSnapshot.self, from: data)
    }
    @discardableResult func write(_ s: SyncSnapshot) throws -> Stamp? {
        try write(pack(s), "device", s.device)
        let v = try? url.appending(path: Self.file("device", s.device)).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return v.map { Stamp(date: $0.contentModificationDate ?? .distantPast, size: $0.fileSize ?? 0) }
    }
    func book(_ id: String) throws -> SyncBook { try unpack(SyncBook.self, read("book", id)) }
    func write(_ b: SyncBook) throws { try write(pack(b), "book", b.id) }
    func picture(_ hash: String) throws -> Data? { let d = try read("picture", hash); return Self.hash(d) == hash ? d : nil }
    func write(picture: Data, _ hash: String) throws { try write(picture, "picture", hash) }
    func remove(book id: String) throws {
        let file = try url.appending(path: Self.file("book", id))
        var failure: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forDeleting, error: &failure) { try? FileManager.default.removeItem(at: $0) }
    }
}

// MARK: Bringing both together

/// Brings a library and a folder up to date with each other.
@MainActor public final class Syncer {
    private let store: Store, folder: SyncFolder, name: String
    /// Files as they were when they were last merged completely.
    private var seen: [String: SyncFolder.Stamp] = [:]
    /// Changes to the library that came from other devices, and those already written.
    private var received = 0, written: Int?
    /// A book here got another identifier, which the others have to hear of.
    private var renamed = false
    /// Called at once when that happens, as the book may be open.
    public var onRename: ([String: String]) -> Void = { _ in }
    /// Files fetched so far, and how many there are to fetch.
    public var onProgress: (Int, Int) -> Void = { _, _ in }
    /// Gives the settings as they are here, and takes over those that are newer elsewhere.
    public var settings: (() -> SyncSettingsValues)?
    public var onSettings: ([String: String?]) -> Void = { _ in }
    /// Whether a setting is known here. Others are left alone, as they come from a newer version.
    public var sharesSetting: (String) -> Bool = { _ in true }

    public init(store: Store, folder: SyncFolder, name: String) { self.store = store; self.folder = folder; self.name = name }

    private var own: Int { store.db.changes - received }
    /// Whether something was changed here since the last time.
    public var hasChanges: Bool { renamed || written != own }

    /// Off the main thread, as files may have to come from the network first.
    private nonisolated func away<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T { try await Task.detached(priority: .utility) { try work() }.value }

    private func receive<T>(_ change: () throws -> T) rethrows -> T {
        let before = store.db.changes
        defer { received += store.db.changes - before }
        return try change()
    }

    public func sync() async throws -> SyncResult {
        let folder = folder, me = try receive { try store.deviceID() }
        var result = SyncResult(), files = try await away { try folder.list() }, last: SyncSnapshot?
        for (id, stamp) in files.devices.sorted(by: { $0.key < $1.key }) where seen[id] != stamp {
            do {
                let s = try await away { try folder.snapshot(id) }
                if id == me { last = s }
                let needs = try store.needs(s)
                var missing = 0, pictures: [String: Data] = [:], done = 0
                let wanted = needs.books.map(\.id).filter(files.books.contains), images = needs.pictures.filter(files.pictures.contains), total = wanted.count + images.count
                if total > 0 { try await away { folder.prepare(books: wanted, pictures: Array(images)) }; onProgress(0, total) }
                for r in needs.books {
                    guard files.books.contains(r.id), let c = try? await away({ try folder.book(r.id) }) else { missing += 1; continue }
                    try receive { try store.add(c, r) }
                    done += 1; onProgress(done, total)
                }
                for hash in images { pictures[hash] = try? await away { try folder.picture(hash) }; done += 1; onProgress(done, total) }
                // Just before, so that nothing chosen here meanwhile is lost.
                if let settings { try store.note(settings()) }
                let r = try receive { try store.merge(s, pictures: pictures, added: !needs.books.isEmpty, shares: settings == nil ? { _ in false } : sharesSetting) }
                if !r.settings.isEmpty { onSettings(r.settings) }
                if !r.renamed.isEmpty { renamed = true; onRename(r.renamed) }
                result.renamed = result.renamed.mapValues { r.renamed[$0] ?? $0 }.merging(r.renamed) { $1 }
                for (old, new) in r.renamed { if let place = result.places.removeValue(forKey: old) { result.places[new] = place } }
                for (book, place) in r.places where place.moved > result.places[book]?.moved ?? .distantPast { result.places[book] = place }
                result.missing += missing + r.missing
                if missing + r.missing == 0 { seen[id] = stamp }
            } catch { result.problem = error.localizedDescription }
        }
        let old = result.renamed.keys.filter(files.books.contains)
        if !old.isEmpty { try await away { for id in old { try folder.remove(book: id) } } }

        // Also without a change here: a device that had not heard of it yet may have written the file again.
        let deleted = try store.deletedBooks().filter(files.books.contains)
        if !deleted.isEmpty { try await away { for id in deleted { try folder.remove(book: id) } } }

        if let settings {
            try store.note(settings())
            if result.problem == nil { try store.dateSettings() }
        }
        guard hasChanges || files.devices[me] == nil else { return result }
        // The files a list refers to go first.
        for book in store.books where !files.books.contains(book.id) {
            guard let c = try store.content(of: book.id) else { continue }
            try await away { try folder.write(c) }
            files.books.insert(book.id)
        }
        let mark = own, s = try receive { try store.snapshot(name: name) }
        for p in s.pictures where !p.deleted && !files.pictures.contains(p.hash) {
            guard let data = try store.picture(hash: p.hash) else { continue }
            try await away { try folder.write(picture: data, p.hash) }
            files.pictures.insert(p.hash)
        }
        // Started again without anything new.
        if s != last { seen[me] = try await away { try folder.write(s) } }
        written = mark; renamed = false
        return result
    }

    /// Writes what was changed here at once, as the app is about to be closed.
    public func flush() {
        if let settings { try? store.note(settings()) }
        guard hasChanges, written != nil, let s = try? store.snapshot(name: name) else { return }
        let mark = own
        if let stamp = try? folder.write(s) { seen[s.device] = stamp; written = mark; renamed = false }
    }
}
