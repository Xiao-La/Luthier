import Foundation
import Testing
@testable import LuthierCore

private func words(_ s: String) -> [String] { Tokenizer.tokens(in: s).map(\.key) }
private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: "luthier-\(UUID().uuidString)") }

@Test func wordsKeepApostrophesButNotPossessives() {
    #expect(words("'He couldn’t find Dudley's o'clock,' said Mr Dursley.") == ["he", "couldn't", "find", "dudley", "o'clock", "said", "mr", "dursley"])
    #expect(words("open-mouthed café") == ["open", "mouthed", "café"])
}

@Test func sentenceAroundAWord() {
    let text = "Mr. Dursley hummed. 'They were whispering!' he said. Then he left."
    #expect(Tokenizer.sentence(in: text, at: 5) == "Mr. Dursley hummed.")
    #expect(Tokenizer.sentence(in: text, at: 32) == "'They were whispering!' he said.")
}

@Test func htmlBecomesParagraphs() {
    let html = "<html><head><title>x</title></head><body><h1>Chapter<br/>One</h1><p>Tom &amp; <i>Je</i>rry&#8217;s</p><!-- no --><p>\n </p><div>Two\nlines</div></body></html>"
    #expect(HTMLText.paragraphs(html).map { Markup.strip($0).text } == ["# Chapter One", "Tom & Jerry’s", "Two lines"])
}

@Test func contentsNameChapters() {
    #expect(Epub.titled(["1", "Text."], "Chapter 1") == ["# 1", "Text."])
    #expect(Epub.titled(["Text goes on."], "One") == ["# One", "Text goes on."])
    #expect(Epub.titled(["# A", "Text."], "One") == ["# A", "Text."])
}

@Test func chapterNumbersStayCapital() {
    #expect(Headings.chapters(in: ["# CHAPTER IV\n# THE CIVIC MIX"]) == [Chapter(page: 1, title: "Chapter IV: The Civic Mix")])
}

@Test func pagesBreakAtHeadingsAndLength() {
    let long = Array(repeating: "One two three four five.", count: 30).joined(separator: " ")
    let pages = BookImport.paginate(["# A", long, long, "# B", "End."])
    #expect(pages.count == 2)
    #expect(pages.last == "# B\nEnd.")
    let split = BookImport.paginate([Array(repeating: "One two three four five.", count: 200).joined(separator: " ")])
    #expect(split.count == 4)
}

@Test func findsChapters() {
    #expect(Headings.chapters(in: ["— CHAPTER ONE —\nThe Boy Who Lived\nMr Dursley was proud.", "Nothing here.", "# Two\nText."])
        == [Chapter(page: 1, title: "Chapter One: The Boy Who Lived"), Chapter(page: 3, title: "Two")])
}

@MainActor @Test func wordsAndPhrasesAreSaved() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try Store(folder: dir)
    var t = Term(text: "Broad Daylight", status: .familiar)
    t.translation = "光天化日"
    t.tags = ["a", "b"]
    try store.save([t, Term(text: "couldn", status: .known)])
    #expect(store.tokens(in: "in broad daylight, broad").map(\.key) == ["in", "broad daylight", "broad"])
    #expect(store.term(for: "couldn't")?.status == .known)
    #expect(try Store(folder: dir).terms["broad daylight"]?.tags == ["a", "b"])
    try store.delete(terms: ["broad daylight"])
    #expect(store.tokens(in: "broad daylight").count == 2)
    #expect(try Store(folder: dir).terms.count == 1)
}

@MainActor @Test func mergeKeepsTheNewerSide() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try Store(folder: dir)
    var old = Term(text: "wand", status: .new)
    old.updated = Date(timeIntervalSince1970: 1000)
    var book = Book(title: "B")
    book.id = "x"; book.lastRead = Date(timeIntervalSince1970: 1000)
    let item = ImportedBook(book: book, pages: ["The wand wand.", "Two."])
    #expect(try store.merge(books: [item], terms: [old]) == .init(books: 1, terms: 1))
    #expect(store.coverage(of: "x").learning[0] == 2)
    #expect(store.coverage(of: "x").unknown == 2)
    try store.save(Term(text: "wand", status: .known))
    var mine = store.books[0]
    mine.page = 2; mine.lastRead = .now
    try store.update(mine)
    #expect(try store.merge(books: [item], terms: [old]) == .init(books: 0, terms: 0))
    #expect(store.terms["wand"]?.status == .known)
    #expect(store.books[0].page == 2)
    #expect(store.examples(of: "wand").map(\.sentence) == ["The wand wand."])
    // Something you deleted doesn't come back.
    try store.delete(terms: ["wand"])
    try store.delete(book: "x")
    #expect(try store.merge(books: [item], terms: [old]) == .init(books: 0, terms: 0))
}

