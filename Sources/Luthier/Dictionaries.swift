import LuthierCore
import SwiftUI

/// One tab beside a word.
struct DictionarySource: Identifiable, Hashable {
    enum Kind: Hashable { case notes, system, builtIn, wiktionary, youdao, mac, web(String), pictures, sentences }
    let id: String, name: String, kind: Kind
    var note = ""
}

struct WebDictionary: Codable, Hashable, Identifiable {
    var id = UUID().uuidString
    var name: String
    /// The address, with %s where the word goes.
    var address: String
    var language = "en"

    func url(for lookup: Lookup) -> URL? {
        // It has pages only for base forms, and nothing for "rustling".
        if address.contains("etymonline.com/word/"), let base = BuiltInDictionary.shared?.base(of: lookup.key) { return url(for: base) }
        return url(for: lookup.query)
    }

    func url(for word: String) -> URL? {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return URL(string: address.replacingOccurrences(of: "%s", with: word.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
    }

    static func suggestions(for language: Language) -> [WebDictionary] {
        language == .english ? english : language.websites.map { WebDictionary(id: language.code + "-" + $0.name, name: $0.name, address: $0.address, language: language.code) }
    }

    private static let english = [
        WebDictionary(id: "cambridge", name: "Cambridge", address: "https://dictionary.cambridge.org/dictionary/english/%s"),
        WebDictionary(id: "merriam-webster", name: "Merriam-Webster", address: "https://www.merriam-webster.com/dictionary/%s"),
        WebDictionary(id: "etymonline", name: "Etymology", address: "https://www.etymonline.com/word/%s"),
        WebDictionary(id: "hp-lexicon", name: "HP Lexicon", address: "https://www.hp-lexicon.org/?s=%s"),
    ]
}

/// Which dictionaries there are, and which ones to show in what order.
@MainActor @Observable
final class Dictionaries {
    static let shared = Dictionaries()

    private(set) var mac: [AppleDictionary] = []
    private(set) var web: [WebDictionary] { didSet { save() } }
    private var order: [String: [String]] { didSet { save() } }
    private var hidden: [String: Set<String>] { didSet { save() } }

    /// Whether explanations in Chinese make sense for this reader.
    static let readsChinese = Locale.preferredLanguages.contains { $0.hasPrefix("zh") }
    static var folder: URL { Store.defaultFolder.appending(path: "Dictionaries") }

    private init() {
        let d = UserDefaults.standard
        web = d.data(forKey: "webDictionaries").flatMap { try? JSONDecoder().decode([WebDictionary].self, from: $0) } ?? []
        order = d.dictionary(forKey: "dictionaryOrder") as? [String: [String]] ?? [:]
hidden = (d.dictionary(forKey: "hiddenDictionaries") as? [String: [String]] ?? [:]).mapValues(Set.init)
        if let url = Bundle.main.url(forResource: "dictionary", withExtension: "db") { BuiltInDictionary.shared = try? BuiltInDictionary(url) }
        reload()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(web), forKey: "webDictionaries")
        d.set(order, forKey: "dictionaryOrder")
        d.set(hidden.mapValues(Array.init), forKey: "hiddenDictionaries")
    }

    /// Looks for dictionaries on this Mac again, reading their indexes in the background so lookups are instant.
    func reload() {
        #if DRIVER
        // A Mac without any dictionaries.
        if ProcessInfo.processInfo.environment["LUTHIER_BARE"] != nil { return }
        #endif
        let folder = Self.folder
        Task {
            let found = await Task.detached(priority: .userInitiated) { AppleDictionary.installed(also: folder).filter { _ = $0.languages; return true } }.value
            // Keep the ones already in memory.
            mac = found.map { d in mac.first { $0.id == d.id } ?? d }.sorted { a, b in a.name == "Collins" ? b.name != "Collins" : b.name != "Collins" && a.name < b.name }
            let dictionaries = mac
            Task.detached(priority: .utility) { for d in dictionaries where d.covers(.english) { _ = try? d.lookup("a") } }
        }
    }

    /// What can be shown for a language, in the reader's order. As in Lute, every language has its own dictionaries.
    func all(for language: Language) -> [DictionarySource] {
        let english = language == .english
        var out = mac.filter { $0.covers(language) }.map { DictionarySource(id: "mac:" + $0.id, name: $0.name, kind: .mac, note: Device.isTouch ? "Added by you" : "From the Dictionary app") }
        if english {
            if BuiltInDictionary.shared != nil { out.append(DictionarySource(id: "built-in", name: "Built-in", kind: .builtIn, note: "Chinese and English, works offline")) }
            out.append(DictionarySource(id: "youdao", name: "Youdao", kind: .youdao, note: "Chinese, online"))
        }
        out.append(DictionarySource(id: "wiktionary", name: "Wiktionary", kind: .wiktionary, note: "Explains in English, online"))
        #if !os(macOS)
        out.append(DictionarySource(id: "system", name: "Apple", kind: .system, note: "The dictionaries in \(Device.system), offline"))
        #endif
        out.append(DictionarySource(id: "pictures", name: "Pictures", kind: .pictures, note: "Image search, online"))
        out += web.filter { $0.language == language.code }.map { DictionarySource(id: "web:" + $0.id, name: $0.name, kind: .web($0.id), note: URL(string: $0.address.replacingOccurrences(of: "%s", with: ""))?.host() ?? "") }
        out.append(DictionarySource(id: "sentences", name: "Sentences", kind: .sentences, note: "From your own books"))
        let place = Dictionary((order[language.code] ?? []).enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let ranked: [(Int, DictionarySource)] = out.enumerated().map { n, s in (place[s.id] ?? 1000 + n, s) }
        return ranked.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    private func hidden(for language: Language) -> Set<String> {
        hidden[language.code] ?? (language == .english ? (Self.readsChinese ? ["wiktionary"] : ["youdao"]) : [])
    }
    func visible(for language: Language) -> [DictionarySource] { let off = hidden(for: language); return all(for: language).filter { !off.contains($0.id) } }
    func isVisible(_ s: DictionarySource, for language: Language) -> Bool { !hidden(for: language).contains(s.id) }
    func setVisible(_ s: DictionarySource, _ on: Bool, for language: Language) {
        var off = hidden(for: language)
        if on { off.remove(s.id) } else { off.insert(s.id) }
        hidden[language.code] = off
    }
    func move(from: IndexSet, to: Int, for language: Language) { var ids = all(for: language).map(\.id); ids.move(fromOffsets: from, toOffset: to); order[language.code] = ids }

    func appleDictionary(_ s: DictionarySource) -> AppleDictionary? { mac.first { "mac:" + $0.id == s.id } }
    func webDictionary(_ s: DictionarySource) -> WebDictionary? { web.first { "web:" + $0.id == s.id } }

    func add(_ w: WebDictionary) { if !web.contains(where: { $0.address == w.address && $0.language == w.language }) { web.append(w) } }
    func remove(_ s: DictionarySource) { web.removeAll { "web:" + $0.id == s.id } }

    /// Those used in Lute, named after the site when it isn't a known one.
    func addFromLute(_ found: [(language: Language, address: String)]) {
        for (language, a) in found {
            guard let host = URL(string: a.replacingOccurrences(of: "%s", with: ""))?.host()?.replacingOccurrences(of: "www.", with: "") else { continue }
            // Wiktionary is there already.
            if host.hasSuffix("wiktionary.org") { continue }
            add(WebDictionary.suggestions(for: language).first { $0.address.contains(host) } ?? WebDictionary(name: host, address: a, language: language.code))
        }
    }

    /// Copies a .dictionary bundle into Luthier's own folder.
    func install(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let files = FileManager.default, target = Self.folder.appending(path: url.lastPathComponent)
        guard url.pathExtension == "dictionary", files.isReadableFile(atPath: AppleDictionary(url).resources.appending(path: "KeyText.data").path)
        else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "This isn’t a dictionary that Luthier can read."]) }
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        guard !files.fileExists(atPath: target.path) else { return reload() }
        try files.copyItem(at: url, to: target)
        reload()
    }
}
