import CryptoKit
import Foundation

public struct Card: Sendable {
    public var term: Term, meaning: String, phonetic: String, sentence: String, source: String, picture: Data?
    public init(term: Term, meaning: String, phonetic: String, sentence: String, source: String, picture: Data?) {
        self.term = term; self.meaning = meaning; self.phonetic = phonetic; self.sentence = sentence; self.source = source; self.picture = picture
    }
}

public enum Export {
    public static func csv(_ terms: [Term]) -> String {
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let rows = terms.map { [$0.text, $0.translation, $0.parent, $0.status.name, $0.tags.joined(separator: ", "), $0.created.formatted(.iso8601.year().month().day())].map(q).joined(separator: ",") }
        // The mark at the start tells Excel the file is UTF-8.
        return "\u{FEFF}" + ([[String(localized: "Word"), String(localized: "Translation"), String(localized: "Base form"), String(localized: "Status"), String(localized: "Tags"), String(localized: "Added")].joined(separator: ",")] + rows).joined(separator: "\r\n") + "\r\n"
    }

    public static func markdown(_ marks: [Mark], of book: Book) -> String {
        var out = "# \(book.title)\n" + (book.author.isEmpty ? "" : "\n\(book.author)\n")
        for m in marks where !m.isBookmark {
            out += "\n> " + m.text.replacingOccurrences(of: "\n", with: "\n> ") + "\n\n" + String(localized: "Page \(m.page)") + "\n" + (m.note.isEmpty ? "" : "\n\(m.note)\n")
        }
        return out
    }