@Test func youdaoAnswers() {
    let json = ##"{"ec":{"word":[{"ukphone":"a","usphone":"b","prototype":"whisper","trs":[{"tr":[{"l":{"i":["n. 低语"]}}]},{"tr":[{"l":{"i":["v. ",{"#text":"whisper"}," 的现在分词"]}}]}],"return-phrase":{"l":{"i":"whispering"}}}]}}"##
    let e = Youdao.parse(Data(json.utf8))
    #expect(e?.senses == ["n. 低语", "v. whisper 的现在分词"])
    #expect(e?.word == "whispering")
    #expect(Youdao.parse(Data("{}".utf8)) == nil)
    #expect(Youdao.parseTranslation(#"<ul id="translateResult"> <li>他说&amp;笑。</li> </ul>"#) == "他说&笑。")
}

private let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources")

@Test func stylesAndPicturesSurviveImport() {
    let html = "<p>He was <i>very</i> <span class='b'>angry</span>.</p><p><img src='a.jpg'/></p><p><em>All of it.</em> Next.</p>"
    let marked = HTMLText.paragraphs(html, bolds: HTMLText.classes(in: ".b, p.x { color: red; font-weight: bold }", with: "font-weight:\\s*bold")) { $0 }
    let b = ImportedBook(book: Book(title: "T"), pages: [marked.joined(separator: "\n")])
    #expect(b.pages == ["He was very angry.\n\u{FFFC}\nAll of it. Next."])
    #expect(b.spans[0] == [Span(start: 7, length: 4, kind: .italic), Span(start: 12, length: 5, kind: .bold), Span(start: 19, length: 1, kind: .image, name: "a.jpg"), Span(start: 21, length: 10, kind: .italic)])
}

@Test func namesAreToldApart() {
    let names = Names.find(in: ["Then Harry saw Hogwarts. Owls flew. The owls sang to Mr. Dursley, and THEY left. Suddenly Harry woke on Tuesday."])
    #expect(names == ["harry", "hogwarts", "mr", "dursley", "tuesday"])
}

@Test func typeFitsTheWindow() {
    let small = Typography(width: 760, height: 480), laptop = Typography(width: 1280, height: 720), big = Typography(width: 2560, height: 1330), portrait = Typography(width: 820, height: 1100)
    #expect(small.columns == 1 && portrait.columns == 1 && laptop.columns == 2 && big.columns == 2)
    #expect(small.size < big.size && big.size <= 25)
    for t in [small, laptop, big, portrait] {
        let characters = t.columnWidth / (t.size * Typography.letter)
        #expect((40...70).contains(characters), "\(characters)")
        #expect(t.left >= 0 && t.top >= 0 && t.x(ofColumn: t.columns - 1) + t.columnWidth <= t.left * 2 + t.columnWidth * 2 + t.gap)
    }
    // Larger type needs the whole width, so the second column goes.
    #expect(Typography(width: 1280, height: 720, preference: .init(size: 1.6)).columns == 1)
}

