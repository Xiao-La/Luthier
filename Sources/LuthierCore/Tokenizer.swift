import Foundation
import NaturalLanguage

public struct Token: Equatable, Sendable {
    /// Position in the text, in UTF-16 units.
    public let range: NSRange
    public let key: String
}

public enum Tokenizer {
    // Letters, with apostrophes inside: "couldn't" is one word.
    private static let word = try! NSRegularExpression(pattern: #"[\p{L}\p{M}]+(?:['’][\p{L}\p{M}]+)*"#)

    public static func tokens(in text: String, language: Language = .english) -> [Token] {
        if language.isUnspaced { return unspaced(text, language) }
        let s = text as NSString
        var out: [Token] = []
        for match in word.matches(in: text, range: NSRange(location: 0, length: s.length)) {
            var range = match.range
            var key = normalize(s.substring(with: range), language)
            // The possessive isn't part of the word: Dursley's → Dursley. "it's" and the like read the same way.
            if language.code == "en", key.hasSuffix("'s"), key.count > 2 { key.removeLast(2); range.length -= 2 }
            // "l'homme" is two words, "aujourd'hui" is one.
            if language.splitting == .elisions {
                while !["aujourd'hui", "quelqu'un", "quelqu'une", "prud'homme"].contains(key), let i = key.firstIndex(of: "'"), i != key.index(before: key.endIndex) {
                    let first = String(key[...i]), length = (first as NSString).length
                    out.append(Token(range: NSRange(location: range.location, length: length), key: language.prefix + first))
                    key = String(key[key.index(after: i)...])
                    range = NSRange(location: range.location + length, length: range.length - length)
                }
            }
            out.append(Token(range: range, key: language.prefix + key))
        }
        return out
    }

    /// Chinese, Japanese and Thai have no spaces; the system knows their words.
    private static func unspaced(_ text: String, _ language: Language) -> [Token] {
        let s = text as NSString
        var ranges: [NSRange] = []
        if language.splitting == .characters { s.enumerateSubstrings(in: NSRange(location: 0, length: s.length), options: .byComposedCharacterSequences) { _, r, _, _ in ranges.append(r) } } else {
            let t = NLTokenizer(unit: .word)
            t.string = text
            t.setLanguage(NLLanguage(rawValue: language.tag))
            ranges = t.tokens(for: text.startIndex..<text.endIndex).map { NSRange($0, in: text) }
        }
        return ranges.compactMap { r in
            let w = s.substring(with: r)
            return w.unicodeScalars.contains(where: { $0.properties.isAlphabetic }) ? Token(range: r, key: language.prefix + normalize(w, language)) : nil
        }
    }

    /// The form a word or phrase is stored under.
    public static func key(_ text: String, language: Language = .english) -> String {
        language.prefix + normalize(text.replacingOccurrences(of: "\u{200B}", with: "").replacingOccurrences(of: "|", with: " "), language)
            .split(whereSeparator: \.isWhitespace).joined(separator: language.isWide ? "" : " ")
    }

    static func normalize(_ s: String, _ language: Language) -> String {
        let plain = s.replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "\u{AD}", with: "")
        // Turkish has two letters i.
        return language.code == "tr" || language.code == "az" ? plain.lowercased(with: Locale(identifier: language.code)) : plain.lowercased()
    }

    /// The sentence around a position, for translation and examples.
    public static func sentence(in text: String, at location: Int, language: Language = .english) -> String {
        sentence(around: location, in: text, language: language).text
    }

