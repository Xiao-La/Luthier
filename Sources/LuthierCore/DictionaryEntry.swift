import Foundation
import NaturalLanguage

/// An entry of the built-in dictionary sorted out for reading: Chinese and English of one part of speech together,
/// short translations one by one, examples apart from what they explain.
public struct EntryLayout: Equatable, Sendable {
    public struct Meaning: Hashable, Sendable {
        /// Where it applies, such as "physics" or "of weather".
        public var field: String, text: String, example: String
        /// From an old dictionary, whose explanations of small words are long and of little use.
        public var isDated: Bool { text.first?.isUppercase == true }
        /// From a second source, beside explanations of the same word that are shorter and clearer.
        public var isExtra = false
        public init(field: String = "", text: String, example: String = "") { self.field = field; self.text = text; self.example = example }
    }
    public struct Row: Hashable, Sendable {
        /// "vt." or "vi." where the dictionary tells them apart.
        public var label: String, words: [String]
        /// What the words mean here, and a sentence, where each meaning is explained on its own.
        public var note = "", example = "", exampleTranslation = ""
    }
    public struct Group: Equatable, Sendable, Identifiable {
        /// "noun"
        public var part: String
        public var short: String { ["proper noun": "name", "determiner": "det.", "participle": "part.", "particle": "part.", "phrase": "phr.", "idiom": "phr.", "proverb": "prov.", "suffix": "suf.", "contraction": "contr.",
                                    "auxiliary": "aux.", "noun": "n.", "verb": "v.", "adjective": "adj.", "adverb": "adv.", "preposition": "prep.", "conjunction": "conj.", "pronoun": "pron.", "interjection": "int.", "number": "num.", "article": "art.", "abbreviation": "abbr.", "prefix": "pref."][part] ?? (part.count > 6 ? part.prefix(4) + "." : part) }
        public var chinese: [Row] = [], english: [Meaning] = []
        public var id: String { part }
    }
    public struct Field: Hashable, Sendable { public var name: String, words: [String] }

    /// "past tense of go"
    public var forms: [String] = []
    public var groups: [Group] = []
    /// Meanings in special fields, such as computing.
    public var fields: [Field] = []
    /// Further translations from a second source, which doesn't say what sets them apart.
    public var also: [String] = []