@MainActor @Test func sectionsMarksSearchAndTime() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try Store(folder: dir)
    let item = ImportedBook(book: Book(title: "B"), pages: ["Before.", "# One\nIt’s a wand.", "More text.", "# Two\nEnd."], images: ["p": Data([1])], cover: Data([2]))
    try store.add(item)
    let book = store.books[0], s = store.section(of: book, page: 3)
    #expect(s.first == 2 && s.last == 3 && s.title == "One" && s.text == "# One\nIt’s a wand.\nMore text.")
    #expect(s.page(at: s.position(of: 3, offset: 2)) == (3, 2))
    #expect(store.section(of: book, page: 1).last == 1)
    #expect(store.section(of: book, page: 3, limit: 1).first == 3)
    #expect(store.image("p", in: book.id) == Data([1]) && store.cover(of: book.id) == Data([2]))
    let found = store.search("it's A", in: book.id)
    #expect(found.count == 1 && found[0].page == 2 && found[0].offset == 6 && found[0].after == " wand.")
    #expect(store.search("one", in: book.id)[0].before == "")
    #expect(Store.wholeWords("a mind that sh") == "a mind that" && Store.wholeWords("r mind that", cutAtStart: true) == "mind that" && Store.wholeWords("兔子洞") == "兔子洞")
    var m = Mark(book: book.id, page: 2, offset: 6, length: 4, text: "It’s")
    try store.save(m)
    m.note = "hm"
    try store.save(m)
    #expect(store.marks(in: book.id).map(\.note) == ["hm"])
    #expect(Export.markdown(store.marks(in: book.id), of: book).contains("> It’s\n\nPage 2\n\nhm"))
    try store.delete(mark: m.id)
    #expect(store.marks(in: book.id).isEmpty)
    let day = 86400.0
    for back in [0.0, 1, 2, 4] { try store.addReading(book: book.id, seconds: 200, words: 600, on: Date.now - back * day) }
    try store.addReading(book: book.id, seconds: 100, words: 300)
    #expect(store.readingDays().count == 4 && store.readingDays().last?.words == 900)
    #expect(Store.streak(store.readingDays()) == 3)
    #expect(abs(store.readingSpeed()! - 180) < 0.1)
}

@MainActor @Test func picturesForWords() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try Store(folder: dir)
    try store.setPicture(Data([1]), for: Term(text: "owl", status: .new))
    var plural = Term(text: "owls", status: .new)
    plural.parent = "Owl"
    var owl = store.terms["owl"]!
    owl.translation = "猫头鹰"
    try store.save([plural, owl])
    #expect(store.pictureKey(for: plural) == "owl" && store.meaning(of: plural) == "猫头鹰")
    #expect(try Store(folder: dir).picture(for: "owl") == Data([1]))
    try store.setPicture(nil, for: owl)
    #expect(try Store(folder: dir).pictured.isEmpty)
    let page = #"<a class="iusc" m="{&quot;murl&quot;:&quot;http://x.com/a.jpg&quot;,&quot;turl&quot;:&quot;https://t.net/th?id=1&amp;pid=2&quot;,&quot;t&quot;:&quot;Owl&quot;}">"#
    #expect(Pictures.parseBing(page).map(\.thumbnail.absoluteString) == ["https://t.net/th?id=1&pid=2"])
}

@MainActor @Test func olderLibrariesAreUpgraded() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    do {
        let db = try Database(path: dir.appending(path: "library.db").path)
        for sql in ["CREATE TABLE book(id TEXT PRIMARY KEY, title TEXT NOT NULL, author TEXT NOT NULL, source TEXT NOT NULL, added REAL NOT NULL, page INTEGER NOT NULL, pages INTEGER NOT NULL, words INTEGER NOT NULL, read_at REAL, finished INTEGER NOT NULL, archived INTEGER NOT NULL, updated REAL NOT NULL, deleted INTEGER NOT NULL DEFAULT 0)",
                    "CREATE TABLE page(book TEXT NOT NULL, n INTEGER NOT NULL, text TEXT NOT NULL, read_at REAL, PRIMARY KEY(book, n))",
                    "CREATE TABLE book_word(book TEXT NOT NULL, word TEXT NOT NULL, n INTEGER NOT NULL, PRIMARY KEY(book, word)) WITHOUT ROWID",
                    "INSERT INTO book VALUES('a','Old','','',1,1,1,4,NULL,0,0,1,0)", "INSERT INTO page VALUES('a',1,'We saw Harry there.',NULL)",
                    "INSERT INTO book_word VALUES('a','we',1),('a','saw',1),('a','harry',1),('a','there',1)", "PRAGMA user_version=1"] { try db.run(sql) }
    }
    let store = try Store(folder: dir)
    #expect(store.names(in: "a") == ["harry"])
    #expect(store.coverage(of: "a").known == 1 && store.coverage(of: "a").unknown == 3)
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.appending(path: "Backups").path).count == 1)
}

@Test func builtInDictionary() throws {
    let d = try BuiltInDictionary(resources.appending(path: "dictionary.db"))
    #expect(d.lookup("Went").map(\.word) == ["go"])
    #expect(d.lookup("gossiped").last?.word == "gossip")
    #expect(d.lookup("upside down").first?.chinese.isEmpty == false)
    #expect(d.lookup("zzqxv").isEmpty)
    let common = Set(d.common(3000))
    #expect(common.isSuperset(of: ["the", "went", "were", "didn", "children", "house", "houses"]) && !common.contains("cloak"))
}

