import Foundation

/// What Lute v3 can read in by itself: a list of words for each language, and books as plain text.
public enum LuteExport {
    /// The name Lute's own definition of a language has.
    static func name(of language: Language) -> String {
        switch language.code {
        case "zh": "Mandarin Chinese"
        case "fa": "Farsi"
        case "sl": "Slovene"
        default: language.englishName
        }
    }

    struct Word { var text: String, translation = "", parent = "", status: Status, tags: [String] = [] }

    /// Lute refuses the whole list if a word stands in it twice, whatever the capitals, or if it finds a column it doesn't know.
    static func csv(_ words: [Word], language: Language) -> String {
        func line(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        func quoted(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        var seen = Set<String>(), out = "language,term,translation,parent,status,tags\n"
        for w in words {
            let text = line(w.text), parent = line(w.parent)
            guard !text.isEmpty, seen.insert(text.lowercased()).inserted else { continue }
            let status = switch w.status { case .known: "W"; case .ignored: "I"; default: "\(w.status.rawValue)" }
            // A comma would make two base forms or two tags out of one.
            let fields = [name(of: language), text, w.translation, parent.contains(",") || parent.lowercased() == text.lowercased() ? "" : parent, status, w.tags.map { $0.replacingOccurrences(of: ",", with: " ") }.joined(separator: ",")]
            out += fields.map(quoted).joined(separator: ",") + "\n"
        }
        return out
    }

    /// Lute starts a new page at a line of three hyphens, so the pages stay the same.
    static func text(_ pages: [String]) -> String {
        pages.map { page in
            page.replacingOccurrences(of: "\u{FFFC}", with: "").split(separator: "\n").map { $0.hasPrefix("# ") ? $0.dropFirst(2) : $0 }.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: "\n")
        }.filter { !$0.isEmpty }.joined(separator: "\n---\n") + "\n"
    }

    /// A name for a file that any system takes.
    static func fileName(_ title: String) -> String {
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)).joined(separator: " ").split(separator: " ").joined(separator: " ")
        return name.isEmpty || name.hasPrefix(".") ? "_" + name : String(name.prefix(80))
    }

    /// Packs everything into one ZIP file.
    public static func pack(_ files: [(name: String, text: String)]) -> Data {
        let zip = ZipWriter()
        for f in files { zip.add(f.name, Data(f.text.utf8)) }
        return zip.finish()
    }
}

extension Store {
    /// The words of a language for Lute. It knows no forms by itself, so those in the books come along with the word they belong to.
    func luteWords(in code: String) -> [LuteExport.Word] {
        func base(_ key: String) -> String? { baseForm(of: key).map { terms[$0]?.text ?? Language.word(ofKey: $0) } }
        let saved = terms.values.filter { $0.language.code == code }.sorted { ($1.updated, $0.key) < ($0.updated, $1.key) }
        var out = saved.map { t in
            LuteExport.Word(text: t.text, translation: t.translation, parent: t.status == .ignored ? "" : t.parent.isEmpty ? base(t.key) ?? "" : t.parent, status: t.status, tags: t.tags)
        }
        // Base forms that stand in no book are needed too, or else Lute makes them up as new words.
        let others = Set(words(in: Language(code)).filter { Language(ofKey: $0).code == code && !$0.contains("'") }).union(saved.filter { $0.status != .ignored }.compactMap { baseForm(of: $0.key) })
        for key in others.subtracting(terms.keys).sorted() {
            if let t = term(for: key) { out.append(.init(text: Language.word(ofKey: key), parent: base(key) ?? "", status: t.status)) }
        }
        return out
    }

    /// The names and contents of all files to take to Lute.
    public func luteFiles() -> [(name: String, text: String)] {
        let codes = Set(terms.values.map(\.language.code)).sorted()
        var out = codes.map { code in (name: "Words/\(LuteExport.name(of: Language(code))).csv", text: LuteExport.csv(luteWords(in: code), language: Language(code))) }
        var used = Set<String>()
        for b in books.sorted(by: { $0.title < $1.title }) {
            let base = "Books/\(LuteExport.name(of: b.language))/\(LuteExport.fileName(b.title))"
            var name = base, n = 1
            while !used.insert(name.lowercased()).inserted { n += 1; name = "\(base) \(n)" }
            out.append((name: name + ".txt", text: LuteExport.text((1...max(1, b.pageCount)).map { text(of: b.id, page: $0) })))
        }
        return out
    }
}
