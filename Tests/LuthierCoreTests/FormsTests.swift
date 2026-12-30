import Foundation
import Testing
@testable import LuthierCore

/// Forms of one word, such as a noun and its plural, are learned as one.
@MainActor private func library(_ forms: [String: String] = ["wands": "wand", "wanded": "wand", "glasses": "glass", "woods": "wood"]) throws -> Store {
    let s = try Store(folder: FileManager.default.temporaryDirectory.appending(path: "luthier-forms-\(UUID().uuidString)"))
    s.forms = forms
    return s
}

@MainActor @Test func formsShareTheirStatus() throws {
    let s = try library()
    try s.save(Term(text: "wands", status: .seen))
    // Met for the first time, the others are already known to be the same word.
    #expect(s.term(for: "wand")?.status == .seen && s.term(for: "wanded")?.status == .seen && s.terms.count == 1)
    #expect(s.otherForms(of: "wand") == ["wands"] && s.otherForms(of: "wanded") == ["wand", "wands"])
    var t = s.draft("wand", text: "wand", language: .english)
    #expect(t.status == .seen)
    t.translation = "魔杖"; t.status = .almost
    try s.save(t)
    #expect(s.terms["wands"]?.status == .almost && s.meaning(of: s.terms["wands"]!) == "魔杖")
    // Writing a note on one of them changes nothing for the others, now or after starting again.
    var n = s.terms["wands"]!
    n.tags = ["magic"]
    try s.save(n)
    #expect(s.terms["wand"]?.status == .almost)
    try s.load()
    #expect(s.terms["wand"]?.status == .almost && s.terms["wands"]?.status == .almost)
    // Forgetting the form marked last doesn't set the other one back.
    n.status = .learned
    try s.save(n); try s.delete(terms: ["wands"])
    #expect(s.terms["wand"]?.status == .learned)
    try s.load()
    #expect(s.terms["wand"]?.status == .learned && s.term(for: "wands")?.status == .learned)
}

@MainActor @Test func aBaseFormJoinsAWordToAnother() throws {
    let s = try library([:])
    try s.save([Term(text: "tug", status: .almost), Term(text: "tugged", status: .new)])
    #expect(s.terms["tug"]?.status == .almost)
    var t = s.terms["tugged"]!
    t.parent = "Tug"
    try s.save(t)
    #expect(s.terms["tugged"]?.status == .almost && s.terms["tug"]?.status == .almost)
    t = s.terms["tug"]!; t.status = .known
    try s.save(t)
    #expect(s.terms["tugged"]?.status == .known)
    // Two that name each other are still one word, not an endless search.
    t = s.terms["tug"]!; t.parent = "tugged"
    try s.save(t)
    #expect(s.otherForms(of: "tug") == ["tugged"] && s.otherForms(of: "tugged") == ["tug"])
}

@MainActor @Test func someFormsStandAlone() throws {
    let s = try library()
    // "Wood" the name says nothing about "woods".
    try s.save(Term(text: "wood", status: .ignored))
    #expect(s.term(for: "woods") == nil && s.otherForms(of: "woods").isEmpty)
    // Its own base form keeps a word apart.
    try s.save(Term(text: "glass", status: .known))
    var t = s.draft("glasses", text: "glasses", language: .english)
    #expect(t.status == .known)
    t.parent = "glasses"
    try s.save(t)
    t.status = .new
    try s.save(t)
    #expect(s.terms["glass"]?.status == .known && s.terms["glasses"]?.status == .new && s.otherForms(of: "glasses").isEmpty)
    // Ignoring one form leaves the others as they are.
    try s.save(Term(text: "wand", status: .seen)); try s.save(Term(text: "wands", status: .familiar)); try s.save(Term(text: "wands", status: .ignored))
    #expect(s.terms["wand"]?.status == .familiar && s.terms["wands"]?.status == .ignored)
    try s.load()
    #expect(s.terms["wand"]?.status == .familiar)
}