@Test func sampleBookOpens() throws {
    let b = try BookImport.read(resources.appending(path: "Alice.epub"))
    #expect(b.book.title == "Alice’s Adventures in Wonderland" && b.chapters.count == 12)
    #expect(b.chapters[0].title == "Chapter I.: Down the Rabbit-Hole" || b.chapters[0].title == "Chapter I: Down the Rabbit-Hole", "\(b.chapters[0].title)")
    #expect(b.spans.values.joined().contains { $0.kind == .italic })
}

@Test func ankiPackage() throws {
    var t = Term(text: "tawny owl", status: .new)
    t.tags = ["bird life"]
    let url = ProcessInfo.processInfo.environment["APKG"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory.appending(path: "\(UUID()).apkg")
    try Export.anki([Card(term: t, meaning: "灰林鸮", phonetic: "ˈtɔːni", sentence: "A large <b> tawny owl.", source: "HP1", picture: Data([1, 2, 3]))], to: url)
    let zip = try ZipArchive(Data(contentsOf: url))
    #expect(try zip.read("0") == Data([1, 2, 3]))
    #expect(try zip.read("media").count > 10)
}

// The rest needs things that are only on some Macs; without them there is nothing to check.
@Test func installedDictionaries() throws {
    for d in AppleDictionary.installed() where d.covers(.english) {
        let clock = ContinuousClock(), start = clock.now
        let html = try d.lookup("cloak").joined()
        print("dictionary", d.id, d.name, clock.now - start, html.count)
        #expect(!html.isEmpty && !html.contains("x-dictionary:"), "\(d.name)")
        #expect(try d.lookup("zzqxv").isEmpty)
        if d.name == "Collins" {
            for w in ["whispering", "hurried", "colour", "open-mouthed", "run"] { #expect(try !d.lookup(w).isEmpty, "\(w)") }
            #expect(try d.lookup("whispering").joined().contains("低声说"))
        }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["EPUB"] != nil)) func opensARealEpub() throws {
    let b = try BookImport.read(URL(fileURLWithPath: ProcessInfo.processInfo.environment["EPUB"]!))
    print(b.images.count, "pictures", b.cover?.count ?? 0, b.spans.count, "styled pages", b.names.count, "names", b.names.sorted().prefix(20)); print(b.book.title, "|", b.book.author, "|", b.pages.count, b.book.wordCount, b.chapters.prefix(12).map(\.title))
    #expect(b.pages.count > 1)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["LUTE_DB"] != nil)) func readsLute() throws {
    let dir = folder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let clock = ContinuousClock(), start = clock.now
    let c = try LuteImport.read(path: ProcessInfo.processInfo.environment["LUTE_DB"]!)
    let store = try Store(folder: dir)
    let r = try store.merge(books: c.books, terms: c.terms, pictures: c.pictures)
    print("lute", r, c.pictures.count, "pictures", c.dictionaries, clock.now - start)
    for b in store.books { print(b.title, b.page, b.pageCount, b.wordCount, store.coverage(of: b.id), store.chapters(of: b.id).count) }
    #expect(r.books == c.books.count)
}

@Test func dictionarySensesAreTidied() {
    #expect(BuiltInDictionary.senses("imp. & p. p. of Wonder\na. Having performed wonders; able to perform wonderful\nthings.\ns. low") == ["a. Having performed wonders; able to perform wonderful things.", "a. low"])
    #expect(BuiltInDictionary.senses("v fall\nn a drop") == ["v. fall", "n. a drop"])
}

// MARK: Languages

private func split(_ s: String, _ tag: String) -> [String] { Tokenizer.tokens(in: s, language: Language(tag)).map(\.key) }

@Test func languagesSplitTheirOwnWay() {
    #expect(split("L’homme d’aujourd’hui n’a qu’un chat.", "fr") == ["fr|l'", "fr|homme", "fr|d'", "fr|aujourd'hui", "fr|n'", "fr|a", "fr|qu'", "fr|un", "fr|chat"])
    #expect(split("Harry’s Haus", "de") == ["de|harry's", "de|haus"])
    #expect(split("IŞIK İyi", "tr") == ["tr|ışık", "tr|iyi"])
    #expect(split("小明昨天在图书馆借了三本书。", "zh-Hans").contains("zh|图书馆"))
    #expect(split("吾輩は猫である。", "ja") == ["ja|吾輩", "ja|は", "ja|猫", "ja|で", "ja|ある"])
    #expect(split("學而時習之", "lzh").count == 5)
    #expect(split("ฉันชอบอ่านหนังสือ", "th").count == 4)
    // Positions still point at the word.
    let text = "Il mange l’herbe." as NSString
    #expect(Tokenizer.tokens(in: text as String, language: Language("fr")).map { text.substring(with: $0.range) } == ["Il", "mange", "l’", "herbe"])
}

@Test func sentencesInOtherLanguages() {
    func parts(_ s: String, _ tag: String) -> [String] { Tokenizer.sentences(in: s, language: Language(tag)).map { (s as NSString).substring(with: $0).trimmingCharacters(in: .whitespaces) } }
    #expect(parts("猫です。「はい。」と言った。", "ja") == ["猫です。", "「はい。」", "と言った。"])
    #expect(parts("M. Swann dort. Il rêve.", "fr") == ["M. Swann dort.", "Il rêve."])
    #expect(parts("Er kam z. B. Montag. Dann ging er.", "de") == ["Er kam z. B. Montag.", "Dann ging er."])
    #expect(parts("ماذا قال؟ لا أعلم.", "ar").count == 2)
}

@Test func languagesAreRecognised() {
    #expect(Language.detect("Longtemps, je me suis couché de bonne heure. Parfois mes yeux se fermaient si vite.", declared: "en") == Language("fr"))
    #expect(Language.detect("吾輩は猫である。名前はまだ無い。") == Language("ja"))
    #expect(Language.detect("Gallia est omnis divisa in partes tres", declared: "la") == Language("la"))
    #expect(Language.detect("", declared: "zh-TW") == Language("zh-Hant"))
    #expect(Language.normalized("eng") == .english && Language.normalized("en-GB") == .english && Language.normalized("no") == Language("nb"))
    #expect(Language.named("Mandarin Chinese") == Language("zh-Hans") && Language.named("French") == Language("fr") && Language.named("Klingon") == nil)
}

@Test func readingsAndBaseForms() {
    #expect(Language("zh-Hans").reading(of: "图书馆")?.hasPrefix("tú") == true)
    #expect(Language("ja").reading(of: "猫") == "ねこ" && Language("ja").reading(of: "ねこ") == nil)
    #expect(Language("ru").reading(of: "дом") == "dom" && Language.english.reading(of: "house") == nil)
    #expect(Language("fr").baseForm(of: "chevaux", in: "Les chevaux étaient partis.") == "cheval")
}

@Test @MainActor func wordsBelongToTheirLanguage() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), store = try Store(folder: folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    let fr = Language("fr"), zh = Language("zh-Hans")
    try store.save([Term(text: "chat", status: .known), Term(text: "Tout à coup", status: .new, language: fr), Term(text: "二十余年", status: .new, language: zh), Term(text: "well-known", status: .new)])
    #expect(store.term(for: "chat") != nil && store.term(for: "fr|chat") == nil)
    #expect(store.tokens(in: "Tout à coup, un chat", language: fr).map(\.key) == ["fr|tout à coup", "fr|un", "fr|chat"])
    #expect(store.tokens(in: "a well-known cat").map(\.key) == ["a", "well-known", "cat"])
    let text = "别了二十余年的故乡"
    #expect(store.tokens(in: text, language: zh).contains { $0.key == "zh|二十余年" && (text as NSString).substring(with: $0.range) == "二十余年" })
    #expect(store.tokens(in: text, language: zh).map { (text as NSString).substring(with: $0.range) }.joined() == text)
    var book = Book(title: "Chat"); book.language = fr
    try store.add(ImportedBook(book: book, pages: ["Le chat dort. Tout à coup, il mange."]))
    #expect(store.examples(of: "fr|chat").map(\.sentence) == ["Le chat dort."] && store.examples(of: "chat").isEmpty)
    #expect(store.examples(of: "fr|tout à coup").count == 1)
    #expect(store.coverage(of: book.id).unknown == 8)
    try store.setLanguage(.english, of: store.books[0])
    #expect(store.coverage(of: book.id).known == 1)
    let again = try Store(folder: folder)
    #expect(again.books[0].language == .english && again.terms["fr|tout à coup"]?.language == fr && again.languages == [.english])
}

@Test func wiktionaryIsRead() {
    let json = #"{"fr":[{"partOfSpeech":"Noun","language":"French","definitions":[{"definition":"<style>.a{b:c}</style><a>plural</a> of <span class=\"form-of-definition-link\"><i lang=\"fr\"><a href=\"/wiki/cheval\">cheval</a></i></span>"},{"definition":""}]}],"en":[]}"#
    let e = Wiktionary.parse(Data(json.utf8), code: "fr")
    #expect(e.count == 1 && e[0].senses == ["plural of cheval"] && e[0].base == "cheval")
    #expect(Wiktionary.parse(Data(json.utf8), code: "de").isEmpty)
}

@Test func booksInOtherLanguages() throws {
    guard let folder = ProcessInfo.processInfo.environment["LANGS"] else { return }
    for url in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil) where url.pathExtension == "txt" {
        let b = try BookImport.read(url)
        print("LANG", b.book.title, b.book.language.tag, b.book.wordCount, b.names.sorted(), b.chapters.map(\.title))
    }
}

