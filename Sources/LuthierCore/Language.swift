import Foundation
import NaturalLanguage

extension Locale {
    /// The language the interface is shown in, which may be another than that of the system.
    public static let interface = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
}

extension String {
    public var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// A language you read in, and what is different about it. As in Lute, every language has its own words, dictionaries and rules for splitting text.
public struct Language: Hashable, Sendable, Identifiable {
    /// "fr", or "zh-Hant" where the script matters.
    public let tag: String
    /// Without the script. Words belong to this, so both kinds of Chinese share them.
    public var code: String { String(tag.prefix { $0 != "-" }) }
    public var id: String { tag }
    public init(_ tag: String) { self.tag = tag }
    public static let english = Language("en")

    /// Those with something to say about them; any other language works by the general rules.
    public static let all: [Language] = ("en,af,sq,hy,ar,az,eu,be,bn,bs,bg,ca,zh-Hans,zh-Hant,lzh,hr,cs,da,nl,eo,et,fi,fr,gl,ka,de,el,he,hi,hu,is,id,ga,it,ja,kk,km,ko,la,lv,lt,mk,ms,nb,fa,pl,pt,ro,ru,sr,sk,sl,es,sw,sv,ta,te,th,tr,uk,ur,vi,cy"
        .split(separator: ",").map { Language(String($0)) }).sorted { $0 == .english ? $1 != .english : $1 != .english && $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    /// In the language of the interface, as it stands by itself in a list.
    public var name: String { nameInText.capitalizedFirst }
    /// As it stands in a sentence: French writes "le chinois".
    public var nameInText: String { code == "lzh" ? String(localized: "Classical Chinese") : name(in: .interface) }
    private var englishName: String { code == "lzh" ? "Classical Chinese" : name(in: Locale(identifier: "en")) }
    private func name(in locale: Locale) -> String {
        if tag == "nb" { return locale.localizedString(forLanguageCode: "no") ?? tag }
        return locale.localizedString(forIdentifier: tag) ?? tag
    }

    // MARK: How it is written

    enum Splitting { case spaces, elisions, analyser, characters }
    var splitting: Splitting {
        switch code {
        case "fr", "it", "ca": .elisions
        case "zh", "ja", "th", "km", "lo", "my": .analyser
        case "lzh": .characters
        default: .spaces
        }
    }
    /// Words follow each other without spaces.
    public var isUnspaced: Bool { splitting == .analyser || splitting == .characters }
    public var isRightToLeft: Bool { ["ar", "he", "fa", "ur"].contains(code) }
    /// Letters as wide as they are high, so fewer fit on a line.
    public var isWide: Bool { ["zh", "ja", "lzh"].contains(code) }
    /// Whether dictionaries want the capital of the text: "Haus" and "haus" differ.
    public var keepsCapitals: Bool { code == "de" }

    /// Abbreviations whose full stop doesn't end the sentence.
    var abbreviations: [String] {
        switch code {
        case "en": ["Mr", "Mrs", "Ms", "Dr", "St", "No", "Jr", "Sr", "Prof", "vs"]
        case "fr": ["M", "MM", "Mme", "Mlle", "Dr", "St", "Ste", "etc", "p", "vol", "av", "apr", "cf"]
        case "de": ["Dr", "Prof", "Hr", "Fr", "Nr", "St", "bzw", "ca", "usw", "Mio", "Mrd", "z", "z.B", "z. B", "d", "d.h", "d. h", "u", "u.a", "u. a", "Chr", "Str"]
        case "es", "gl", "ca": ["Sr", "Sra", "Srta", "Dr", "Dra", "D", "Dña", "Ud", "Uds", "Vd", "Vds", "etc", "pág", "a.C", "d.C", "St"]
        case "pt": ["Sr", "Sra", "Srta", "Dr", "Dra", "D", "etc", "pág", "a.C", "d.C", "Exmo"]
        case "it": ["Sig", "Sigg", "Dott", "Prof", "Avv", "Ing", "ecc", "pag", "a.C", "d.C", "S"]
        case "nl": ["dhr", "mevr", "dr", "prof", "bijv", "enz", "nr", "blz", "d.w.z"]
        case "ru", "uk", "be": ["т.е", "т.д", "т.п", "др", "г", "гг", "ул", "им", "св", "стр", "руб", "тыс"]
        case "el": ["κ", "κα", "π.χ", "δηλ", "κτλ", "κλπ", "σελ", "μ.Χ", "π.Χ"]
        case "pl": ["p", "dr", "prof", "np", "itd", "itp", "ul", "św", "tzn", "r", "w"]
        case "tr": ["Dr", "Prof", "vb", "vs", "bkz", "M.Ö", "M.S", "s", "yy"]
        case "sv", "da", "nb": ["dr", "prof", "t.ex", "bl.a", "osv", "f.eks", "ca", "nr", "s.k"]
        default: ["Dr", "Prof", "St", "etc"]
        }
    }

    // MARK: Keys

    /// Words are stored under a key that says which language they belong to: "chat" is not the same word in French. English ones have no prefix.
    var prefix: String { code == "en" ? "" : code + "|" }
    public init(ofKey key: String) { self.init(key.firstIndex(of: "|").map { String(key[..<$0]) } ?? "en") }
    /// The word itself, as dictionaries know it.
    public static func word(ofKey key: String) -> String { key.firstIndex(of: "|").map { String(key[key.index(after: $0)...]) } ?? key }

    // MARK: Finding out

    /// Makes one tag out of the many ways a language is named: "eng", "en-GB", "zh-CN".
    public static func normalized(_ tag: String) -> Language? {
        let l = Locale.Language(identifier: tag.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: "-"))
        guard let code = l.languageCode, code.isISOLanguage || code.identifier.count == 2 else { return nil }
        let two = code.identifier(.alpha2) ?? code.identifier
        switch two {
        case "zh", "yue": return Language(l.script?.identifier == "Hant" || ["TW", "HK", "MO"].contains(l.region?.identifier ?? "") ? "zh-Hant" : "zh-Hans")
        case "no", "nn": return Language("nb")
        case "und", "mul", "zxx": return nil
        default: return Language(two)
        }
    }