/// Every order of saving, removing and joining leaves the same picture as starting again.
@MainActor @Test func formsStayTheSameAfterStartingAgain() throws {
    let words = ["wand", "wands", "wanded", "glass", "glasses", "wood", "woods", "stick"]
    for seed in 1...30 {
        let s = try library()
        var n = UInt64(seed) &* 0x9E3779B97F4A7C15
        func random(_ limit: Int) -> Int { n ^= n << 13; n ^= n >> 7; n ^= n << 17; return Int(n % UInt64(limit)) }
        for step in 1...40 {
            let word = words[random(words.count)]
            switch random(5) {
            case 0: try s.delete(terms: [word])
            case 1: var t = s.draft(word, text: word, language: .english); t.parent = ["", "stick", "wand", word][random(4)]; try s.save(t)
            case 2: try s.addKnown([word])
            default: var t = s.draft(word, text: word, language: .english); t.status = Status.allCases[random(7)]; try s.save(t)
            }
            let before = s.terms.mapValues(\.status)
            try s.load()
            #expect(s.terms.mapValues(\.status) == before, "seed \(seed), step \(step)")
        }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["PACKS"] != nil), arguments: ["en-fr", "de-en", "fr-zh-Hans", "ja-zh-Hans"]) func realPacks(_ id: String) throws {
    let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PACKS"]!), pack = try #require(DictionaryPack.all.first { $0.id == id })
    let clock = ContinuousClock(), start = clock.now, db = dir.appending(path: id + ".db")
    try pack.convert(dir.appending(path: "lexicon-\(id).jsonl.gz"), to: db)
    let size = try FileManager.default.attributesOfItem(atPath: db.path)[.size] as! Int
    var out = "== \(id) \(clock.now - start) \(size >> 20) MB\n"
    let d = try PackDictionary(db, pack: pack)
    let words = ["en-fr": ["trunk", "whispered", "go", "wand"], "de-en": ["Hexen", "Weg", "weg", "ging", "Schrank"], "fr-zh-Hans": ["chevaux", "murmurait", "asseoir", "vieille", "aller"], "ja-zh-Hans": ["食べ", "食べる", "魔法", "箒", "静か"]][id]!
    for w in words { out += "# \(w): " + d.lookup(w).map { e in "\(e.word) /\(e.phonetic)/ " + e.layout.groups.flatMap { g in g.chinese.map { "[\($0.label.isEmpty ? g.short : $0.label)] \($0.words.joined(separator: ", ")) (\($0.note))" } }.prefix(9).joined(separator: " ") }.joined(separator: " ## ") + "\n" }
    print(out)
}

@Test func packsAreMadeFromTheirSource() throws {
    let lines = [
        #"{"headword":"cheval","entries":[{"pos":"NOUN","gender":"m","pronunciation":{"ipa":["ʃə.val"]},"difficulty":{"score":1.2},"senses":[{"translations":["horse","to horse"],"definition":"","source":"wiktionary"},{"translations":["steed"],"source":"wn-wolf"}]}],"forms":["chevaux"]}"#,
        #"{"headword":"ne","entries":[{"pos":"ADV","difficulty":{"score":0.4},"senses":[{"translations":["not"],"source":"wiktionary"}]}],"forms":[]}"#,
    ]
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let text = Data(lines.joined(separator: "\n").utf8), packed = try (text as NSData).compressed(using: .zlib) as Data
    let gz = Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3]) + packed + Data(count: 8), db = dir.appending(path: "fr-en.db")
    try DictionaryPack.convert(gz, to: db)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["fr-en.db"])
    let pack = try #require(DictionaryPack.explaining(Language("fr"), in: .english)), d = try PackDictionary(db, pack: pack)
    let horse = try #require(d.lookup("Chevaux").first)
    #expect(horse.word == "cheval" && horse.isBase && horse.phonetic == "ʃə.val" && horse.layout.groups.first?.chinese.map(\.words) == [["horse"]] && horse.layout.groups.first?.chinese.first?.label == "n. m.")
    #expect(d.lookup("n’").map(\.word) == ["ne"] && d.lookup("maison").isEmpty)
    #expect(d.forms(among: ["fr|chevaux", "fr|cheval", "fr|x"]) == ["fr|chevaux": "fr|cheval"])
    #expect(d.known(among: ["fr|chevaux", "fr|n'", "fr|x"], upTo: 1) == ["fr|n'"])
    // A file that isn't the one expected is refused, and leaves nothing behind.
    let bad = dir.appending(path: "bad.gz"); try gz.write(to: bad)
    #expect(throws: DictionaryPack.Broken.self) { try pack.convert(bad, to: dir.appending(path: "bad.db")) }
    #expect(DictionaryPack.explaining(.english, in: Language("zh-Hans")) == nil && DictionaryPack.explaining(Language("ja"), in: Language("zh-Hant"))?.id == "ja-zh-Hant" && DictionaryPack.explaining(Language("sv"), in: .english) == nil)
}

