import LuthierCore
import SwiftUI

/// One tab beside a word.
struct DictionarySource: Identifiable, Hashable {
    enum Kind: Hashable { case notes, system, builtIn, pack, wiktionary, youdao, mac, web(String), pictures, sentences }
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
        WebDictionary(id: "etymonline", name: String(localized: "Etymology"), address: "https://www.etymonline.com/word/%s"),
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

    /// The language to explain words in, where the reader chose one. Otherwise the first of the system's that isn't the one being learned.
    static let readerSetting = "explainWordsIn"
    static var chosenReader: Language? { UserDefaults.standard.string(forKey: readerSetting).flatMap { $0.isEmpty ? nil : Language($0) } }
    /// The languages of the system, and after them the one chosen for Luthier alone: that is for its interface, and by itself says less about what someone reads best.
    static var known: [Language] {
        let system = CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] ?? []
        return (system + Locale.preferredLanguages).compactMap(Language.normalized)
    }
    static func reader(of language: Language) -> Language {
        ([chosenReader].compactMap { $0 } + known).first { $0.code != language.code } ?? .english
    }
    /// Whether explanations in Chinese make sense for this reader.
    static var readsChinese: Bool { reader(of: .english).code == "zh" }

    /// Dictionaries that were fetched, the ones on their way with how far they are, and what went wrong.
    private(set) var packs: [String: PackDictionary] = [:]
    private(set) var fetching: [String: Double] = [:]
    private(set) var problems: [String: String] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    /// Called when words can be looked up in another dictionary.
    @ObservationIgnored var onPack: (PackDictionary) -> Void = { _ in }

    /// The dictionary to fetch for a language: in the reader's own, or else in another they know, or else in English.
    func pack(for language: Language) -> DictionaryPack? {
        let known = [Self.chosenReader].compactMap { $0 } + Self.known + (language == .english ? [] : [.english])
        // Someone who chose English, or whose first language is Chinese, has what they need for English in the built-in dictionary.
        if language == .english, Self.readsChinese || Self.chosenReader == .english { return nil }
        return known.lazy.filter { $0.code != language.code }.compactMap { DictionaryPack.explaining(language, in: $0) }.first
    }
    func dictionary(for language: Language) -> PackDictionary? { pack(for: language).flatMap { packs[$0.id] } }

    private static func file(_ p: DictionaryPack) -> URL { folder.appending(path: p.id + ".db") }

    private func loadPacks() {
        for p in DictionaryPack.all where packs[p.id] == nil && FileManager.default.fileExists(atPath: Self.file(p).path) { packs[p.id] = try? PackDictionary(Self.file(p), pack: p) }
    }

    func fetch(_ p: DictionaryPack) {
        guard packs[p.id] == nil, fetching[p.id] == nil else { return }
        fetching[p.id] = 0; problems[p.id] = nil
        tasks[p.id] = Task {
            defer { fetching[p.id] = nil; tasks[p.id] = nil }
            do {
                let progress = DownloadProgress { [weak self] part in Task { @MainActor in if self?.fetching[p.id] != nil { self?.fetching[p.id] = part } } }
                let (file, response) = try await URLSession.shared.download(from: p.url, delegate: progress)
                defer { try? FileManager.default.removeItem(at: file) }
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                try Task.checkCancellation()
                fetching[p.id] = 1
                let target = Self.file(p)
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try p.convert(file, to: target)
                    // It can be fetched again, so backups needn't carry it.
                    var values = URLResourceValues(); values.isExcludedFromBackup = true
                    var url = target; try? url.setResourceValues(values)
                }.value
                let d = try PackDictionary(target, pack: p)
                packs[p.id] = d
                onPack(d)
            } catch {
                if !Task.isCancelled { problems[p.id] = error is URLError ? String(localized: "The download failed. Check the internet connection and try again.") : error.localizedDescription }
            }
        }
    }
    func cancel(_ p: DictionaryPack) { tasks[p.id]?.cancel() }
    func delete(_ p: DictionaryPack) { packs[p.id] = nil; try? FileManager.default.removeItem(at: Self.file(p)) }
    static var folder: URL { Store.defaultFolder.appending(path: "Dictionaries") }

    private init() {
        let d = UserDefaults.standard
        web = d.data(forKey: "webDictionaries").flatMap { try? JSONDecoder().decode([WebDictionary].self, from: $0) } ?? []
        order = d.dictionary(forKey: "dictionaryOrder") as? [String: [String]] ?? [:]
hidden = (d.dictionary(forKey: "hiddenDictionaries") as? [String: [String]] ?? [:]).mapValues(Set.init)
        if let url = Bundle.main.url(forResource: "dictionary", withExtension: "db") { BuiltInDictionary.shared = try? BuiltInDictionary(url) }
        loadPacks()
        reload()
    }

    private func save() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(web), forKey: "webDictionaries")
        d.set(order, forKey: "dictionaryOrder")
        d.set(hidden.mapValues(Array.init), forKey: "hiddenDictionaries")
    }

    /// Everything above that the reader chose, for the other devices.
    struct Choices: Equatable { var web: [WebDictionary], order: [String: [String]], hidden: [String: Set<String>] }
    var choices: Choices {
        get { Choices(web: web, order: order, hidden: hidden) }
        set {
            if newValue.web != web { web = newValue.web }
            if newValue.order != order { order = newValue.order }
            if newValue.hidden != hidden { hidden = newValue.hidden }
        }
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
        var out = mac.filter { $0.covers(language) }.map { DictionarySource(id: "mac:" + $0.id, name: $0.name, kind: .mac, note: Device.isTouch ? String(localized: "Added by you") : String(localized: "From the Dictionary app")) }
        if let p = pack(for: language) { out.append(DictionarySource(id: "pack", name: p.to.plainTitle, kind: .pack, note: (packs[p.id] == nil ? String(localized: "\(p.name), \(p.megabytes) to download") : String(localized: "\(p.name), works offline")).capitalizedFirst)) }
        if english {
            if BuiltInDictionary.shared != nil { out.append(DictionarySource(id: "built-in", name: String(localized: "Built-in"), kind: .builtIn, note: Self.readsChinese ? String(localized: "Chinese and English, works offline") : String(localized: "Explains in English, works offline"))) }
            if Self.readsChinese { out.append(DictionarySource(id: "youdao", name: String(localized: "Youdao"), kind: .youdao, note: String(localized: "Chinese, online"))) }
        }
        out.append(DictionarySource(id: "wiktionary", name: "Wiktionary", kind: .wiktionary, note: String(localized: "Explains in English, online")))
        #if !os(macOS)
        out.append(DictionarySource(id: "system", name: "Apple", kind: .system, note: String(localized: "The dictionaries in \(Device.system), offline")))
        #endif
        out.append(DictionarySource(id: "pictures", name: String(localized: "Pictures"), kind: .pictures, note: String(localized: "Image search, online")))
        out += web.filter { $0.language == language.code }.map { DictionarySource(id: "web:" + $0.id, name: $0.name, kind: .web($0.id), note: URL(string: $0.address.replacingOccurrences(of: "%s", with: ""))?.host() ?? "") }
        out.append(DictionarySource(id: "sentences", name: String(localized: "Sentences"), kind: .sentences, note: String(localized: "From your own books")))
        let place = Dictionary((order[language.code] ?? []).enumerated().map { ($1, $0) }, uniquingKeysWith: min)
        let ranked: [(Int, DictionarySource)] = out.enumerated().map { n, s in (place[s.id] ?? 1000 + n, s) }
        return ranked.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    private func hidden(for language: Language) -> Set<String> {
        hidden[language.code] ?? (language == .english ? (Self.readsChinese ? ["wiktionary"] : []) : [])
    }
    func visible(for language: Language) -> [DictionarySource] { let off = hidden(for: language); return all(for: language).filter { !off.contains($0.id) } }
    func isVisible(_ s: DictionarySource, for language: Language) -> Bool { !hidden(for: language).contains(s.id) }
    func setVisible(_ s: DictionarySource, _ on: Bool, for language: Language) {
        var off = hidden(for: language)
        if on { off.remove(s.id) } else { off.insert(s.id) }
        hidden[language.code] = off
    }
    func move(from: IndexSet, to: Int, for language: Language) {
        var ids = all(for: language).map(\.id), before: String?
        ids.move(fromOffsets: from, toOffset: to)
        // Those only another device has keep their place, after the one they followed.
        for id in order[language.code] ?? [] {
            if !ids.contains(id) { ids.insert(id, at: before.flatMap(ids.firstIndex).map { $0 + 1 } ?? 0) }
            before = id
        }
        order[language.code] = ids
    }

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
        else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: String(localized: "This isn’t a dictionary that Luthier can read.")]) }
        try files.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        guard !files.fileExists(atPath: target.path) else { return reload() }
        try files.copyItem(at: url, to: target)
        reload()
    }
}

extension DictionaryPack {
    /// "French to Chinese"
    var name: String { String(localized: "\(from.plainName) to \(to.plainName)") }
    var megabytes: String { max(1, Int((Double(size) / 1e6).rounded())).formatted() + " MB" }
}

extension Language {
    /// "Chinese", where the script needn't be said.
    var plainName: String { tag == "zh-Hans" || tag == "zh" ? Language("zh").nameInText : tag == "zh-Hant" ? String(localized: "Traditional Chinese") : nameInText }
    /// The same where it stands by itself.
    var plainTitle: String { plainName.capitalizedFirst }
}

private final class DownloadProgress: NSObject, URLSessionTaskDelegate {
    private let report: @Sendable (Double) -> Void
    private var watching: NSKeyValueObservation?
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let report = report
        // The last part is for getting it ready.
        watching = task.progress.observe(\.fractionCompleted) { p, _ in report(min(p.fractionCompleted, 0.99)) }
    }
}