    /// The sentence at a place, and how far into it that place is.
    public static func sentence(around location: Int, in text: String, language: Language = .english) -> (text: String, offset: Int) {
        let s = text as NSString
        guard location < s.length else { return ("", 0) }
        let paragraph = s.paragraphRange(for: NSRange(location: location, length: 0))
        var found = paragraph
        for range in sentences(in: s.substring(with: paragraph), language: language) {
            let r = NSRange(location: range.location + paragraph.location, length: range.length)
            if NSLocationInRange(location, r) { found = r; break }
        }
        let whole = s.substring(with: found), margin = whole.prefix { $0.isWhitespace }.utf16.count
        return (whole.trimmingCharacters(in: .whitespacesAndNewlines), max(0, location - found.location - margin))
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var ends: [String: NSRegularExpression] = [:]
    private static func end(_ language: Language) -> NSRegularExpression {
        lock.lock()
        defer { lock.unlock() }
        if let known = ends[language.code] { return known }
        let closing = #"['’”"»\)\x{E001}\x{E003}]*"#, opening = #"['‘“"«„¿¡\(—–\x{E000}\x{E002}]*"#
        let short = language.abbreviations.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        let pattern = language.isWide ? #"[。！？!?…]+[」』”’）\)\x{E001}\x{E003}]*"#
            // Scripts without capitals can't tell by the next letter.
            : ["ar", "fa", "ur", "he", "hi", "bn", "ta", "te", "ko", "ka"].contains(language.code) ? #"[.!?؟۔।…]+"# + closing + #"\s+"#
            : #"(?<!\b(?:"# + short + #"|\p{Lu}))[.!?…]+"# + closing + #"\s+(?="# + opening + #"\p{Lu})"#
        let regex = try! NSRegularExpression(pattern: pattern)
        ends[language.code] = regex
        return regex
    }

    public static func sentences(in text: String, language: Language = .english) -> [NSRange] {
        let length = (text as NSString).length
        // Thai doesn't mark where sentences end.
        if language.isUnspaced, !language.isWide {
            let t = NLTokenizer(unit: .sentence)
            t.string = text
            t.setLanguage(NLLanguage(rawValue: language.tag))
            return t.tokens(for: text.startIndex..<text.endIndex).map { NSRange($0, in: text) }
        }
        var start = 0, out: [NSRange] = []
        for match in end(language).matches(in: text, range: NSRange(location: 0, length: length)) {
            let end = NSMaxRange(match.range)
            out.append(NSRange(location: start, length: end - start))
            start = end
        }
        if start < length { out.append(NSRange(location: start, length: length - start)) }
        return out
    }

    /// About how many words a stretch has, without splitting it.
    static func roughCount(_ text: some StringProtocol, _ language: Language) -> Int {
        language.isUnspaced ? Int(Double(text.count) / (language.splitting == .characters ? 1 : language.isWide ? 1.7 : 4)) : text.split(separator: " ").count
    }
}

/// Finds chapter openings, both marked ones ("# Title") and plain "— CHAPTER ONE —" lines.
public enum Headings {
    private static let chapterLine = try! NSRegularExpression(
        pattern: #"^\s*[—–-]*\s*(?:(?:chapter|part|prologue|epilogue|chapitre|partie|kapitel|teil|cap[ií]tulo|parte|capitolo|hoofdstuk|глава|часть|розділ|rozdział|κεφάλαιο|bölüm)\b[\w\s-]{0,30}|第\s*[\d一二三四五六七八九十百千零〇两]+\s*[章回部卷節节話话][^。！？]{0,30}|제\s*\d+\s*장)[—–-]*\s*$"#, options: .caseInsensitive)

    public static func isMarked(_ line: String) -> Bool { line.hasPrefix("# ") }
    public static func isChapterLine(_ line: String) -> Bool {
        line.count < 48 && chapterLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
    }
    /// The line after "CHAPTER ONE" is its title when it is short and isn't a sentence.
    public static func isTitle(_ line: String) -> Bool {
        line.count < 60 && !line.isEmpty && !".,;:'’”\"".contains(line.last!)
    }

    static func chapters(in pages: [String]) -> [Chapter] {
        var out: [Chapter] = []
        for (n, page) in pages.enumerated() {
            let lines = page.split(separator: "\n").map(String.init)
            guard let i = lines.firstIndex(where: { isMarked($0) || isChapterLine($0) }) else { continue }
            var title = clean(lines[i])
            if i + 1 < lines.count, isMarked(lines[i + 1]) || (isChapterLine(title) && isTitle(lines[i + 1])) {
                title += ": " + clean(lines[i + 1])
            }
            out.append(Chapter(page: n + 1, title: title))
        }
        return out
    }

    private static func clean(_ line: String) -> String {
        let t = (isMarked(line) ? String(line.dropFirst(2)) : line).trimmingCharacters(in: CharacterSet(charactersIn: "—–- "))
        guard t == t.uppercased() else { return t }
        // Keeps the number in "CHAPTER IV".
        var before = ""
        return t.split(separator: " ", omittingEmptySubsequences: false).map { word in
            let number = ["chapter", "part", "book", "volume"].contains(before.lowercased()) && word.allSatisfy { "IVXLC.:".contains($0) }
            before = String(word)
            return number ? String(word) : word.capitalized
        }.joined(separator: " ")
    }
}

/// Finds names: words that are capitalised everywhere, including inside sentences.
public enum Names {
    public static func find(in pages: [String], language: Language = .english) -> Set<String> {
        // German writes every noun with a capital.
        if language.code == "de" { return tagged(in: pages, language) }
        var capital = [String: Int](), other = Set<String>()
        for page in pages {
            for line in page.split(separator: "\n") {
                let line = String(line), s = line as NSString
                guard !Headings.isMarked(line), !Headings.isChapterLine(line) else { continue }
                for t in Tokenizer.tokens(in: line, language: language) {
                    let word = s.substring(with: t.range)
                    guard let c = word.first else { continue }
                    if c.isLowercase { other.insert(t.key); continue }
                    guard c.isUppercase else { continue }
                    // Shouting says nothing, and neither does the start of a sentence or quotation.
                    if word.count > 1, word == word.uppercased() { continue }
                    if inside(s, t.range.location) { capital[t.key, default: 0] += 1 }
                }
            }
        }
        return Set(capital.keys).subtracting(other).subtracting(["i", "i'm", "i'll", "i've", "i'd"])
    }

    /// Names the system recognises, if it does so more than once.
    private static func tagged(in pages: [String], _ language: Language) -> Set<String> {
        var count = [String: Int]()
        for page in pages {
            let t = NLTagger(tagSchemes: [.nameType])
            t.string = page
            t.setLanguage(NLLanguage(rawValue: language.tag), range: page.startIndex..<page.endIndex)
            t.enumerateTags(in: page.startIndex..<page.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation]) { tag, r in
                if tag == .personalName || tag == .placeName { count[Tokenizer.key(String(page[r]), language: language), default: 0] += 1 }
                return true
            }
        }
        return Set(count.filter { $0.value > 1 }.keys)
    }

    /// Whether a word directly follows another, so its capital isn't due to its place.
    private static func inside(_ s: NSString, _ location: Int) -> Bool {
        guard location >= 2, let space = Unicode.Scalar(s.character(at: location - 1)), let before = Unicode.Scalar(s.character(at: location - 2)) else { return false }
        return space == " " && (CharacterSet.letters.contains(before) || before == ",") || (space == " " && before == "." && location >= 4 && ["Mr.", "rs.", "Dr.", "Ms."].contains(s.substring(with: NSRange(location: location - 4, length: 3))))
    }
}
