import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One meaning of a word, and what to look for to see it.
public struct PictureSearch: Hashable, Sendable {
    public let label: String, words: [String]
    public init(label: String, words: [String]) { self.label = label; self.words = words }
}

/// Finds pictures for a word on the web, the way Lute does: Bing first, Openverse if that gives nothing. Only the word is sent.
public enum Pictures {
    public struct Result: Identifiable, Hashable, Sendable {
        public let thumbnail: URL, full: URL
        public let title: String
        public var id: URL { thumbnail }
        public init(thumbnail: URL, full: URL, title: String) { self.thumbnail = thumbnail; self.full = full; self.title = title }
    }

    static let browser = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    private static func get(_ url: URL) async throws -> Data {
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue(browser, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: r)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// The results of several searches, taking one of each in turn.
    public static func search(_ several: [String], language: Language) async throws -> [Result] {
        let lists = try await withThrowingTaskGroup(of: (Int, [Result]).self) { group in
            for (i, words) in several.enumerated() { group.addTask { (i, try await search(words, language: language)) } }
            var out = [[Result]](repeating: [], count: several.count)
            for try await (i, found) in group { out[i] = found }
            return out
        }
        return mixed(lists)
    }

    public static func mixed(_ lists: [[Result]]) -> [Result] {
        var seen = Set<URL>(), titles = Set<String>(), out: [Result] = []
        for i in 0..<(lists.map(\.count).max() ?? 0) {
            // The same picture is often offered by several shops.
            for list in lists where i < list.count && seen.insert(list[i].thumbnail).inserted && (list[i].title.isEmpty || titles.insert(list[i].title).inserted) { out.append(list[i]) }
        }
        return out
    }

    /// Without this the results follow the country the device is in: in China "trunk" is about networks and "grunt" about programming.
    static func market(_ language: Language) -> [URLQueryItem] {
        let l = Locale.Language(identifier: Locale.Language(identifier: language.tag).maximalIdentifier), region = l.region?.identifier ?? "US"
        return [.init(name: "mkt", value: "\(language.code)-\(region)"), .init(name: "setlang", value: language.code), .init(name: "cc", value: region)] + (language == .english ? [.init(name: "ensearch", value: "1")] : [])
    }

    /// Pages in another script are about something else that happens to have the same name.
    static func isForeign(_ title: String, to language: Language) -> Bool {
        !language.isWide && language.code != "ko" && title.unicodeScalars.contains { (0x3040...0x9FFF).contains($0.value) || (0xAC00...0xD7A3).contains($0.value) }
    }

    public static func search(_ words: String, language: Language = .english) async throws -> [Result] {
        var bing = URLComponents(string: "https://www.bing.com/images/async")!
        bing.queryItems = [.init(name: "q", value: words), .init(name: "first", value: "1"), .init(name: "count", value: "35"), .init(name: "mmasync", value: "1"), .init(name: "adlt", value: "strict")] + market(language)
        if let data = try? await get(bing.url!) {
            let found = parseBing(String(decoding: data, as: UTF8.self)).filter { !isForeign($0.title, to: language) }
            if !found.isEmpty { return found }
        }
        try Task.checkCancellation()
        var open = URLComponents(string: "https://api.openverse.org/v1/images/")!
        open.queryItems = [.init(name: "q", value: words), .init(name: "page_size", value: "20")]
        struct Page: Decodable { struct Item: Decodable { var title: String?, url: String, thumbnail: String? }; var results: [Item] }
        return try JSONDecoder().decode(Page.self, from: try await get(open.url!)).results.compactMap { i in
            guard let full = URL(string: i.url) else { return nil }
            return Result(thumbnail: i.thumbnail.flatMap(URL.init) ?? full, full: full, title: i.title ?? "")
        }
    }

    static func parseBing(_ html: String) -> [Result] {
        struct Item: Decodable { var murl: String?, turl: String?, t: String? }
        let regex = try! NSRegularExpression(pattern: #" m="(\{.*?\})""#), s = html as NSString
        var seen = Set<URL>()
        return regex.matches(in: html, range: NSRange(location: 0, length: s.length)).compactMap { m in
            guard let item = try? JSONDecoder().decode(Item.self, from: Data(HTMLText.decode(s.substring(with: m.range(at: 1))).utf8)),
                  let t = item.turl.flatMap(URL.init), t.scheme == "https", seen.insert(t).inserted else { return nil }
            return Result(thumbnail: t, full: item.murl.flatMap(URL.init) ?? t, title: item.t ?? "")
        }
    }

    /// The picture, made small enough to keep. Many sites refuse to serve the original, so the preview is the fallback.
    public static func download(_ r: Result) async throws -> Data {
        if r.full.scheme == "https", let data = try? await get(r.full), let small = reduced(data) { return small }
        guard let small = reduced(try await get(r.thumbnail)) else { throw URLError(.cannotDecodeContentData) }
        return small
    }

    /// Any image as a JPEG at most 720 pixels wide or high.
    public static func reduced(_ data: Data, to side: Int = 720) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                                                         kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        // JPEG has no transparency; put the picture on white.
        guard let canvas = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.setFillColor(CGColor(gray: 1, alpha: 1)); canvas.fill(all); canvas.draw(image, in: all)
        let out = NSMutableData()
        guard let flat = canvas.makeImage(), let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}
