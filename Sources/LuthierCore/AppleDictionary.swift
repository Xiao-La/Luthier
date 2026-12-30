import Foundation

/// A read-only reader for a dictionary installed in Apple's Dictionary app (.dictionary, version 3).
public final class AppleDictionary: @unchecked Sendable {
    private struct Reference: Hashable { let chunk: Int, offset: Int }
    public let resources: URL
    private let lock = NSLock()
    /// One for Latin letters, one for everything else.
    private var index: [Bool: [String: [Reference]]] = [:]

    public init(_ bundle: URL) { resources = bundle.appending(path: "Contents/Resources") }

    private struct Info: Decodable { var CFBundleIdentifier: String?, CFBundleName: String?, CFBundleDisplayName: String?, DCSDictionaryLanguages: [[String: String]]? }
    private var info: Info? { (try? Data(contentsOf: resources.deletingLastPathComponent().appending(path: "Info.plist"))).flatMap { try? PropertyListDecoder().decode(Info.self, from: $0) } }

    public private(set) lazy var id: String = info?.CFBundleIdentifier ?? resources.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
    /// A short name for a tab.
    public private(set) lazy var name: String = {
        let short = ["net.placeless.dictionary.ccald": "Collins", "com.apple.dictionary.zh_CN-en.OCD": "Oxford Chinese", "com.apple.dictionary.NOAD": "Oxford American",
                     "com.apple.dictionary.ODE": "Oxford English", "com.apple.dictionary.OAWT": "Oxford Thesaurus", "com.apple.dictionary.OTE": "Oxford Thesaurus"]
        return short[id] ?? info?.CFBundleDisplayName ?? info?.CFBundleName ?? String(localized: "Dictionary")
    }()
    /// Languages whose words it lists; empty if it doesn't say and isn't English. Dictionaries that don't say are opened to find out.
    public private(set) lazy var languages: Set<String> = {
        if let said = info?.DCSDictionaryLanguages, !said.isEmpty { return Set(said.compactMap { $0["DCSDictionaryIndexLanguage"].flatMap(Language.normalized)?.code }) }
        return (try? loaded(latin: true)).map { $0["water"] != nil && $0["house"] != nil } == true ? ["en"] : []
    }()
    public func covers(_ language: Language) -> Bool { languages.contains(language.code) || (languages.isEmpty && language != .english) }

