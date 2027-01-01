import LuthierCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct LuthierApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        window
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Books…") { model.choosingFiles = true }.keyboardShortcut("o")
                Button("Paste Text…") { model.pastingText = true }.keyboardShortcut("n")
                Button("Import from Lute…") { model.importLute() }.disabled(!model.hasLute)
                Button("Export to Lute…") { model.exportToLute() }.disabled(!model.hasLibrary)
            }
            CommandGroup(before: .toolbar) {
                Button("Larger Text") { TextSettings.changeSize(by: 1) }.keyboardShortcut("+")
                Button("Smaller Text") { TextSettings.changeSize(by: -1) }.keyboardShortcut("-")
                Button("Automatic Size") { TextSettings.changeSize(by: 0) }.keyboardShortcut("0")
                Divider()
            }
            CommandGroup(replacing: .help) { Button("Keyboard Shortcuts") { model.showingShortcuts = true }.keyboardShortcut("/") }
        }
        #if os(macOS)
        Settings { ThemedSettings().environment(model) }
        #endif
    }
}

extension LuthierApp {
    private var root: some View { RootView().environment(model).onOpenURL { model.add([$0]) } }
    #if os(macOS)
    private var window: some Scene {
        Window("Luthier", id: "main") { root.frame(minWidth: 760, minHeight: 540) }.defaultSize(width: 1280, height: 860)
    }
    #else
    private var window: some Scene { WindowGroup { root } }
    #endif
}

#if os(macOS)
private struct ThemedSettings: View {
    private var themes = ThemeSettings()
    var body: some View { SettingsView().environment(\.theme, themes.name.theme) }
}
#endif

@MainActor @Observable
final class AppModel {
    enum Section: Hashable { case books, words, activity, settings }

    private(set) var store: Store?
    private(set) var sync: LibrarySync?
    var section: Section? = .books
    /// The book whose words were asked for.
    var wordsOf: String?
    /// The open book.
    var reading: String?
    var choosingFiles = false
    var pastingText = false
    /// The language someone is about to start reading in.
    var settingUp: Language?
    var showingShortcuts = false
    /// A file waiting for a place to be saved.
    var exporting: ExportFile?
    var message: Message?
    private(set) var busy: String?

    struct Message: Identifiable { let id = UUID(); let title: String; let text: String }

    init() {
        do { store = try Store() } catch { message = Message(title: String(localized: "Luthier can’t open its library"), text: error.localizedDescription) }
        _ = Dictionaries.shared
        Dictionaries.shared.onPack = { [weak self] in self?.use($0) }
        Task { [weak self] in
            if let forms = await Task.detached(priority: .userInitiated, operation: { BuiltInDictionary.shared?.forms() }).value { self?.englishForms = forms }
            self?.gatherForms()
        }
        sync = store.map(LibrarySync.init)
        sync?.onRename = { [weak self] new in if let id = self?.reading, let other = new[id] { self?.reading = other } }
        #if DRIVER
        if let path = ProcessInfo.processInfo.environment["LUTHIER_DRIVER"] { TestDriver.start(path); TestDriver.model = self }
        #endif
    }

    @ObservationIgnored private var englishForms: [String: String] = [:]
    /// Which words of the books are forms of others, as far as the dictionaries here know.
    func gatherForms() {
        guard let store else { return }
        var forms = englishForms
        for l in store.languages where l != .english { if let d = Dictionaries.shared.dictionary(for: l) { forms.merge(d.forms(among: store.words(in: l))) { a, _ in a } } }
        if forms != store.forms { store.forms = forms }
    }

    /// A dictionary has arrived: it knows forms, and how hard words are.
    private func use(_ d: PackDictionary) { gatherForms(); applyLevel(d.pack.from) }

    /// Runs a change to the library and reports it if it fails, so nothing is lost silently.
    func perform(_ change: (Store) throws -> Void) {
        guard let store else { return }
        do { try change(store) } catch { message = Message(title: String(localized: "That couldn’t be saved"), text: error.localizedDescription) }
    }

