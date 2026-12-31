import LuthierCore
import SwiftUI

struct WordsView: View {
    enum Filter: Hashable { case open, new, learning, all, status(Status) }
    enum Source: Hashable { case all, language(String), book(String) }
    typealias Row = Store.WordRow

    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var search = ""
    @State private var filter = Filter.learning
    @State private var source = Source.all
    @State private var selection = Set<String>()
    @State private var order = Self.newest
    @State private var rows: [Row] = []
    @State private var deleting: Set<String>?
    @State private var editing: Lookup?
    @State private var translating = false
    @State private var reviewing: [Recall]?

    private var store: Store { model.store! }

    private static let newest = [KeyPathComparator(\Row.term.created, order: .reverse)]
    private static let frequent = [KeyPathComparator(\Row.count, order: .reverse)]
    private var book: String? { if case .book(let id) = source { id } else { nil } }
    private var bookTitle: String? { book.flatMap { id in store.books.first { $0.id == id }?.title } }

    private func refresh() {
        // It may have been deleted.
        if book != nil, bookTitle == nil { source = .all }
        let matching = store.wordRows(in: book, new: filter == .open || filter == .new).filter { r in
            let t = r.term
            if case .language(let code) = source, t.language.code != code { return false }
            switch filter {
            case .open where !r.isNew && !t.status.isLearning: return false
            case .new where !r.isNew: return false
            case .learning where !t.status.isLearning: return false
            case .status(let s) where t.status != s: return false
            default: break
            }
            if search.isEmpty || t.text.localizedStandardContains(search) || t.translation.localizedStandardContains(search) { return true }
            return t.tags.contains { $0.localizedStandardContains(search) }
        }
        rows = matching.sorted(using: order + [KeyPathComparator(\Row.term.key)])
    }

    /// A book starts with what is worth learning in it.
    private func choose(_ new: Source) {
        let had = book != nil
        source = new; selection = []
        if book != nil, !had { filter = .open; order = Self.frequent } else if book == nil, had { filter = .learning; order = Self.newest }
        refresh()
    }

    private func takeRequest() { if let id = model.wordsOf { model.wordsOf = nil; choose(.book(id)) } }

    private func open(_ key: String) {
        guard let t = rows.first(where: { $0.id == key })?.term else { return }
        let sentence = store.examples(of: key, limit: 1, pages: 12).first?.sentence ?? ""
        // The list has words in small letters, but German nouns aren't.
        let found = Tokenizer.tokens(in: sentence, language: t.language).first { $0.key == key }
        let text = t.language.keepsCapitals && store.terms[key] == nil ? found.map { (sentence as NSString).substring(with: $0.range) } ?? t.text : t.text
        translating = false
        editing = Lookup(key: key, text: text, sentence: sentence, range: NSRange(), rect: .zero, offset: found?.range.location ?? 0)
    }

