import Foundation
import Testing
@testable import LuthierCore

@Test func versionsAreCompared() {
    #expect(Release.version(in: Data(#"{"tag_name":"v0.10.1","name":"x"}"#.utf8)) == "0.10.1")
    #expect(Release.version(in: Data(#"{"message":"Not Found"}"#.utf8)) == nil && Release.version(in: Data(#"{"tag_name":"beta"}"#.utf8)) == nil)
    #expect(Release.isNewer("0.10", than: "0.9.3") && Release.isNewer("0.4.2", than: "0.4.1") && Release.isNewer("1", than: "0.9"))
    #expect(!Release.isNewer("0.4.1", than: "0.4.1") && !Release.isNewer("0.5", than: "0.5.0") && !Release.isNewer("0.4", than: "0.4.1") && !Release.isNewer("", than: "0.4"))
}

/// Also leaves the files in LUTE_OUT, if that is given, so that Lute itself can read them in.
@MainActor @Test func exportsToLute() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "luthier-lute-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let s = try Store(folder: folder)
    try s.add(ImportedBook(book: Book(title: "Peep: a \"test\"/1"), pages: ["# One\nHe peeped \u{FFFC}in, and Piers saw a wand.", "\u{FFFC}", "Wands, wands. He couldn't peep."]))
    var french = Book(title: "Chat"); french.language = Language("fr")
    try s.add(ImportedBook(book: french, pages: ["Le chat dort."]))
    s.forms = ["peeped": "peep", "wands": "wand"]
    var peep = Term(text: "peep", status: .familiar); peep.translation = "偷看, \"瞥\"\n第二行"; peep.tags = ["a,b", "verb"]
    var wands = Term(text: "Wands", status: .known); wands.parent = "wand"
    var chat = Term(text: "chat", status: .new, language: Language("fr")); chat.translation = "猫"
    try s.save([peep, wands, chat, Term(text: "Piers", status: .ignored), Term(text: "could  n", status: .almost)])

    let files = Dictionary(uniqueKeysWithValues: s.luteFiles().map { ($0.name, $0.text) })
    #expect(Set(files.keys) == ["Words/English.csv", "Words/French.csv", "Books/English/Peep a test 1.txt", "Books/French/Chat.txt"])
    #expect(files["Books/English/Peep a test 1.txt"] == "One\nHe peeped in, and Piers saw a wand.\n---\nWands, wands. He couldn't peep.\n")
    let words = files["Words/English.csv"]!
    #expect(words.hasPrefix("language,term,translation,parent,status,tags\n"))
    #expect(words.contains("\"English\",\"peep\",\"偷看, \"\"瞥\"\"\n第二行\",\"\",\"3\",\"a b,verb\"\n"))
    #expect(words.contains("\"Wands\",\"\",\"wand\",\"W\"") && words.contains("\"Piers\",\"\",\"\",\"I\"") && words.contains("\"could n\""))
    // Forms come along with the word they are learned with.
    #expect(words.contains("\"peeped\",\"\",\"peep\",\"3\""))
    #expect(words.contains("\"wand\",\"\",\"\",\"W\""))
    #expect(files["Words/French.csv"]!.contains("\"French\",\"chat\",\"猫\",\"\",\"1\""))
    // Lute takes a list only if no word is in it twice.
    let twice = LuteExport.csv([.init(text: "Weg", status: .new), .init(text: "weg", status: .known)], language: Language("de"))
    #expect(twice.split(separator: "\n").count == 2)
    #expect(LuteExport.name(of: Language("zh-Hant")) == "Mandarin Chinese" && LuteExport.name(of: Language("nb")) == "Norwegian" && LuteExport.name(of: Language("fr")) == "French")

    let zip = LuteExport.pack(s.luteFiles())
    if let out = ProcessInfo.processInfo.environment["LUTE_OUT"] { try zip.write(to: URL(fileURLWithPath: out)) }
    let file = folder.appending(path: "x.zip")
    try zip.write(to: file)
    #expect(zip.count > 300)
}

/// Packs a copy of a whole library: LIBRARY is its folder, LUTE_ALL the file to write.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["LIBRARY"] != nil)) func exportsARealLibrary() throws {
    let env = ProcessInfo.processInfo.environment, s = try Store(folder: URL(fileURLWithPath: env["LIBRARY"]!))
    s.forms = try BuiltInDictionary(URL(fileURLWithPath: "Resources/dictionary.db")).forms()
    let start = Date.now, files = s.luteFiles(), zip = LuteExport.pack(files)
    print("LUTE", files.count, "files,", zip.count, "bytes,", Date.now.timeIntervalSince(start), "seconds;", s.terms.count, "words,", s.books.count, "books")
    if let out = env["LUTE_ALL"] { try zip.write(to: URL(fileURLWithPath: out)) }
}