    func add(_ urls: [URL]) {
        guard !urls.isEmpty, busy == nil else { return }
        busy = String(localized: "Adding…")
        Task {
            var problems: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let book = try await Task.detached { try BookImport.read(url) }.value
                    if store?.books.contains(where: { $0.title == book.book.title && $0.wordCount == book.book.wordCount }) == true { problems.append(String(localized: "“\(book.book.title)” is already in your library.")); continue }
                    try store?.add(book)
                    // Opened from elsewhere while another book is being read.
                    if reading != nil { reading = book.book.id }
                } catch { problems.append("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
            busy = nil
            section = .books
            if !problems.isEmpty { message = Message(title: urls.count > 1 ? String(localized: "Some books weren’t added") : String(localized: "The book wasn’t added"), text: problems.joined(separator: "\n")) } else { askLevel() }
        }
    }

    func addSample() { if let url = Bundle.main.url(forResource: "Alice", withExtension: "epub") { add([url]) } }

    func add(text: String, title: String) {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try Data(text.utf8).write(to: file)
            var book = try BookImport.read(file)
            let first = text.split(whereSeparator: \.isNewline).first.map { Self.title(from: String($0)) } ?? String(localized: "Text")
            book.book.title = title.trimmingCharacters(in: .whitespaces).isEmpty ? first : title
            book.book.source = ""
            try store?.add(book)
            section = .books
            // Pasted to be read now.
            reading = book.book.id
            askLevel()
        } catch { message = Message(title: String(localized: "The text wasn’t added"), text: error.localizedDescription) }
    }

    /// The start of a text, cut between words.
    private static func title(from line: String) -> String {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.count > 50 else { return line }
        let start = line.prefix(50)
        return (start.lastIndex(of: " ").map { start[..<$0] } ?? start).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…"
    }

    /// Once, when someone starts without any words.
    private func askLevel() {
        guard let store, let book = store.books.max(by: { $0.added < $1.added }) else { return }
        let language = book.language, setting = language == .english ? "askedLevel" : "askedLevel." + language.code
        gatherForms(); applyLevel(language)
        guard language == .english || Dictionaries.shared.pack(for: language) != nil, !UserDefaults.standard.bool(forKey: setting), !store.terms.values.contains(where: { $0.language.code == language.code }) else { return }
        UserDefaults.standard.set(true, forKey: setting)
        settingUp = language
    }

    /// `level` is a number of common words for English, and a difficulty for other languages.
    func setLevel(_ level: Double, for language: Language) {
        guard level > 0 else { return }
        if language == .english { if let d = BuiltInDictionary.shared { perform { try $0.addKnown(d.common(Int(level))) } }; return }
        UserDefaults.standard.set(level, forKey: "level." + language.code)
        applyLevel(language)
    }

    /// Other languages have no list of common words to go by, so it is done for the words of the books there are, and again with every new book.
    private func applyLevel(_ language: Language) {
        let level = UserDefaults.standard.double(forKey: "level." + language.code)
        guard language != .english, level > 0, let d = Dictionaries.shared.dictionary(for: language) else { return }
        perform { try $0.addKnown(d.known(among: $0.words(in: language), upTo: level).map(Language.word), language: language) }
    }

    /// What you noted about a word, or else the first meanings in the dictionary for its language.
    func meaning(of term: Term, in sentence: String) -> String {
        let mine = store?.meaning(of: term) ?? ""
        if !mine.isEmpty { return mine }
        let part = PartOfSpeech.of(term.text, in: sentence)
        if term.language == .english { return BuiltInDictionary.shared?.lookup(term.key, as: part).first?.summary(inChinese: Dictionaries.readsChinese).split(separator: "\n").prefix(3).joined(separator: "\n") ?? "" }
        let entry = Dictionaries.shared.dictionary(for: term.language)?.lookup(term.language.keepsCapitals ? term.text : Language.word(ofKey: term.key), base: term.language.baseForm(of: term.text, in: sentence)).first
        return entry?.layout.lines(translated: true).prefix(3).joined(separator: "\n") ?? ""
    }