/// Uses whatever is installed on this Mac.
@Test func installedDictionariesInOtherLanguages() throws {
    for d in AppleDictionary.installed() {
        for (tag, word) in [("zh-Hans", "故乡"), ("fr", "maison"), ("de", "Haus"), ("ja", "猫"), ("es", "casa")] where !d.languages.isEmpty && d.covers(Language(tag)) {
            let n = try d.lookup(word, language: Language(tag)).joined().count
            print("INSTALLED", d.name, tag, word, n)
        }
    }
}

@Test func youdaoIsSetLikeTheBuiltInDictionary() {
    let json = #"{"ec":{"word":[{"ukphone":"tʌɡ","prototype":"tug","return-phrase":{"l":{"i":"tugged"}},"trs":[{"tr":[{"l":{"i":["v. （用力地）拉，拖；穿（衣服）（tug 的过去式和过去分词）"]}}]},{"tr":[{"l":{"i":["n.  （Tug）塔格（人名）"]}}]}]}]},"ee":{"word":{"return-phrase":{"l":{"i":"tug"}},"trs":[{"pos":"v.","tr":[{"l":{"i":"pull hard"},"exam":{"i":{"f":{"l":[{"i":"he tugged at the rope"}]}}}}]}]}},"pic_dict":{"pic":[{"image":"https://a.b/c.png?"}]}}"#
    let e = Youdao.parse(Data(json.utf8)), l = e?.layout
    #expect(l?.groups.map(\.part) == ["verb"] && l?.groups.first?.chinese.first?.words == ["（用力地）拉", "拖", "穿（衣服）"])
    #expect(l?.groups.first?.english == [.init(text: "pull hard", example: "he tugged at the rope")])
    #expect(l?.forms == ["past tense and past participle of tug"] && l?.fields.first?.name == "人名" && e?.pictures.count == 1)
}