    /// Lute knows languages by name, such as "Mandarin Chinese" or "Farsi".
    public static func named(_ name: String) -> Language? {
        let n = name.lowercased()
        if n.contains("classical chinese") { return Language("lzh") }
        if n.contains("chinese") || n.contains("mandarin") { return Language(n.contains("traditional") ? "zh-Hant" : "zh-Hans") }
        if n == "farsi" { return Language("fa") }
        return all.first { $0.englishName.lowercased() == n } ?? all.first { n.hasPrefix($0.englishName.lowercased()) }
    }

    /// Languages the system can recognise; for others the book's own word is taken.
    private static let recognised: Set<String> = Set("am ar hy bn bg my ca hr cs da nl en fi fr ka de el gu he hi hu is id it ja kn kk km ko lo ms ml mr mn nb or fa pl pt pa ro ru zh si sk es sv ta te th bo tr uk ur vi".split(separator: " ").map(String.init))

    /// The language of a text. What a file says about itself is often wrong, so it only decides when the text doesn't.
    public static func detect(_ text: String, declared: String? = nil) -> Language {
        let said = declared.flatMap(normalized)
        if let said, !recognised.contains(said.code) { return said }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(6000)))
        guard let (best, chance) = recognizer.languageHypotheses(withMaximum: 1).first, chance > 0.6, let found = normalized(best.rawValue) else { return said ?? .english }
        return found
    }

    // MARK: Pronunciation and base forms

    /// Whether to show how a word is read in Latin letters, or in kana for Japanese.
    public var showsReading: Bool { ["zh", "ja", "ko", "ru", "uk", "be", "bg", "mk", "sr", "el", "ka", "hy", "hi", "th", "kk"].contains(code) }

    public func reading(of word: String) -> String? {
        guard showsReading, !word.isEmpty else { return nil }
        if code == "ja" || code == "zh" {
            if code == "ja", word.unicodeScalars.allSatisfy({ (0x3040...0x30FF).contains($0.value) }) { return nil }
            let s = word as NSString
            guard let t = CFStringTokenizerCreate(nil, s, CFRange(location: 0, length: s.length), kCFStringTokenizerUnitWord, Locale(identifier: tag) as CFLocale) else { return nil }
            var parts: [String] = []
            while !CFStringTokenizerAdvanceToNextToken(t).isEmpty { if let p = CFStringTokenizerCopyCurrentTokenAttribute(t, kCFStringTokenizerAttributeLatinTranscription) as? String { parts.append(p) } }
            guard !parts.isEmpty else { return nil }
            return code == "zh" ? parts.joined(separator: " ") : parts.joined().applyingTransform(.latinToHiragana, reverse: false)
        }
        let latin = word.applyingTransform(.toLatin, reverse: false)
        return latin == word ? nil : latin
    }

    /// The form a dictionary lists, where the system knows it: "chevaux" → "cheval".
    public func baseForm(of word: String, in sentence: String) -> String? {
        let text = sentence.contains(word) ? sentence : word
        guard let range = text.range(of: word), Tokenizer.tokens(in: word, language: self).count == 1 else { return nil }
        let tagger = WordTagger.make(.lemma, for: text, in: NLLanguage(rawValue: tag))
        guard let base = tagger.tag(at: range.lowerBound, unit: .word, scheme: .lemma).0?.rawValue, !base.isEmpty,
              Tokenizer.key(base, language: self) != Tokenizer.key(word, language: self) else { return nil }
        return base
    }

    // MARK: Dictionaries on the web

    /// Good free websites, %s being the word.
    public var websites: [(name: String, address: String)] {
        let own: [(String, String)] = switch code {
        case "fr": [("WordReference", "https://www.wordreference.com/fren/%s"), ("Larousse", "https://www.larousse.fr/dictionnaires/francais/%s"), ("CNRTL", "https://www.cnrtl.fr/definition/%s")]
        case "de": [("DWDS", "https://www.dwds.de/wb/%s"), ("dict.cc", "https://www.dict.cc/?s=%s"), ("Duden", "https://www.duden.de/suchen/dudenonline/%s")]
        case "es": [("SpanishDict", "https://www.spanishdict.com/translate/%s"), ("WordReference", "https://www.wordreference.com/es/en/translation.asp?spen=%s"), ("RAE", "https://dle.rae.es/%s")]
        case "it": [("WordReference", "https://www.wordreference.com/iten/%s"), ("Treccani", "https://www.treccani.it/vocabolario/ricerca/%s/")]
        case "pt": [("WordReference", "https://www.wordreference.com/pten/%s"), ("Priberam", "https://dicionario.priberam.org/%s")]
        case "ru": [("OpenRussian", "https://en.openrussian.org/ru/%s"), ("WordReference", "https://www.wordreference.com/ruen/%s")]
        case "ja": [("Jisho", "https://jisho.org/search/%s"), ("Weblio", "https://www.weblio.jp/content/%s")]
        case "zh", "lzh": [("MDBG", "https://www.mdbg.net/chinese/dictionary?wdqb=%s"), ("汉典", "https://www.zdic.net/hans/%s")]
        case "ko": [("Naver", "https://korean.dict.naver.com/koendict/#/search?query=%s")]
        case "nl": [("WordReference", "https://www.wordreference.com/nlen/%s")]
        case "el": [("WordReference", "https://www.wordreference.com/gren/%s")]
        case "sv": [("Svenska.se", "https://svenska.se/tre/?sok=%s")]
        case "tr": [("Tureng", "https://tureng.com/en/turkish-english/%s")]
        case "la": [("Latin is Simple", "https://www.latin-is-simple.com/en/vocabulary/search/?q=%s")]
        case "pl": [("WordReference", "https://www.wordreference.com/plen/%s")]
        default: []
        }
        return own + [("Glosbe", "https://glosbe.com/\(code)/en/%s")]
    }
}