    func export(_ words: [Term], anki: Bool) {
        guard busy == nil, let store else { return }
        if !anki { exporting = ExportFile(data: Data(Export.csv(words).utf8), type: .commaSeparatedText, name: String(localized: "Luthier Words")); return }
        busy = String(localized: "Preparing \(words.count) cards…")
        Task {
            var cards: [Card] = []
            for t in words {
                let english = t.language == .english ? BuiltInDictionary.shared : nil, example = store.examples(of: t.key, limit: 1, pages: 12).first
                let entry = english?.lookup(t.key, as: example.flatMap { PartOfSpeech.of(t.text, in: $0.sentence) }).first
                let meaning = store.meaning(of: t)
                cards.append(Card(term: t, meaning: meaning.isEmpty ? (entry?.summary(inChinese: Dictionaries.readsChinese) ?? "") : meaning,
                                  phonetic: english?.phonetic(of: t.key) ?? t.language.reading(of: t.text) ?? "", sentence: example?.sentence ?? "", source: example?.book ?? "", picture: store.pictureKey(for: t).flatMap { store.picture(for: $0) }))
                await Task.yield()
            }
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).apkg")
            defer { try? FileManager.default.removeItem(at: file) }
            do {
                try Export.anki(cards, to: file)
                exporting = ExportFile(data: try Data(contentsOf: file), type: UTType(filenameExtension: "apkg") ?? .data, name: String(localized: "Luthier Words") + ".apkg")
            } catch { message = Message(title: String(localized: "The words couldn’t be exported"), text: error.localizedDescription) }
            busy = nil
        }
    }

    var hasLibrary: Bool { store.map { !$0.books.isEmpty || !$0.terms.isEmpty } ?? false }

    func exportToLute() {
        guard busy == nil, let store else { return }
        busy = String(localized: "Preparing files for Lute…")
        Task {
            await Task.yield()
            let files = store.luteFiles()
            let data = await Task.detached { LuteExport.pack(files) }.value
            busy = nil
            exporting = ExportFile(data: data, type: .zip, name: String(localized: "Luthier for Lute"))
        }
    }

    /// The language settings are shown for.
    var language: Language {
        get { chosenLanguage ?? store?.books.first { $0.id == reading }?.language ?? store?.languages.first ?? .english }
        set { chosenLanguage = newValue }
    }
    private var chosenLanguage: Language?
    var languages: [Language] { let l = store?.languages ?? []; return l.isEmpty ? [.english] : l }

    var hasLute: Bool { FileManager.default.fileExists(atPath: LuteImport.defaultPath) }

    func importLute() {
        guard busy == nil, let store else { return }
        busy = String(localized: "Importing from Lute…")
        Task {
            do {
                let contents = try await Task.detached { try LuteImport.read() }.value
                let r = try store.merge(books: contents.books, terms: contents.terms, pictures: contents.pictures)
                Dictionaries.shared.addFromLute(contents.dictionaries)
                message = Message(title: String(localized: "Imported from Lute"), text: String(localized: "\(r.books) books, \(r.terms) words and \(r.pictures) pictures were added or updated. Lute’s own data wasn’t changed."))
            } catch { message = Message(title: String(localized: "Lute’s library couldn’t be read"), text: error.localizedDescription) }
            busy = nil
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    private var themes = ThemeSettings()

    var body: some View {
        @Bindable var model = model
        let theme = themes.name.theme
        Group {
            if let store = model.store {
                if let id = model.reading, let book = store.books.first(where: { $0.id == id }) {
                    #if os(macOS)
                    ReaderView(book: book).id(id)
                    #else
                    NavigationStack { ReaderView(book: book) }.id(id)
                    #endif
                } else {
                    LibraryWindow()
                }
            } else { theme.paper }
        }
        .environment(\.theme, theme)
        .tint(theme.accent)
        .foregroundStyle(theme.ink)
        .preferredColorScheme(themes.forced)
        .modifier(OptionalSync(sync: model.sync))
        .task { await Updates.shared.watch() }
        #if os(macOS)
        // Popovers, alerts and the settings window follow the app, not the theme of this view.
        .onChange(of: themes.forced, initial: true) { NSApp.appearance = themes.forced.map { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua)! } }
        #endif
        .fileImporter(isPresented: $model.choosingFiles, allowedContentTypes: [.epub, .plainText], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { model.add(urls) }
        }
        .fileExporter(isPresented: Binding(get: { model.exporting != nil }, set: { if !$0 { model.exporting = nil } }), document: model.exporting, contentType: model.exporting?.type ?? .data, defaultFilename: model.exporting?.name) {
            if case .failure(let e) = $0 { model.message = .init(title: String(localized: "The file couldn’t be saved"), text: e.localizedDescription) }
        }
        .sheet(item: $model.settingUp) { SetupView(language: $0).environment(model).environment(\.theme, theme) }
        .sheet(isPresented: $model.pastingText) { PasteTextView().environment(model).environment(\.theme, theme) }
        .sheet(isPresented: $model.showingShortcuts) { ShortcutsView().environment(\.theme, theme) }
        .alert(model.message?.title ?? "", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: { Text(model.message?.text ?? "") }
    }
}

private struct OptionalSync: ViewModifier {
    let sync: LibrarySync?
    func body(content: Content) -> some View { if let sync { content.modifier(SyncWithApp(sync: sync)) } else { content } }
}

struct LibraryWindow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass

    #if os(macOS)
    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.section) {
                Label("Books", systemImage: "books.vertical").tag(AppModel.Section.books)
                Label("Words", systemImage: "character.book.closed").tag(AppModel.Section.words)
                Label("Activity", systemImage: "chart.bar").tag(AppModel.Section.activity)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180, max: 240)
            .safeAreaInset(edge: .bottom) {
                if let newer = Updates.shared.newer {
                    Link(destination: Release.page) { Label("Luthier \(newer) is available", systemImage: "arrow.down.circle").font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.bottom, 14)
                }
            }
        } detail: {
            Group {
                switch model.section ?? .books {
                case .books, .settings: BooksView()
                case .words: WordsView()
                case .activity: StatsView()
                }
            }
            .background(theme.paper).barBackground(theme.paper).overlay(alignment: .bottom) { busy }
        }
    }
    #else
    var body: some View {
        TabView(selection: Binding(get: { model.section ?? .books }, set: { model.section = $0 })) {
            Tab("Books", systemImage: "books.vertical", value: AppModel.Section.books) { page { BooksView() } }
            Tab("Words", systemImage: "character.book.closed", value: AppModel.Section.words) { page { WordsView() } }
            Tab("Activity", systemImage: "chart.bar", value: AppModel.Section.activity) { page { StatsView() } }
            Tab("Settings", systemImage: "gearshape", value: AppModel.Section.settings) { page { SettingsView() } }.badge(Updates.shared.newer == nil ? 0 : 1)
        }
    }
    private func page(@ViewBuilder _ content: () -> some View) -> some View {
        let c = content()
        // On an iPad the tabs at the top already say where you are.
        return NavigationStack { c.background(theme.paper, ignoresSafeAreaEdges: .all).barBackground(theme.paper).navigationBarTitleDisplayMode(sizeClass == .compact ? .large : .inline) }.overlay(alignment: .bottom) { busy }
    }
    #endif

    @ViewBuilder private var busy: some View {
        if let busy = model.busy {
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text(busy) }
                .padding(.horizontal, 18).padding(.vertical, 10).background(theme.surface, in: .capsule)
                .shadow(color: .black.opacity(0.15), radius: 12, y: 4).padding(24)
        }
    }
}

struct ExportFile: FileDocument {
    static let readableContentTypes = [UTType.data]
    static let writableContentTypes = [UTType.commaSeparatedText, UTType(filenameExtension: "apkg") ?? .data, .zip, .data]
    var data: Data, type: UTType, name: String
    init(data: Data, type: UTType, name: String) { self.data = data; self.type = type; self.name = name }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