    /// An Anki package (.apkg) with one card per word. Words keep the same identity, so importing again updates them.
    public static func anki(_ cards: [Card], to url: URL) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "collection.anki2")
        var media: [String: String] = [:], files: [(String, Data)] = []
        try autoreleasepool {
            let db = try Database(path: file.path)
            for sql in [
                "CREATE TABLE col(id integer primary key,crt integer not null,mod integer not null,scm integer not null,ver integer not null,dty integer not null,usn integer not null,ls integer not null,conf text not null,models text not null,decks text not null,dconf text not null,tags text not null)",
                "CREATE TABLE notes(id integer primary key,guid text not null,mid integer not null,mod integer not null,usn integer not null,tags text not null,flds text not null,sfld integer not null,csum integer not null,flags integer not null,data text not null)",
                "CREATE TABLE cards(id integer primary key,nid integer not null,did integer not null,ord integer not null,mod integer not null,usn integer not null,type integer not null,queue integer not null,due integer not null,ivl integer not null,factor integer not null,reps integer not null,lapses integer not null,left integer not null,odue integer not null,odid integer not null,flags integer not null,data text not null)",
                "CREATE TABLE revlog(id integer primary key,cid integer not null,usn integer not null,ease integer not null,ivl integer not null,lastIvl integer not null,factor integer not null,time integer not null,type integer not null)",
                "CREATE TABLE graves(usn integer not null,oid integer not null,type integer not null)",
            ] { try db.run(sql) }
            let now = Int(Date.now.timeIntervalSince1970), model = 1_766_700_000_001, deck = 1_766_700_000_002
            func json(_ v: Any) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: v), as: UTF8.self) }
            let fields = ["Word", "Phonetic", "Meaning", "Sentence", "Source", "Picture"].enumerated().map { ["name": $1, "ord": $0, "sticky": false, "rtl": false, "font": "Arial", "size": 20, "media": [String]()] as [String: Any] }
            let models: [String: Any] = ["\(model)": [
                "id": model, "name": "Luthier", "type": 0, "mod": now, "usn": -1, "sortf": 0, "did": deck, "vers": [Int](), "tags": [String](), "flds": fields, "latexPre": "", "latexPost": "", "req": [[0, "any", [0]] as [Any]],
                "css": ".card{font-family:Georgia,serif;font-size:20px;line-height:1.5;text-align:center;max-width:560px;margin:auto}.word{font-size:32px}.muted{opacity:.6;font-size:16px}.meaning{white-space:pre-line}img{max-width:320px;max-height:240px;border-radius:8px}",
                "tmpls": [["name": "Card 1", "ord": 0, "did": NSNull(), "bqfmt": "", "bafmt": "", "qfmt": "<div class=word>{{Word}}</div><p>{{Sentence}}</p>",
                           "afmt": "{{FrontSide}}<hr id=answer><div class=muted>{{Phonetic}}</div><div class=meaning>{{Meaning}}</div><p>{{Picture}}</p><div class=muted>{{Source}}</div>"]],
            ] as [String: Any]]
            func deckInfo(_ id: Int, _ name: String) -> [String: Any] { ["id": id, "name": name, "mod": now, "usn": -1, "lrnToday": [0, 0], "revToday": [0, 0], "newToday": [0, 0], "timeToday": [0, 0], "collapsed": false, "browserCollapsed": false, "desc": "", "dyn": 0, "conf": 1, "extendNew": 0, "extendRev": 0] }
            let options: [String: Any] = ["1": ["id": 1, "name": "Default", "mod": 0, "usn": 0, "maxTaken": 60, "autoplay": true, "timer": 0, "replayq": true, "dyn": false,
                "new": ["bury": false, "delays": [1.0, 10.0], "initialFactor": 2500, "ints": [1, 4, 0], "order": 1, "perDay": 20], "rev": ["bury": false, "ease4": 1.3, "ivlFct": 1, "maxIvl": 36500, "perDay": 200, "hardFactor": 1.2],
                "lapse": ["delays": [10.0], "leechAction": 1, "leechFails": 8, "minInt": 1, "mult": 0]] as [String: Any]]
            try db.run("INSERT INTO col VALUES(1,?,?,?,11,0,0,0,?,?,?,?,'{}')", [now, now * 1000, now * 1000,
                try json(["nextPos": 1, "estTimes": true, "activeDecks": [1], "sortType": "noteFld", "timeLim": 0, "sortBackwards": false, "addToCur": true, "curDeck": 1, "newSpread": 0, "dueCounts": true, "curModel": "\(model)", "collapseTime": 1200]),
                try json(models), try json(["1": deckInfo(1, "Default"), "\(deck)": deckInfo(deck, "Luthier")]), try json(options)])
            func html(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: "\u{1F}", with: " ") }
            try db.transaction {
                for (i, c) in cards.enumerated() {
                    var picture = ""
                    if let data = c.picture {
                        let name = "luthier-\(Insecure.SHA1.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()).jpg"
                        if !media.values.contains(name) { media["\(files.count)"] = name; files.append(("\(files.count)", data)) }
                        picture = "<img src=\"\(name)\">"
                    }
                    let sum = Insecure.SHA1.hash(data: Data(c.term.text.utf8)).prefix(4).reduce(0) { $0 << 8 | Int($1) }
                    let tags = c.term.tags.map { $0.replacingOccurrences(of: " ", with: "_") }.joined(separator: " ")
                    let values = [html(c.term.text), html(c.phonetic), html(c.meaning), html(c.sentence), html(c.source), picture].joined(separator: "\u{1F}")
                    try db.run("INSERT INTO notes VALUES(?,?,?,?,-1,?,?,?,?,0,'')", [now * 1000 + i, "luthier:" + c.term.key, model, now, tags.isEmpty ? "" : " \(tags) ", values, c.term.text, sum])
                    try db.run("INSERT INTO cards VALUES(?,?,?,0,?,-1,0,0,?,0,0,0,0,0,0,0,0,'')", [now * 1000 + i, now * 1000 + i, deck, now, i + 1])
                }
            }
        }
        let zip = ZipWriter()
        zip.add("collection.anki2", try Data(contentsOf: file))
        zip.add("media", try JSONSerialization.data(withJSONObject: media))
        for (name, data) in files { zip.add(name, data) }
        try zip.finish().write(to: url, options: .atomic)
    }
}

/// Writes ZIP files without compression, which is all an Anki package needs.
final class ZipWriter {
    private var body = Data(), directory = Data(), count = 0
    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }

    private static func bytes(_ values: [(Int, Int)]) -> Data { Data(values.flatMap { v, n in (0..<n).map { UInt8(truncatingIfNeeded: v >> (8 * $0)) } }) }

    func add(_ name: String, _ data: Data) {
        let crc = Int(~data.reduce(~UInt32(0)) { Self.table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) }), n = name.utf8.count
        // Version, flags, method, time, date, checksum, both sizes, length of the name, no extra.
        let common = Self.bytes([(20, 2), (0x800, 2), (0, 2), (0, 2), (0x21, 2), (crc, 4), (data.count, 4), (data.count, 4), (n, 2), (0, 2)])
        directory += Self.bytes([(0x0201_4B50, 4), (20, 2)]) + common + Self.bytes([(0, 2), (0, 2), (0, 2), (0, 4), (body.count, 4)]) + Data(name.utf8)
        body += Self.bytes([(0x0403_4B50, 4)]) + common + Data(name.utf8) + data
        count += 1
    }

    func finish() -> Data { body + directory + Self.bytes([(0x0605_4B50, 4), (0, 4), (count, 2), (count, 2), (directory.count, 4), (body.count, 4), (0, 2)]) }
}