@Test func japaneseEndingsLeadToTheWord() {
    #expect(PackDictionary.japaneseBases("読ん").contains("読む") && PackDictionary.japaneseBases("食べ").contains("食べる") && PackDictionary.japaneseBases("行っ").contains("行う") && PackDictionary.japaneseBases("泣い").contains("泣く") && PackDictionary.japaneseBases("高かっ").first == "高い" && PackDictionary.japaneseBases("聞こえ").contains("聞こえる"))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LIBRARY"] != nil)) @MainActor func realWordCounts() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.copyItem(at: URL(fileURLWithPath: ProcessInfo.processInfo.environment["LIBRARY"]!), to: folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    let s = try Store(folder: folder), clock = ContinuousClock()
    s.forms = try BuiltInDictionary(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/dictionary.db")).forms()
    let book = s.books.sorted { $0.title < $1.title }[0]
    var rows: [Store.WordRow] = []
    print("book", clock.measure { rows = s.wordRows(in: book.id, new: true) }, "again", clock.measure { _ = s.wordRows(in: book.id, new: true) }, "all", clock.measure { _ = s.wordRows(in: nil, new: true) }, "again", clock.measure { _ = s.wordRows(in: nil, new: true) }, "one", clock.measure { _ = s.occurrences(of: "wand") })
    let open = rows.filter { $0.isNew || $0.term.status.isLearning }.sorted { $0.count > $1.count }
    print(book.title, open.count, open.prefix(40).map { "\($0.term.text) \($0.count)" })
    for w in ["wand", "broomstick", "muttered", "Harry"] { print(w, s.occurrences(of: Tokenizer.key(w), in: book.id), s.occurrences(of: Tokenizer.key(w))) }
}

@MainActor @Test func wordsAreCountedInAllTheirForms() throws {
    let s = try library()
    var one = Book(title: "One"), two = Book(title: "Two"); one.id = "1"; two.id = "2"
    try s.add(ImportedBook(book: one, pages: ["He saw two wands and a wand. Wands glow. Then Rupert saw Rupert, and the glasses."]))
    try s.add(ImportedBook(book: two, pages: ["A wand here."]))
    #expect(s.occurrences(of: "wands", in: "1") == 3 && s.occurrences(of: "wand", in: "2") == 1 && s.occurrences(of: "wanded") == 4 && s.occurrences(of: "nothing") == 0)
    func row(_ word: String, in book: String?, new: Bool = true) -> Store.WordRow? { s.wordRows(in: book, new: new).first { $0.term.text == word } }
    // The base form stands for a word where it occurs, and names are left out.
    #expect(row("wand", in: "1")?.count == 3 && row("wands", in: "1") == nil && row("wand", in: nil)?.count == 4 && row("wand", in: "1")?.isNew == true)
    #expect(row("glasses", in: "1")?.count == 1 && row("rupert", in: "1") == nil && row("wand", in: "1", new: false) == nil)
    try s.save(Term(text: "wands", status: .seen))
    #expect(row("wands", in: "1", new: false)?.count == 3 && row("wand", in: "1") == nil && s.savedForms(of: "wand") == ["wands"])
    s.forms["ruperts"] = "rupert"; s.forms["rupert"] = "wand"
    #expect(s.occurrences(of: "rupert", in: "1") == 2 && s.occurrences(of: "wands", in: "1") == 3)
    // Separated, it counts by itself.
    var t = Term(text: "wands", status: .seen); t.parent = "wands"
    try s.save(t)
    #expect(s.occurrences(of: "wands", in: "1") == 2 && s.occurrences(of: "wand", in: "1") == 1)
    try s.delete(book: "2")
    #expect(s.occurrences(of: "wand") == 1 && row("wand", in: nil)?.count == 1)
}
