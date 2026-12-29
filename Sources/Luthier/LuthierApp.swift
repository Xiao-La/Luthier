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
    /// The open book.
    var reading: String?
    var choosingFiles = false
    var pastingText = false
    var choosingLevel = false
    var showingShortcuts = false
    /// A file waiting for a place to be saved.
    var exporting: ExportFile?
    var message: Message?
    private(set) var busy: String?

    struct Message: Identifiable { let id = UUID(); let title: String; let text: String }

    init() {
        do { store = try Store() } catch { message = Message(title: "Luthier can’t open its library", text: error.localizedDescription) }
        _ = Dictionaries.shared
        Task { [store] in if let forms = await Task.detached(priority: .userInitiated, operation: { BuiltInDictionary.shared?.forms() }).value { store?.forms = forms } }
        sync = store.map(LibrarySync.init)
        sync?.onRename = { [weak self] new in if let id = self?.reading, let other = new[id] { self?.reading = other } }
        #if DRIVER
        if let path = ProcessInfo.processInfo.environment["LUTHIER_DRIVER"] { TestDriver.start(path); TestDriver.model = self }
        #endif
    }

    /// Runs a change to the library and reports it if it fails, so nothing is lost silently.
    func perform(_ change: (Store) throws -> Void) {
        guard let store else { return }
        do { try change(store) } catch { message = Message(title: "That couldn’t be saved", text: error.localizedDescription) }
    }

    func add(_ urls: [URL]) {
        guard !urls.isEmpty, busy == nil else { return }
        busy = "Adding…"
        Task {
            var problems: [String] = []
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                do {
                    let book = try await Task.detached { try BookImport.read(url) }.value
                    if store?.books.contains(where: { $0.title == book.book.title && $0.wordCount == book.book.wordCount }) == true { problems.append("“\(book.book.title)” is already in your library."); continue }
                    try store?.add(book)
                    // Opened from elsewhere while another book is being read.
                    if reading != nil { reading = book.book.id }
                } catch { problems.append("\(url.lastPathComponent): \(error.localizedDescription)") }
            }
            busy = nil
            section = .books
            if !problems.isEmpty { message = Message(title: urls.count > 1 ? "Some books weren’t added" : "The book wasn’t added", text: problems.joined(separator: "\n")) } else { askLevel() }
        }
    }

    func addSample() { if let url = Bundle.main.url(forResource: "Alice", withExtension: "epub") { add([url]) } }

    func add(text: String, title: String) {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            try Data(text.utf8).write(to: file)
            var book = try BookImport.read(file)
            let first = text.split(whereSeparator: \.isNewline).first.map { Self.title(from: String($0)) } ?? "Text"
            book.book.title = title.trimmingCharacters(in: .whitespaces).isEmpty ? first : title
            book.book.source = ""
            try store?.add(book)
            section = .books
            // Pasted to be read now.
            reading = book.book.id
            askLevel()
        } catch { message = Message(title: "The text wasn’t added", text: error.localizedDescription) }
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
        guard let store, store.terms.isEmpty, store.books.last?.language == .english, !UserDefaults.standard.bool(forKey: "askedLevel") else { return }
        UserDefaults.standard.set(true, forKey: "askedLevel")
        choosingLevel = true
    }

    func setLevel(_ count: Int) {
        guard count > 0, let dictionary = BuiltInDictionary.shared else { return }
        perform { try $0.addKnown(dictionary.common(count)) }
    }

    func export(_ words: [Term], anki: Bool) {
        guard busy == nil, let store else { return }
        if !anki { exporting = ExportFile(data: Data(Export.csv(words).utf8), type: .commaSeparatedText, name: "Luthier Words"); return }
        busy = "Preparing \(words.count.formatted()) cards…"
        Task {
            var cards: [Card] = []
            for t in words {
                let english = t.language == .english ? BuiltInDictionary.shared : nil, example = store.examples(of: t.key, limit: 1, pages: 12).first
                let entry = english?.lookup(t.key, as: example.flatMap { PartOfSpeech.of(t.text, in: $0.sentence) }).first
                let meaning = store.meaning(of: t)
                cards.append(Card(term: t, meaning: meaning.isEmpty ? (entry.map { ($0.chinese.isEmpty || !Dictionaries.readsChinese ? $0.english : $0.chinese).joined(separator: "\n") } ?? "") : meaning,
                                  phonetic: english?.phonetic(of: t.key) ?? t.language.reading(of: t.text) ?? "", sentence: example?.sentence ?? "", source: example?.book ?? "", picture: store.pictureKey(for: t).flatMap { store.picture(for: $0) }))
                await Task.yield()
            }
            let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).apkg")
            defer { try? FileManager.default.removeItem(at: file) }
            do {
                try Export.anki(cards, to: file)
                exporting = ExportFile(data: try Data(contentsOf: file), type: UTType(filenameExtension: "apkg") ?? .data, name: "Luthier Words.apkg")
            } catch { message = Message(title: "The words couldn’t be exported", text: error.localizedDescription) }
            busy = nil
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
        busy = "Importing from Lute…"
        Task {
            do {
                let contents = try await Task.detached { try LuteImport.read() }.value
                let r = try store.merge(books: contents.books, terms: contents.terms, pictures: contents.pictures)
                Dictionaries.shared.addFromLute(contents.dictionaries)
                message = Message(title: "Imported from Lute", text: "\(r.books) books, \(r.terms.formatted()) words and \(r.pictures) pictures were added or updated. Lute’s own data wasn’t changed.")
            } catch { message = Message(title: "Lute’s library couldn’t be read", text: error.localizedDescription) }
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
        #if os(macOS)
        // Popovers, alerts and the settings window follow the app, not the theme of this view.
        .onChange(of: themes.forced, initial: true) { NSApp.appearance = themes.forced.map { NSAppearance(named: $0 == .dark ? .darkAqua : .aqua)! } }
        #endif
        .fileImporter(isPresented: $model.choosingFiles, allowedContentTypes: [.epub, .plainText], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { model.add(urls) }
        }
        .fileExporter(isPresented: Binding(get: { model.exporting != nil }, set: { if !$0 { model.exporting = nil } }), document: model.exporting, contentType: model.exporting?.type ?? .data, defaultFilename: model.exporting?.name) {
            if case .failure(let e) = $0 { model.message = .init(title: "The file couldn’t be saved", text: e.localizedDescription) }
        }
        .sheet(isPresented: $model.choosingLevel) { LevelView().environment(\.theme, theme) }
        .sheet(isPresented: $model.pastingText) { PasteTextView().environment(\.theme, theme) }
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
            Tab("Settings", systemImage: "gearshape", value: AppModel.Section.settings) { page { SettingsView() } }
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
    static let writableContentTypes = [UTType.commaSeparatedText, UTType(filenameExtension: "apkg") ?? .data, .data]
    var data: Data, type: UTType, name: String
    init(data: Data, type: UTType, name: String) { self.data = data; self.type = type; self.name = name }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