    /// Meanings one by one, a line each: part of speech, translations apart by "|", explanation, example and its translation, with tabs between.
    /// `explains` is whether the explanations are in English, and so of use to those who chose to read them.
    public init(senses: String, explains: Bool, chinese: [String] = [], english: [String] = []) {
        let rest = EntryLayout(chinese: chinese, english: english)
        guard !senses.isEmpty else { self = rest; return }
        self.init(chinese: [], english: [])
        for line in senses.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) + ["", "", "", ""]
            // "n. f." is a noun, and feminine.
            let label = f[0], part = label.prefix { $0 != " " }
            let g = group(Self.part(String(part)))
            groups[g].chinese.append(Row(label: part.count == label.count ? "" : label, words: f[1].split(separator: "|").map(String.init), note: f[2], example: f[3], exampleTranslation: f[4]))
            if explains, !f[2].isEmpty { groups[g].english.append(Meaning(text: f[2], example: f[3])) }
        }
        forms = rest.forms; fields = rest.fields
        let shown = Set(groups.flatMap(\.chinese).flatMap(\.words))
        for w in rest.groups.flatMap(\.chinese).flatMap(\.words) where !shown.contains(w) && !also.contains(w) { also.append(w) }
        for r in rest.groups { let g = group(r.part); groups[g].english += r.english.map { var m = $0; m.isExtra = true; return m } }
        groups.removeAll { $0.chinese.isEmpty && $0.english.isEmpty }
    }

    /// For those who read Traditional Chinese.
    public var traditional: EntryLayout {
        func t(_ s: String) -> String { s.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? s }
        var l = self
        l.also = also.map(t)
        for g in l.groups.indices { l.groups[g].chinese = l.groups[g].chinese.map { r in var r = r; r.words = r.words.map(t); r.exampleTranslation = t(r.exampleTranslation); return r } }
        return l
    }

    /// The meanings a line each, as translations or as explanations.
    public func lines(translated: Bool) -> [String] {
        groups.flatMap { g in translated ? g.chinese.map { ($0.label.isEmpty ? g.short : $0.label) + " " + $0.words.joined(separator: "，") } : g.english.filter { !$0.isExtra }.map { g.short + " " + $0.text } }
    }

    /// Whether meanings are explained one by one.
    public var isExplained: Bool { groups.contains { $0.chinese.contains { !$0.note.isEmpty } } }

    public init(chinese: [String], english: [String]) {
        for line in chinese {
            var line = line.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "...", with: "…")
            for m in line.matches(of: #/[(（]?\s*(?<base>[A-Za-z][A-Za-z' -]*?)\s*的(?<kind>(?:过去|现在分词|(?:名词)?复数|第三人称|比较级|最高级)[^)）,，;；]*)[)）]?/#).reversed() {
                let form = Self.kind(String(m.kind)) + " of " + m.base
                if !forms.contains(form) { forms.insert(form, at: 0) }
                line.removeSubrange(m.range)
            }
            if let m = line.prefixMatch(of: #/\[(?<name>[^\]]+)\]\s*/#) {
                let words = Self.split(String(line[m.range.upperBound...]))
                if words.isEmpty { continue }
                if let i = fields.firstIndex(where: { $0.name == m.name }) { fields[i].words += words } else { fields.append(Field(name: String(m.name), words: words)) }
                continue
            }
            var label = ""
            if let m = line.prefixMatch(of: #/(?<part>[a-z]+)\.\s*/#) { label = m.part + "."; line.removeSubrange(m.range) }
            let words = Self.split(line)
            guard !words.isEmpty else { continue }
            let g = group(Self.part(label)), row = ["vt.", "vi."].contains(label) ? label : ""
            if let i = groups[g].chinese.firstIndex(where: { $0.label == row }) { groups[g].chinese[i].words += words.filter { !groups[g].chinese[i].words.contains($0) } } else { groups[g].chinese.append(Row(label: row, words: words)) }
        }
        for line in english {
            var text = line, label = ""
            if let m = text.prefixMatch(of: #/(?<part>[a-z]+)\. ?/#) { label = m.part + "."; text.removeSubrange(m.range) }
            guard let meaning = Self.meaning(text) else { continue }
            let g = group(Self.part(label))
            if !groups[g].english.contains(meaning) { groups[g].english.append(meaning) }
        }
        for i in groups.indices {
            // The general meaning before "vt." and "vi.".
            groups[i].chinese = groups[i].chinese.filter { $0.label.isEmpty } + groups[i].chinese.filter { !$0.label.isEmpty }
            // People of that name are no help with the word.
            let words = groups[i].english.filter { !$0.text.contains(#/\((born|\d{3,4} ?[-–])/#) }
            if !words.isEmpty || !groups[i].chinese.isEmpty { groups[i].english = words }
        }
        groups.removeAll { $0.chinese.isEmpty && $0.english.isEmpty }
        let general = Set(groups.flatMap(\.chinese).flatMap(\.words))
        fields = fields.map { Field(name: $0.name, words: $0.words.filter { !general.contains($0) }) }.filter { !$0.words.isEmpty }
    }

    /// For dictionaries that explain in English and say what each part of speech is.
    public init(_ parts: [(part: String, meanings: [Meaning])]) { for p in parts { add(p.meanings, as: p.part) } }

    public mutating func add(_ meanings: [Meaning], as part: String) {
        guard !meanings.isEmpty else { return }
        let g = group(part)
        groups[g].english += meanings.filter { !groups[g].english.contains($0) }
    }

    /// With one part of speech before the others.
    public func leading(with part: String?) -> EntryLayout {
        var out = self
        out.groups = groups.filter { $0.part == part } + groups.filter { $0.part != part }
        return out
    }

    private mutating func group(_ part: String) -> Int {
        if let i = groups.firstIndex(where: { $0.part == part }) { return i }
        groups.append(Group(part: part))
        return groups.count - 1
    }

    static func part(_ label: String) -> String {
        ["n.": "noun", "pl.": "noun", "v.": "verb", "vt.": "verb", "vi.": "verb", "vbl.": "verb", "aux.": "auxiliary", "a.": "adjective", "adj.": "adjective", "s.": "adjective", "adv.": "adverb", "ad.": "adverb", "r.": "adverb",
         "prep.": "preposition", "conj.": "conjunction", "pron.": "pronoun", "interj.": "interjection", "int.": "interjection", "num.": "number", "art.": "article", "abbr.": "abbreviation", "pref.": "prefix", "det.": "determiner", "part.": "particle", "phr.": "phrase"][label] ?? ""
    }

    private static func kind(_ s: String) -> String {
        var out: [String] = []
        for (zh, en) in [("过去式", "past tense"), ("过去形式", "past tense"), ("过去分词", "past participle"), ("现在分词", "present participle"), ("复数", "plural"), ("第三人称", "third person singular"), ("比较级", "comparative"), ("最高级", "superlative")] where s.contains(zh) { out.append(en) }
        return out.isEmpty ? "form" : out.joined(separator: " and ")
    }

    /// "past tense and past participle of tug" in the language of the interface. The English is what the code goes by.
    public static func name(ofForm form: String) -> String {
        guard let of = form.range(of: " of ", options: .backwards) else { return form }
        let kinds = form[..<of.lowerBound].components(separatedBy: " and ").map { kind in
            switch kind {
            case "past tense": String(localized: "past tense")
            case "past participle": String(localized: "past participle")
            case "present participle": String(localized: "present participle")
            case "plural": String(localized: "plural")
            case "third person singular": String(localized: "third person singular")
            case "comparative": String(localized: "comparative")
            case "superlative": String(localized: "superlative")
            case "form": String(localized: "form")
            default: kind
            }
        }
        return String(localized: "\(kinds.formatted(.list(type: .and).locale(.interface))) of \(String(form[of.upperBound...]))")
    }

    /// Splits at commas and semicolons, but not inside brackets.
    static func split(_ s: String) -> [String] {
        var out = [""], depth = 0
        for c in s {
            if "(（[〈<".contains(c) { depth += 1 } else if ")）]〉>".contains(c) { depth = max(0, depth - 1) }
            if depth == 0, ",，;；、".contains(c) { out.append("") } else { out[out.count - 1].append(c) }
        }
        var seen = Set<String>()
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static func meaning(_ s: String) -> Meaning? {
        var text = s.trimmingCharacters(in: .whitespaces).replacing(#/`([^`']+)'/#) { "‘\($0.1)’" }, field = "", example = ""
        // References to other entries of the book this was taken from say nothing here.
        if text.contains(#/^(See |Same as |Alt\. of |(imp|p|obj|pl|superl)\. )/#) { return nil }
        if let m = text.prefixMatch(of: #/\((?<field>[^()]{2,40})\)\s*/#), m.range.upperBound < text.endIndex { field = String(m.field); text.removeSubrange(m.range) }
        if let m = text.firstMatch(of: #/[;,:]\s*(?:as|thus),\s+/#) { example = String(text[m.range.upperBound...]); text = String(text[..<m.range.lowerBound]) }
        text = text.replacing(#/\s*;?\s*--\s*/#, with: " – ").replacing(". . .", with: "…").trimmingCharacters(in: CharacterSet(charactersIn: " –;:,"))
        example = example.replacing(#/\s*--\s*/#, with: " – ").replacing(". . .", with: "…").trimmingCharacters(in: .whitespaces)
        if text.hasSuffix("\""), text.filter({ $0 == "\"" }).count == 1 { text.removeLast() }
        if text.hasSuffix("."), !text.dropLast().contains(". ") { text.removeLast() }
        return text.isEmpty ? nil : Meaning(field: field, text: text, example: example)
    }

    /// Words said in two ways, of which the source mostly has one.
    static let saidInTwoWays: [String: String] = [
        "wound": "wuːnd (injury), waʊnd (past of wind)",
        "wind": "wɪnd (n.), waɪnd (v.)",
        "use": "juːs (n.), juːz (v.)",
        "close": "kləʊs (adj.), kləʊz (v.)",
        "house": "haʊs (n.), haʊz (v.)",
        "excuse": "ɪkˈskjuːs (n.), ɪkˈskjuːz (v.)",
        "abuse": "əˈbjuːs (n.), əˈbjuːz (v.)",
        "read": "riːd (v.), red (past)",
        "bass": "beɪs (music), bæs (fish)",
        "present": "ˈpreznt (n. adj.), prɪˈzent (v.)",
        "object": "ˈɒbdʒɪkt (n.), əbˈdʒekt (v.)",
        "subject": "ˈsʌbdʒɪkt (n.), səbˈdʒekt (v.)",
        "record": "ˈrekɔːd (n.), rɪˈkɔːd (v.)",
        "content": "ˈkɒntent (n.), kənˈtent (adj.)",
        "contract": "ˈkɒntrækt (n.), kənˈtrækt (v.)",
        "conduct": "ˈkɒndʌkt (n.), kənˈdʌkt (v.)",
        "project": "ˈprɒdʒekt (n.), prəˈdʒekt (v.)",
        "progress": "ˈprəʊɡres (n.), prəˈɡres (v.)",
        "produce": "ˈprɒdjuːs (n.), prəˈdjuːs (v.)",
        "permit": "ˈpɜːmɪt (n.), pəˈmɪt (v.)",
        "rebel": "ˈrebl (n.), rɪˈbel (v.)",
        "refuse": "rɪˈfjuːz (v.), ˈrefjuːs (n.)",
        "perfect": "ˈpɜːfɪkt (adj.), pəˈfekt (v.)",
        "desert": "ˈdezət (n.), dɪˈzɜːt (v.)",
        "separate": "ˈseprət (adj.), ˈsepəreɪt (v.)",
        "estimate": "ˈestɪmət (n.), ˈestɪmeɪt (v.)",
        "elaborate": "ɪˈlæbərət (adj.), ɪˈlæbəreɪt (v.)",
        "graduate": "ˈɡrædʒuət (n.), ˈɡrædʒueɪt (v.)",
        "advocate": "ˈædvəkət (n.), ˈædvəkeɪt (v.)",
        "invalid": "ˈɪnvəlɪd (n.), ɪnˈvælɪd (adj.)",
        "entrance": "ˈentrəns (n.), ɪnˈtrɑːns (v.)",
        "bow": "baʊ (v. n.), bəʊ (weapon, knot)",
        "row": "rəʊ (line, boat), raʊ (quarrel)",
        "sow": "səʊ (v.), saʊ (n.)",
        "tear": "teə (v.), tɪə (n.)",
        "lead": "liːd (v.), led (metal)",
        "live": "lɪv (v.), laɪv (adj.)",
        "minute": "ˈmɪnɪt (n.), maɪˈnjuːt (adj.)",
    ]

    /// The source mixes ways of writing sounds and has some signs garbled; this gives the way today's British dictionaries do it.
    static func phonetic(_ s: String) -> String {
        var s = s.filter { !"[]\u{A0}".contains($0) }.trimmingCharacters(in: .whitespaces)
        s = s.replacing(#/\\+ː?/#, with: "ɜː").replacing(#/\(\?@\)/#, with: "-")
        // A full stop is a second stress in one place, and stands between two ways of saying a word in another.
        var variants: [String] = []
        let marked = s.replacing(#/\.\s+|ˌ\s+|ˌ(?=ˈ)|\s*;\s*/#, with: "\n")
        for v in marked.contains("\n") || marked.contains("ˈ") || marked.hasPrefix(".") ? marked.split(separator: "\n") : marked.split(separator: ".") {
            var v = v.replacingOccurrences(of: ".", with: "ˌ").trimmingCharacters(in: .whitespaces)
            // Fragments such as "-dəkt" and American variants are left out.
            if v.isEmpty || v.contains("-") { continue }
            v = v.replacing(#/j(?=[bcdfghklmnpqrstvwzðθʃʒŋɡ^]|$)/#, with: "ʊ")
            for (a, b) in [("є", "ɛ"), ("ε", "ɛ"), ("^", "ɡ"), ("g", "ɡ"), ("ɒː", "ɔː"), ("əː", "ɜː"), ("ʌː", "ɜː"), ("ɛə", "eə"), ("ei", "eɪ"), ("ai", "aɪ"), ("ɔi", "ɔɪ"), ("ɒi", "ɔɪ"), ("au", "aʊ"), ("əu", "əʊ"), ("ou", "əʊ")] { v = v.replacingOccurrences(of: a, with: b) }
            // Short vowels; at the end of a word a short i keeps its sign.
            v = v.replacing(#/i(?=[^ː\s,)])/#, with: "ɪ").replacing(#/u(?!ː)/#, with: "ʊ").replacing(#/ɔ(?![ːɪ])/#, with: "ɒ")
            if !variants.contains(v) { variants.append(v) }
        }
        return variants.prefix(2).joined(separator: ", ")
    }
}

/// Puts single meanings into a translation and takes them out again. Short ones share a line.
public enum Meanings {
    private static func isShort(_ s: String) -> Bool { s.count <= 12 && !s.contains(where: { ",\n".contains($0) }) }

    public static func contains(_ item: String, in text: String) -> Bool {
        text.split(separator: "\n").contains { line in line == item || isShort(item) && line.components(separatedBy: ", ").contains(item) }
    }

    public static func toggle(_ item: String, in text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if contains(item, in: text) {
            lines = lines.compactMap { line in
                if line == item { return nil }
                guard isShort(item) else { return line }
                let parts = line.components(separatedBy: ", ")
                return parts.contains(item) ? parts.filter { $0 != item }.joined(separator: ", ") : line
            }
            return lines.joined(separator: "\n")
        }
        if text.isEmpty { return item }
        if isShort(item), let last = lines.last, last.components(separatedBy: ", ").allSatisfy(isShort) { return text + (last.isEmpty ? "" : ", ") + item }
        return text + "\n" + item
    }
}

/// What a word is in its sentence, so that the meaning that fits comes first.
public enum PartOfSpeech {
    /// What `EntryLayout` calls a part of speech, in the language of the interface. Those of Wiktionary that are rarer stay in English.
    public static func name(_ part: String) -> String {
        switch part {
        case "noun": String(localized: "noun")
        case "proper noun": String(localized: "proper noun")
        case "verb": String(localized: "verb")
        case "auxiliary": String(localized: "auxiliary")
        case "adjective": String(localized: "adjective")
        case "adverb": String(localized: "adverb")
        case "pronoun": String(localized: "pronoun")
        case "preposition": String(localized: "preposition")
        case "conjunction": String(localized: "conjunction")
        case "interjection": String(localized: "interjection")
        case "number": String(localized: "number")
        case "article": String(localized: "article")
        case "determiner": String(localized: "determiner")
        case "particle": String(localized: "particle")
        case "abbreviation": String(localized: "abbreviation")
        case "prefix": String(localized: "prefix")
        case "suffix": String(localized: "suffix")
        case "phrase": String(localized: "phrase")
        default: part
        }
    }

    /// `offset` tells apart the two in "he had wound the clock, and the wound on his hand hurt".
    public static func of(_ word: String, in sentence: String, at offset: Int = 0) -> String? {
        guard !sentence.isEmpty, let start = Range(NSRange(location: min(offset, sentence.utf16.count), length: 0), in: sentence)?.lowerBound,
              let range = sentence.range(of: word, range: start..<sentence.endIndex) ?? sentence.range(of: word) else { return nil }
        let tagger = WordTagger.make(.lexicalClass, for: sentence, in: .english)
        switch tagger.tag(at: range.lowerBound, unit: .word, scheme: .lexicalClass).0 {
        case .noun: return "noun"
        case .verb: return "verb"
        case .adjective: return "adjective"
        case .adverb: return "adverb"
        case .pronoun: return "pronoun"
        case .preposition: return "preposition"
        case .conjunction: return "conjunction"
        case .interjection: return "interjection"
        case .number: return "number"
        case .determiner: return "article"
        default: return nil
        }
    }
}