@Test func pictureWords() throws {
    let d = try BuiltInDictionary(URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/dictionary.db"))
    #expect(d.pictureSearches(for: "peeped", as: "verb").first == .init(label: "look quickly and secretly", words: ["person peeping", "peep look quickly and secretly"]))
    #expect(d.pictureSearches(for: "furious", as: "adjective").first?.words == ["furious extremely angry"])
    #expect(d.pictureSearches(for: "bludgeon", as: "noun").first?.words == ["bludgeon", "bludgeon thick heavy stick used as a weapon"])
    let trunk = d.pictureSearches(for: "trunk", as: "noun")
    #expect(trunk.prefix(2).map(\.label) == ["thick main stem of a tree", "space at the back of a car"] && trunk[1].words.count == 1)
    #expect(d.pictureSearches(for: "zzqxv", as: nil).isEmpty)
    // One of each in turn, and nothing twice.
    func r(_ n: String) -> Pictures.Result { let u = URL(string: "https://a.b/" + n)!; return .init(thumbnail: u, full: u, title: n) }
    #expect(Pictures.mixed([[r("a"), r("b")], [r("a"), r("c"), r("d")]]).map(\.title) == ["a", "b", "c", "d"])
    #expect(Pictures.market(.english).map(\.value) == ["en-US", "en", "US", "1"] && Pictures.market(Language("fr")).first?.value == "fr-FR")
    #expect(Pictures.isForeign("Trunk技术", to: .english) && !Pictures.isForeign("Trunk技术", to: Language("zh-Hans")) && !Pictures.isForeign("Élan", to: .english))
}

@Test func builtInEntryLayout() throws {
    let l = EntryLayout(chinese: ["n. 跑, 赛跑, (跑步的)路程, 跑", "vi. 跑", "vt. 使跑", "run的过去式和过去分词", "[计] 运行"],
                        english: BuiltInDictionary.senses("n a regular trip\nv. t. To move quickly; as, he ran to\nMr. Smith. -- opposed to walk.\nimp. of Run\nstill skipped\nn. (physics) a thing\nn. See Go."))
    #expect(l.forms == ["past tense and past participle of run"])
    #expect(l.groups.map(\.part) == ["noun", "verb"])
    #expect(l.groups[0].chinese == [.init(label: "", words: ["跑", "赛跑", "(跑步的)路程"])])
    #expect(l.groups[0].english == [.init(text: "a regular trip"), .init(field: "physics", text: "a thing")])
    #expect(l.groups[1].chinese.map(\.label) == ["vi.", "vt."])
    #expect(l.groups[1].english == [.init(text: "To move quickly", example: "he ran to Mr. Smith. – opposed to walk.")])
    #expect(l.fields == [.init(name: "计", words: ["运行"])])
    #expect(EntryLayout.phonetic("ˈbjuːtiful") == "ˈbjuːtɪfʊl")
    #expect(EntryLayout.phonetic("ˈdeizi") == "ˈdeɪzi")
    #expect(["liːd. led", "liv.laiv", ".kjuəriˈɒsiti", "ˈk\\\\\\\\ːtsi", "ˈəjvədrɑːft; (?@) -dræft", "ˈriəlaizˌˈriː-", "^ɔd", "gou"].map(EntryLayout.phonetic) == ["liːd, led", "lɪv, laɪv", "ˌkjʊərɪˈɒsɪti", "ˈkɜːtsi", "ˈəʊvədrɑːft", "ˈrɪəlaɪz", "ɡɒd", "ɡəʊ"])
    var t = Meanings.toggle("跑", in: "")
    t = Meanings.toggle("赛跑", in: t); t = Meanings.toggle("a trip, by bus or train", in: t)
    #expect(t == "跑, 赛跑\na trip, by bus or train")
    #expect(Meanings.contains("跑", in: t) && !Meanings.contains("赛", in: t))
    t = Meanings.toggle("跑", in: t)
    #expect(t == "赛跑\na trip, by bus or train")
    #expect(Meanings.toggle("赛跑", in: Meanings.toggle("a trip, by bus or train", in: t)) == "")
    // Every entry of the real dictionary can be laid out, and nothing the reader needs is lost.
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Resources"), d = try BuiltInDictionary(resources.appending(path: "dictionary.db"))
    // What a reader most likely means comes first.
    #expect(["fell", "saw", "went", "glasses", "better", "feeling", "leaves"].map { d.lookup($0).map(\.word) } == [["fall", "fell"], ["see", "saw"], ["go"], ["glasses", "glass"], ["better", "good"], ["feeling", "feel"], ["leaves", "leaf", "leave"]])
    #expect(["blisters", "twitched", "tugged"].map { d.lookup($0).map(\.word) } == [["blister"], ["twitch"], ["tug"]] && d.lookup("wings").map(\.word) == ["wing", "wings"] && d.lookup("trunks").map(\.word) == ["trunk", "trunks"])
    #expect(d.lookup("leaves", as: "verb").map(\.word) == ["leave", "leaf", "leaves"])
    #expect(d.lookup("wound", as: "noun").map(\.forms.count) == [0, 1])
    #expect(d.phonetic(of: "fell") == "fel" && d.phonetic(of: "went") == "went")
    #expect(d.lookup("went")[0].forms == ["past tense of go"])
    // The sentence decides between a word and a form of another.
    func first(_ word: String, _ sentence: String) -> [String] { d.lookup(word, as: PartOfSpeech.of(word, in: sentence)).prefix(1).flatMap { [$0.word, $0.layout.groups[0].part] } }
    #expect(first("wound", "The wound on his arm would not heal.") == ["wound", "noun"])
    let two = "  He had wound the clock. He had wound it, and the wound on his hand hurt."
    let place = Tokenizer.sentence(around: 51, in: two)
    #expect((two as NSString).substring(with: NSRange(location: 51, length: 5)) == "wound" && place.text.hasPrefix("He had wound it"))
    #expect(PartOfSpeech.of("wound", in: place.text, at: place.offset) == "noun")
    #expect(PartOfSpeech.of("wound", in: place.text) == "verb")
    #expect(first("saw", "She saw a white rabbit.") == ["see", "verb"])
    #expect(first("still", "The door was still locked.") == ["still", "adverb"])
    #expect(first("fell", "Either the well was very deep, or she fell very slowly.") == ["fall", "verb"])
    #expect(!d.lookup("lie").flatMap(\.layout.groups).flatMap(\.english).contains { $0.text.contains("Norwegian") })
    let words = d.common(6000), parts = 8
    DispatchQueue.concurrentPerform(iterations: parts) { n in
        for i in stride(from: n, to: words.count, by: parts) {
            for e in d.lookup(words[i]) {
                let l = e.layout
                if l.groups.isEmpty && l.forms.isEmpty && l.fields.isEmpty { Issue.record("Nothing left of \(words[i]): \(e.chinese) \(e.english)") }
            }
        }
    }
}

/// Prints entries as they are shown, for reading through: WORDS="fell curiosity" Scripts/test.sh
@Test func printEntries() throws {
    guard let words = ProcessInfo.processInfo.environment["WORDS"] else { return }
    let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../Resources"), d = try BuiltInDictionary(resources.appending(path: "dictionary.db"))
    for w in words.split(separator: words.contains(",") ? "," : " ") {
        print("=== \(w)")
        for e in d.lookup(String(w), as: nil) {
            print("  \(e.word) /\(e.phonetic)/ \(e.rank ?? 0) \(e.forms)")
            for g in e.layout.groups { print("   \(g.short)", g.chinese.map { $0.label + $0.words.joined(separator: " | ") }); for m in g.english.prefix(4) { print("      -", m.field.isEmpty ? "" : "[\(m.field)]", m.text, m.example.isEmpty ? "" : "  e.g. " + m.example) } }
            for f in e.layout.fields { print("   [\(f.name)]", f.words.joined(separator: " | ")) }
        }
    }
}

@Test @MainActor func sentencesToRecallWordsBy() throws {
    let folder = folder(), store = try Store(folder: folder)
    defer { try? FileManager.default.removeItem(at: folder) }
    store.forms = ["owls": "owl"]
    var book = Book(title: "A"), other = Book(title: "B")
    book.pageCount = 2; other.pageCount = 1
    try store.add(ImportedBook(book: book, pages: ["# The Owl\nOwls! An owl watched the other owls from the old roof. The cat hummed quietly on a wall. It was a drill.", "He came round the bend at last."]))
    try store.add(ImportedBook(book: other, pages: ["A cat slept all day in the warm sun."]))
    func term(_ s: String, _ status: Status, _ day: Double) -> Term { var t = Term(text: s, status: status); t.created = Date(timeIntervalSince1970: day * 86400); return t }
    try store.save([term("owl", .new, 3), term("hummed", .almost, 1), term("drill", .known, 5), term("roof", .ignored, 5), term("came round", .new, 2), term("gone", .new, 9)])
    let section = store.section(of: store.books[0], page: 1), tokens = store.tokens(in: section.text)
    let all = store.recalls(in: section, tokens: tokens)
    // The heading and the shout say too little; both forms are left out; what is known isn't asked.
    #expect(all.map(\.text) == ["owl", "hummed", "came round"])
    #expect(all[0].sentence == "An owl watched the other owls from the old roof." && all[0].gaps == [NSRange(location: 3, length: 3), NSRange(location: 25, length: 4)])
    #expect(store.recalls(in: section, tokens: tokens, limit: 2).map(\.text) == ["owl", "came round"])
    #expect(store.recalls(of: [term("gone", .new, 9), term("cat", .new, 9)], in: other.id).map(\.sentence) == ["A cat slept all day in the warm sun."])
    #expect(store.recalls(of: [term("cat", .new, 9)], in: book.id).map(\.sentence) == ["The cat hummed quietly on a wall."])
    // A shorter sentence is easier to take in than the first one here.
    let long = "The fox " + String(repeating: "ran and ran ", count: 15) + "home.", short = "A fox sat down by the old gate."
    var third = Book(title: "C"); third.pageCount = 1
    try store.add(ImportedBook(book: third, pages: [long + " " + short]))
    #expect(store.recalls(of: [term("fox", .new, 9)]).map(\.sentence) == [short])
}
