import Foundation

/// English explanations of words in nearly every language, from Wiktionary (CC BY-SA). Only the word is sent.
public enum Wiktionary {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let id: Int
        public let part: String
        public let senses: [String]
        /// "cheval", for "plural of cheval".
        public let base: String?
    }

    /// Entries of the same word set like those of the other dictionaries.
    public static func layout(_ entries: [Entry]) -> EntryLayout { EntryLayout(entries.map { ($0.part.lowercased(), $0.senses.map { .init(text: $0) }) }) }

    public static func page(_ word: String) -> URL { URL(string: "https://en.wiktionary.org/wiki/\(escaped(word))")! }
    private static func escaped(_ word: String) -> String {
        word.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?;"))) ?? ""
    }

    /// Looks the word up as written, then in small letters.
    public static func lookup(_ text: String, language: Language) async throws -> [Entry] {
        let small = text.lowercased()
        for word in small == text ? [text] : [text, small] {
            var request = URLRequest(url: URL(string: "https://en.wiktionary.org/api/rest_v1/page/definition/\(escaped(word))")!, timeoutInterval: 12)
            request.setValue(Pictures.browser, forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: let found = parse(data, code: code(language)); if !found.isEmpty { return found }
            case 404: continue
            default: throw URLError(.badServerResponse)
            }
        }
        return []
    }

    /// Wiktionary files some languages under another name.
    private static func code(_ l: Language) -> String { ["hr": "sh", "sr": "sh", "bs": "sh", "lzh": "zh"][l.code] ?? l.code }

    static func parse(_ data: Data, code: String) -> [Entry] {
        struct Part: Decodable { struct Definition: Decodable { var definition: String }; var partOfSpeech: String?, definitions: [Definition] }
        guard let all = try? JSONDecoder().decode([String: [Part]].self, from: data), let parts = all[code] else { return [] }
        return parts.enumerated().compactMap { n, p in
            var base: String?
            let senses = p.definitions.compactMap { d -> String? in
                if base == nil, d.definition.contains("form-of-definition-link"), let link = d.definition.range(of: #"form-of-definition-link.*?</a>"#, options: .regularExpression) { base = plain("<" + d.definition[link]) }
                let s = plain(d.definition)
                return s.isEmpty ? nil : s
            }
            return senses.isEmpty ? nil : Entry(id: n, part: p.partOfSpeech ?? "", senses: senses, base: base)
        }
    }

    private static func plain(_ html: String) -> String {
        HTMLText.decode(html.replacingOccurrences(of: #"(?s)<style\b.*?</style>|<[^>]*>"#, with: "", options: .regularExpression)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