    var body: some View {
        list
        .overlay { if rows.isEmpty { Text(search.isEmpty ? "No words here yet." : "No words match “\(search)”.").foregroundStyle(theme.muted) } }
        .contextMenu(forSelectionType: String.self) { keys in
            if !keys.isEmpty {
                if keys.count == 1 { Button("Open") { keys.first.map(open) } }
                Menu("Status") { ForEach(Status.allCases) { s in Button(s.name) { set(s, for: keys) } } }
                if case let saved = saved(keys), !saved.isEmpty {
                    Divider()
                    Button("Delete…", role: .destructive) { deleting = saved }
                }
            }
        } primaryAction: { keys in keys.first.map(open) }
        .sheet(isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            GeometryReader { g in
                if let editing {
                    WordPanel(lookup: editing, book: book, isSheet: true, translating: $translating, window: g.size, covered: 0, word: .zero, marked: false, highlight: {}, copy: {},
                              open: { word in self.editing = Lookup(key: Tokenizer.key(word, language: editing.language), text: word, sentence: editing.sentence, range: NSRange(), rect: .zero) }, close: { self.editing = nil })
                }
            }
            #if os(macOS)
            .frame(width: 720, height: 470)
            #else
            .ignoresSafeArea(.keyboard).presentationSizing(.page)
            #endif
            .background(theme.surface).environment(model).environment(\.theme, theme)
        }
        .sheet(isPresented: Binding(get: { reviewing != nil }, set: { if !$0 { reviewing = nil } })) { ReviewView(recalls: reviewing ?? []).environment(model).environment(\.theme, theme) }
        #if os(macOS)
        .onDeleteCommand { if case let saved = saved(selection), !saved.isEmpty { deleting = saved } }
        .navigationSubtitle(rows.count.formatted())
        #endif
        .alert("Delete \(deleting?.count ?? 0) words?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { keys in
            Button("Delete", role: .destructive) { model.perform { try $0.delete(terms: Array(keys)) }; selection = [] }
        } message: { _ in Text("Their translations and tags are lost, and the words count as new again.") }
        .navigationTitle(Device.isTouch ? bookTitle ?? String(localized: "Words") : String(localized: "Words"))
        .searchable(text: $search, prompt: "Search")
        .toolbar {
            ToolbarItem {
                let picker = Picker("Words From", selection: Binding(get: { source }, set: choose)) {
                    Text("All Books").tag(Source.all)
                    if store.termLanguages.count > 1 { Section("Language") { ForEach(store.termLanguages) { Text($0.name).tag(Source.language($0.code)) } } }
                    Section("Book") { ForEach(store.books.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }) { Text($0.title).tag(Source.book($0.id)) } }
                }
                #if os(macOS)
                picker.pickerStyle(.menu).frame(maxWidth: 240).help("Which words to show")
                #else
                Menu { picker.pickerStyle(.inline) } label: { Label("Words From", systemImage: source == .all ? "book.closed" : "book.closed.fill") }
                #endif
            }
            ToolbarItem {
                Picker("Show", selection: $filter) {
                    Text("New and Learning").tag(Filter.open)
                    Text("New").tag(Filter.new)
                    Text("Learning").tag(Filter.learning)
                    Text("All Saved Words").tag(Filter.all)
                    Divider()
                    ForEach(Status.allCases) { Text($0.name).tag(Filter.status($0)) }
                }.pickerStyle(.menu)
            }
            #if !os(macOS)
            ToolbarItem {
                Menu {
                    Button("Most Frequent First") { order = Self.frequent }
                    Button("Newest First") { order = Self.newest }
                    Button("A to Z") { order = [KeyPathComparator(\Row.term.key)] }
                    Button("By Status") { order = [KeyPathComparator(\Row.rank)] }
                } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
            }
            #endif
            ToolbarItem {
                Button { reviewing = store.recalls(of: learning.shuffled(), in: book) } label: { Label("Review", systemImage: "rectangle.and.pencil.and.ellipsis") }
                    .disabled(learning.isEmpty).help("Recall some of the words you’re learning")
            }
            ToolbarItem {
                Menu {
                    Button("To Anki…") { export(anki: true) }
                    Button("To a Spreadsheet…") { export(anki: false) }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }.disabled(rows.isEmpty).help(selection.isEmpty ? "Export the words shown" : "Export the selected words")
            }
        }
        .onAppear { takeRequest(); refresh() }
        .onChange(of: model.wordsOf) { takeRequest() }
        .onChange(of: search) { refresh() }
        .onChange(of: filter) { selection = []; refresh() }
        .onChange(of: order) { refresh() }
        .onChange(of: store.termsVersion) { refresh() }
    }

    #if os(macOS)
    private var list: some View {
        Table(rows, selection: $selection, sortOrder: $order) {
            TableColumn("Word", value: \.term.key) { r in
                let t = r.term
                HStack(spacing: 6) {
                    Text(t.text).font(.custom("Georgia", size: 15))
                    if store.pictured.contains(t.key) { Image(systemName: "photo").font(.system(size: 10)).foregroundStyle(theme.muted).accessibilityLabel("Has a picture") }
                }
            }.width(min: 90, ideal: 150)
            TableColumn("Times", value: \.count) { Text($0.count == 0 ? "" : $0.count.formatted()).monospacedDigit().foregroundStyle(theme.muted) }.width(min: 44, ideal: 56)
            TableColumn("Translation", value: \.term.translation) { Text($0.term.translation.replacingOccurrences(of: "\n", with: " ")).help($0.term.translation) }.width(min: 120, ideal: 340)
            TableColumn("Status", value: \.rank) { r in
                HStack(spacing: 7) {
                    Circle().fill(r.isNew ? theme.barUnknown : theme.color(r.term.status)).frame(width: 9, height: 9)
                    Text(r.isNew ? String(localized: "New") : r.term.status.name)
                }
            }.width(min: 90, ideal: 110)
            TableColumn("Tags") { Text($0.term.tags.joined(separator: ", ")).foregroundStyle(theme.muted) }.width(min: 60, ideal: 110)
            TableColumn("Added", value: \.term.created) { Text($0.isNew ? "" : $0.term.created.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(theme.muted) }.width(min: 90, ideal: 110)
        }
        .scrollContentBackground(.hidden)
        #if os(macOS)
        .alternatingRowBackgrounds(.disabled)
        #endif
    }
    #else
    private var list: some View {
        List(selection: $selection) {
            if let bookTitle {
                Text(bookTitle + "  ·  " + String(localized: "\(rows.count) words")).font(.system(size: 13)).foregroundStyle(theme.muted).lineLimit(2)
                    .listRowBackground(theme.paper).listRowSeparator(.hidden).selectionDisabled()
            }
            ForEach(rows) { r in
            let t = r.term
            Button { open(t.key) } label: {
                HStack(spacing: 12) {
                    Circle().fill(r.isNew ? theme.barUnknown : theme.color(t.status)).frame(width: 10, height: 10).accessibilityLabel(r.isNew ? String(localized: "New") : t.status.name)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(t.text).font(.custom("Georgia", size: 17))
                            if store.pictured.contains(t.key) { Image(systemName: "photo").font(.system(size: 11)).foregroundStyle(theme.muted).accessibilityLabel("Has a picture") }
                        }
                        if !t.translation.isEmpty { Text(t.translation.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 14)).foregroundStyle(theme.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                    if r.count > 0 { Text(verbatim: "\(r.count.formatted())×").font(.system(size: 14)).monospacedDigit().foregroundStyle(theme.muted).accessibilityLabel("Occurs \(r.count) times") }
                }.contentShape(.rect)
            }
            .buttonStyle(.plain).listRowBackground(theme.paper).listRowSeparatorTint(theme.line)
            .swipeActions { if !r.isNew { Button("Delete", role: .destructive) { deleting = saved([t.key]) } }; Button("Known") { set(.known, for: [t.key]) }.tint(.green) }
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }
    #endif

    /// Those shown, or selected, that stand in a sentence somewhere.
    private var learning: [Term] {
        rows.filter { !$0.isNew && $0.count > 0 && $0.term.status.isLearning && (selection.isEmpty || selection.contains($0.id)) }.map(\.term)
    }

    private func export(anki: Bool) {
        let words = selection.isEmpty ? rows : rows.filter { selection.contains($0.id) }
        model.export(words.map(\.term), anki: anki)
    }

    /// What there is to delete: in a book a row stands for all forms of the word.
    private func saved(_ keys: Set<String>) -> Set<String> {
        book == nil ? keys.filter { store.terms[$0] != nil } : Set(keys.flatMap(store.savedForms))
    }

    private func set(_ status: Status, for keys: Set<String>) {
        model.perform { store in
            try store.save(rows.filter { keys.contains($0.id) }.map { r in var t = store.terms[r.id] ?? r.term; t.status = status; return t })
        }
    }
}