    /// Dictionaries for the Dictionary app: those Apple offers there as free downloads, and any others that were installed.
    public static func installed(also extra: URL? = nil) -> [AppleDictionary] {
        let files = FileManager.default
        var folders: [URL] = [], seen = Set<String>()
        #if os(macOS)
        folders = [URL.libraryDirectory.appending(path: "Dictionaries"), URL(fileURLWithPath: "/Library/Dictionaries")]
        let assets = URL(fileURLWithPath: "/System/Library/AssetsV2")
        for kind in (try? files.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil)) ?? [] where kind.lastPathComponent.hasPrefix("com_apple_MobileAsset_DictionaryServices_dictionary") {
            folders += ((try? files.contentsOfDirectory(at: kind, includingPropertiesForKeys: nil)) ?? []).map { $0.appending(path: "AssetData") }
        }
        #endif
        // Other devices have only those the reader added.
        if let extra { folders.insert(extra, at: 0) }
        return folders.flatMap { (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension == "dictionary" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map(AppleDictionary.init)
            .filter { files.isReadableFile(atPath: $0.resources.appending(path: "KeyText.data").path) && seen.insert($0.id).inserted }
    }

    private func loaded(latin: Bool) throws -> [String: [Reference]] {
        lock.lock()
        defer { lock.unlock() }
        if let known = index[latin] { return known }
        let data = try Data(contentsOf: resources.appending(path: "KeyText.data"), options: .mappedIfSafe)
        var out: [String: [Reference]] = [:]
        // Apple's own files compress the index in blocks of 8 KB; others store it in one piece.
        var blocks = 0
        var at = data.startIndex + 0x48
        func number(_ i: Int) -> Int { (0..<4).reduce(0) { $0 | Int(data[i + $1]) << (8 * $1) } }
        while at + 10 < data.endIndex, data[at + 8] == 0x78 {
            let size = number(at)
            guard size > 6, at + 4 + size <= data.endIndex, let block = Deflate.inflate(data[at + 10..<at + 4 + size], size: number(at + 4)) else { break }
            Self.read(block, from: 0, latin: latin, into: &out)
            blocks += 1
            at += 0x2000
        }
        if blocks == 0 { Self.read(data, from: 0x60, latin: latin, into: &out) }
        index[latin] = out
        return out
    }

    private static func read(_ data: Data, from start: Int, latin: Bool, into out: inout [String: [Reference]]) {
        // Compressed and plain records differ in one field: plain ones carry an extra number before the count.
        data.withUnsafeBytes { b in
            func u16(_ i: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: i, as: UInt16.self)) }
            func u32(_ i: Int) -> Int { Int(b.loadUnaligned(fromByteOffset: i, as: UInt32.self)) }
            let head = start == 0 ? 8 : 12
            var i = start
            while i + head <= b.count {
                let total = u32(i)
                if total == 0 { break }
                var p = i + head
                for _ in 0..<u32(i + head - 4) {
                    guard p + 14 <= b.count, p + 14 + u16(p + 12) <= b.count else { return }
                    let size = u16(p), length = u16(p + 12) / 2
                    // The Chinese half of a Chinese-English dictionary isn't needed for an English book.
                    if length > 0, Self.isLatin(UInt32(u16(p + 14))) == latin {
                        let key = String(decoding: (0..<length).map { UInt16(u16(p + 14 + 2 * $0)) }, as: UTF16.self).lowercased()
                        let ref = Reference(chunk: u32(p + 6), offset: u32(p + 2))
                        if !(out[key]?.contains(ref) ?? false) { out[key, default: []].append(ref) }
                    }
                    p += 2 + size
                }
                i += 4 + total
            }
        }
    }

    private static func isLatin(_ c: UInt32) -> Bool { c < 0x250 || (0x1E00..<0x1F00).contains(c) }

    private func entry(_ ref: Reference) throws -> String {
        let file = try FileHandle(forReadingFrom: resources.appending(path: "Body.data"))
        defer { try? file.close() }
        func number(_ d: Data, _ i: Int) -> Int { (0..<4).reduce(0) { $0 | Int(d[d.startIndex + i + $1]) << (8 * $1) } }
        try file.seek(toOffset: UInt64(0x40 + ref.chunk))
        let head = try file.read(upToCount: 12) ?? Data()
        guard head.count == 12, let packed = try file.read(upToCount: number(head, 0) - 8),
              // Skip the two bytes of zlib header; the size stored in front says how much comes out.
              let body = Deflate.inflate(packed.dropFirst(2), size: number(head, 8)), ref.offset + 4 <= body.count
        else { throw CocoaError(.fileReadCorruptFile) }
        let length = number(body, ref.offset), start = ref.offset + 4
        guard start + length <= body.count else { throw CocoaError(.fileReadCorruptFile) }
        return String(decoding: body[start..<start + length], as: UTF8.self)
    }

    /// Entries as HTML, or none. Falls back to likely base forms: "hurried" finds "hurry".
    public func lookup(_ term: String, language: Language = .english, base: String? = nil) throws -> [String] {
        let t = Language.word(ofKey: Tokenizer.key(term, language: language))
        guard let initial = t.unicodeScalars.first else { return [] }
        let index = try loaded(latin: Self.isLatin(initial.value))
        let direct = [t, t.hasSuffix("'s") ? String(t.dropLast(2)) : t, t.replacingOccurrences(of: "-", with: " "),
                      t.replacingOccurrences(of: "-", with: ""), t.replacingOccurrences(of: " ", with: "-")]
        if let refs = (direct + (language == .english ? Self.baseForms(t) : [base.map { Language.word(ofKey: Tokenizer.key($0, language: language)) }].compactMap { $0 })).lazy.compactMap({ index[$0] }).first { return try refs.map { Self.html(try entry($0)) } }
        // "upside" is only listed as "upside down".
        if let k = index.keys.filter({ $0.hasPrefix(t + " ") }).min(), k.count < t.count + 8 { return try index[k]!.map { Self.html(try entry($0)) } }
        return []
    }

    static func baseForms(_ t: String) -> [String] {
        var out = [t]
        if t.hasSuffix("in") { out.append(t + "g") }
        let endings: [(String, [String])] = [
            ("ies", ["y"]), ("ied", ["y"]), ("ier", ["y"]), ("iest", ["y"]), ("ily", ["y"]), ("es", ["", "e"]), ("s", [""]), ("ed", ["", "e"]),
            ("ing", ["", "e"]), ("er", ["", "e"]), ("est", ["", "e"]), ("ly", ["", "le"]),
        ]
        for w in out {
            for (end, replacements) in endings where w.hasSuffix(end) && w.count - end.count > 2 {
                let stem = String(w.dropLast(end.count))
                out += replacements.map { stem + $0 }
                if stem.last == stem.dropLast().last { out.append(String(stem.dropLast())) }
            }
        }
        out += out.filter { $0.hasSuffix("ise") || $0.hasSuffix("isation") }.map { $0.replacingOccurrences(of: "is(e|ation)$", with: "iz$1", options: .regularExpression) }
        out += out.filter { $0.contains("our") }.map { $0.replacingOccurrences(of: "our", with: "or") }
        out.append(t + "e")
        return Array(out.dropFirst())
    }

    /// Links become lookup:word, pictures dict:img/…; sounds are dropped because the dictionary doesn't include them.
    static func html(_ entry: String) -> String {
        var s = entry
        func replace(_ pattern: String, _ with: String) { s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression) }
        replace(#"(?s)<audio\b[^>]*?/>|<audio\b.*?</audio>"#, "")
        replace(#"<span class="icon-speak[^"]*"\s*/>"#, "")
        replace(#"href="x-dictionary:d:([^":]*)[^"]*""#, #"href="lookup:$1""#)
        replace(#"href="x-dictionary:r:[^"]*?id\('([^'"]+?)_\d+'\)[^"]*""#, #"href="lookup:$1""#)
        replace(#"href="x-dictionary:r:[^"]*"([^>]*)>([^<]+)"#, #"href="lookup:$2"$1>$2"#)
        replace(#"src="img/"#, #"src="dict:///img/"#)
        replace(#"<(?!br\b|img\b|hr\b)([\w:]+)((?:\s[^<>]*?)?)/>"#, "<$1$2></$1>")
        replace(#"^\s*(?:<\?xml[^>]*>\s*)?<d:entry[^>]*>"#, "<article>")
        replace(#"</d:entry>\s*$"#, "</article>")
        return s
    }
}
