import Foundation

/// Youdao's online dictionary and sentence translation. Only the word or sentence you look up is sent.
public enum Youdao {
    public struct Entry: Sendable, Equatable {
        public var word = "", uk = "", us = ""
        public var senses: [String] = []
        /// Dictionary form, when the word looked up is an inflection.
        public var base = ""
    }

    public static func lookup(_ term: String) async throws -> Entry? {
        var c = URLComponents(string: "https://dict.youdao.com/jsonapi")!
        c.queryItems = [URLQueryItem(name: "q", value: term)]
        let (data, _) = try await URLSession.shared.data(for: URLRequest(url: c.url!, timeoutInterval: 10))
        return parse(data)
    }

    static func parse(_ data: Data) -> Entry? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let word = ((root["ec"] as? [String: Any])?["word"] as? [[String: Any]])?.first else { return nil }
        var e = Entry()
        e.uk = word["ukphone"] as? String ?? word["phone"] as? String ?? ""
        e.us = word["usphone"] as? String ?? ""
        e.base = word["prototype"] as? String ?? ""
        e.word = line((word["return-phrase"] as? [String: Any])?["l"])
        for item in word["trs"] as? [[String: Any]] ?? [] {
            for tr in item["tr"] as? [[String: Any]] ?? [] { let s = line(tr["l"]); if !s.isEmpty { e.senses.append(s) } }
        }
        return e.senses.isEmpty ? nil : e
    }

    // Text is a string, or a list mixing strings and linked words.
    private static func line(_ l: Any?) -> String {
        switch (l as? [String: Any])?["i"] {
        case let s as String: return s
        case let parts as [Any]: return parts.map { $0 as? String ?? ($0 as? [String: Any])?["#text"] as? String ?? "" }.joined()
        default: return ""
        }
    }

    public static func voice(_ word: String, american: Bool) -> URL {
        var c = URLComponents(string: "https://dict.youdao.com/dictvoice")!
        c.queryItems = [URLQueryItem(name: "audio", value: word), URLQueryItem(name: "type", value: american ? "2" : "1")]
        return c.url!
    }

    public static func translate(_ sentence: String) async throws -> String? {
        var request = URLRequest(url: URL(string: "https://m.youdao.com/translate")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = Data("type=AUTO&inputtext=\(sentence.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")".utf8)
        let (data, _) = try await URLSession.shared.data(for: request)
        return parseTranslation(String(decoding: data, as: UTF8.self))
    }

    static func parseTranslation(_ html: String) -> String? {
        guard let start = html.range(of: #"<ul id="translateResult">"#), let end = html.range(of: "</ul>", range: start.upperBound..<html.endIndex) else { return nil }
        let text = HTMLText.decode(html[start.upperBound..<end.lowerBound].replacingOccurrences(of: "<[^>]+>", with: "\n", options: .regularExpression))
            .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }
}
