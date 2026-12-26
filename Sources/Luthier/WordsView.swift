import LuthierCore
import SwiftUI

struct WordsView: View {
    enum Filter: Hashable { case learning, all, status(Status) }

    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var search = ""
    @State private var filter = Filter.learning
    @State private var language: String?
    @State private var selection = Set<String>()
    @State private var order = [KeyPathComparator(\Term.created, order: .reverse)]
    @State private var rows: [Term] = []
    @State private var deleting: Set<String>?
    @State private var editing: Term?

    private var store: Store { model.store! }

    private func refresh() {
        let matching = store.terms.values.filter { (t: Term) -> Bool in
            if let language, t.language.code != language { return false }
            switch filter {
            case .learning where !t.status.isLearning: return false
            case .status(let s) where t.status != s: return false
            default: break
            }
            if search.isEmpty || t.text.localizedStandardContains(search) || t.translation.localizedStandardContains(search) { return true }
            return t.tags.contains { $0.localizedStandardContains(search) }
        }
        rows = matching.sorted(using: order + [KeyPathComparator(\Term.key)])
    }

    var body: some View {
        list
        .overlay { if rows.isEmpty { Text(search.isEmpty ? "No words here yet." : "No words match “\(search)”.").foregroundStyle(theme.muted) } }
        .contextMenu(forSelectionType: String.self) { keys in
            if !keys.isEmpty {
                if keys.count == 1 { Button("Edit…") { editing = keys.first.flatMap { store.terms[$0] } } }
                Menu("Status") { ForEach(Status.allCases) { s in Button(s.name) { set(s, for: keys) } } }
                Divider()
                Button("Delete…", role: .destructive) { deleting = keys }
            }
        } primaryAction: { keys in editing = keys.first.flatMap { store.terms[$0] } }
        .sheet(item: $editing) { term in
            VStack(spacing: 0) {
                TermForm(lookup: Lookup(key: term.key, text: term.text, sentence: "", range: NSRange(), rect: .zero)).padding(.top, 14)
                Button("Done") { editing = nil }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction).padding(.bottom, 16)
            }
            #if os(macOS)
            .frame(width: 340, height: 480)
            #else
            .frame(maxWidth: 480, maxHeight: .infinity).padding(.top, 10).frame(maxWidth: .infinity)
            #endif
            .background(theme.surface)
        }
        #if os(macOS)
        .onDeleteCommand { if !selection.isEmpty { deleting = selection } }
        .navigationSubtitle(rows.count.formatted())
        #endif
        .confirmationDialog("Delete \(deleting?.count ?? 0) words?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { keys in
            Button("Delete", role: .destructive) { model.perform { try $0.delete(terms: Array(keys)) }; selection = [] }
        } message: { _ in Text("Their translations and tags are lost, and the words count as new again.") }
        .navigationTitle("Words")
        .searchable(text: $search, prompt: "Search")
        .toolbar {
            if store.termLanguages.count > 1 {
                ToolbarItem {
                    Picker("Language", selection: $language) {
                        Text("All Languages").tag(String?.none)
                        ForEach(store.termLanguages) { Text($0.name).tag(String?.some($0.code)) }
                    }.pickerStyle(.menu)
                }
            }
            ToolbarItem {
                Picker("Show", selection: $filter) {
                    Text("Learning").tag(Filter.learning)
                    Text("All Words").tag(Filter.all)
                    Divider()
                    ForEach(Status.allCases) { Text($0.name).tag(Filter.status($0)) }
                }.pickerStyle(.menu)
            }
            #if !os(macOS)
            ToolbarItem {
                Menu {
                    Button("Newest First") { order = [KeyPathComparator(\Term.created, order: .reverse)] }
                    Button("A to Z") { order = [KeyPathComparator(\Term.key)] }
                    Button("By Status") { order = [KeyPathComparator(\Term.status.rawValue)] }
                } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
            }
            #endif
            ToolbarItem {
                Menu {
                    Button("To Anki…") { export(anki: true) }
                    Button("To a Spreadsheet…") { export(anki: false) }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }.disabled(rows.isEmpty).help(selection.isEmpty ? "Export the words shown" : "Export the selected words")
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: search) { refresh() }
        .onChange(of: filter) { selection = []; refresh() }
        .onChange(of: order) { refresh() }
        .onChange(of: language) { selection = []; refresh() }
        .onChange(of: store.termsVersion) { refresh() }
    }

    #if os(macOS)
    private var list: some View {
        Table(rows, selection: $selection, sortOrder: $order) {
            TableColumn("Word", value: \.key) { t in
                HStack(spacing: 6) {
                    Text(t.text).font(.custom("Georgia", size: 15))
                    if store.pictured.contains(t.key) { Image(systemName: "photo").font(.system(size: 10)).foregroundStyle(theme.muted).accessibilityLabel("Has a picture") }
                }
            }.width(min: 90, ideal: 150)
            TableColumn("Translation", value: \.translation) { Text($0.translation.replacingOccurrences(of: "\n", with: " ")).help($0.translation) }.width(min: 120, ideal: 340)
            TableColumn("Status", value: \.status.rawValue) { t in
                HStack(spacing: 7) {
                    Circle().fill(theme.color(t.status)).frame(width: 9, height: 9)
                    Text(t.status.name)
                }
            }.width(min: 90, ideal: 110)
            TableColumn("Tags") { Text($0.tags.joined(separator: ", ")).foregroundStyle(theme.muted) }.width(min: 60, ideal: 110)
            TableColumn("Added", value: \.created) { Text($0.created.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(theme.muted) }.width(min: 90, ideal: 110)
        }
        .scrollContentBackground(.hidden)
        #if os(macOS)
        .alternatingRowBackgrounds(.disabled)
        #endif
    }
    #else
    private var list: some View {
        List(rows, selection: $selection) { t in
            Button { editing = t } label: {
                HStack(spacing: 12) {
                    Circle().fill(theme.color(t.status)).frame(width: 10, height: 10).accessibilityLabel(t.status.name)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(t.text).font(.custom("Georgia", size: 17))
                            if store.pictured.contains(t.key) { Image(systemName: "photo").font(.system(size: 11)).foregroundStyle(theme.muted).accessibilityLabel("Has a picture") }
                        }
                        if !t.translation.isEmpty { Text(t.translation.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 14)).foregroundStyle(theme.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }
            .buttonStyle(.plain).listRowBackground(theme.paper).listRowSeparatorTint(theme.line)
            .swipeActions { Button("Delete", role: .destructive) { deleting = [t.key] }; Button("Known") { set(.known, for: [t.key]) }.tint(.green) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
    }
    #endif

    private func export(anki: Bool) {
        let words = selection.isEmpty ? rows : rows.filter { selection.contains($0.key) }
        model.export(words, anki: anki)
    }

    private func set(_ status: Status, for keys: Set<String>) {
        model.perform { store in
            try store.save(keys.compactMap { store.terms[$0] }.map { t in var t = t; t.status = status; return t })
        }
    }
}
