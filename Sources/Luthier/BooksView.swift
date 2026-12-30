import LuthierCore
import SwiftUI

struct BooksView: View {
    enum Order: String, CaseIterable, Identifiable {
        case title = "Title", recent = "Recently Read", shortest = "Shortest First", longest = "Longest First", easiest = "Fewest Unknown Words"
        var id: Self { self }
        var name: LocalizedStringKey {
            switch self { case .title: "Title"; case .recent: "Recently Read"; case .shortest: "Shortest First"; case .longest: "Longest First"; case .easiest: "Fewest Unknown Words" }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @AppStorage("bookOrder") private var order = Order.title
    @State private var search = ""
    @State private var showingArchived = false
    @State private var deleting: Book?
    @State private var editing: Book?
    @AppStorage("showCovers") private var covers = false
    @State private var narrow = false

    private var store: Store { model.store! }

    private var shown: [Book] {
        let list = store.books.filter {
            $0.archived == showingArchived && (search.isEmpty || $0.title.localizedStandardContains(search) || $0.author.localizedStandardContains(search))
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        switch order {
        case .title: return list
        case .recent: return list.sorted { $0.lastRead ?? .distantPast > $1.lastRead ?? .distantPast }
        case .shortest: return list.sorted { $0.wordCount < $1.wordCount }
        case .longest: return list.sorted { $0.wordCount > $1.wordCount }
        case .easiest: return list.sorted { store.coverage(of: $0.id).unknownShare < store.coverage(of: $1.id).unknownShare }
        }
    }

    private var current: Book? {
        guard search.isEmpty, !showingArchived else { return nil }
        return store.books.filter { $0.lastRead != nil && !$0.archived && !$0.finished }.max { $0.lastRead! < $1.lastRead! }
    }

    var body: some View {
        Group {
            if store.books.isEmpty { empty } else { list }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: Bool.self) { $0.size.width < 600 } action: { narrow = $0 }
        .environment(\.isNarrow, narrow)
        .navigationTitle(showingArchived ? "Archived" : "Books")
        .searchable(text: $search, prompt: "Search")
        .toolbar {
            ToolbarItem {
                Menu {
                    // With both in one menu there is always room for Add, also on a small iPad.
                    if Device.isTouch {
                        Picker("Show As", selection: $covers) {
                            Label("List", systemImage: "list.bullet").tag(false)
                            Label("Covers", systemImage: "square.grid.2x2").tag(true)
                        }.pickerStyle(.inline)
                    }
                    Picker("Sort By", selection: $order) { ForEach(Order.allCases) { Text($0.name).tag($0) } }.pickerStyle(.inline)
                    Divider()
                    Toggle("Show Archived", isOn: $showingArchived)
                } label: { Label(Device.isTouch ? "View and Sort" : "Sort", systemImage: "line.3.horizontal.decrease") }
            }
            #if os(macOS)
            ToolbarItem {
                Button { covers.toggle() } label: { Label(covers ? "Show as List" : "Show Covers", systemImage: covers ? "list.bullet" : "square.grid.2x2") }.help(covers ? "Show as List" : "Show Covers")
            }
            #endif
            ToolbarItem {
                Menu {
                    Button("Files…") { model.choosingFiles = true }
                    Button("Paste Text…") { model.pastingText = true }
                    Button("Sample Book") { model.addSample() }
                } label: { Label("Add", systemImage: "plus") }.help("Add Books")
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let books = urls.filter { ["epub", "txt"].contains($0.pathExtension.lowercased()) }
            model.add(books)
            return !books.isEmpty
        }
        .alert("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { book in
            Button("Delete", role: .destructive) { model.perform { try $0.delete(book: book.id) } }
        } message: { _ in Text(model.sync?.folderName == nil ? "The book and your place in it are removed from Luthier. Words you saved stay, and so does the original file." : "The book and your place in it are removed from Luthier on all devices that sync. Words you saved stay, and so does the original file.") }
        .sheet(item: $editing) { BookEditor(book: $0) }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Text("No books yet").font(.custom("Georgia", size: 26))
            Text(Device.name == "iPhone" ? "Add EPUB or text files." : "Add EPUB or text files, or drop them here.").foregroundStyle(theme.muted)
            let row = Group {
                if model.hasLute { Button("Import from Lute") { model.importLute() }.buttonStyle(PillButton(prominent: true)) }
                Button("Add Books…") { model.choosingFiles = true }.buttonStyle(PillButton(prominent: !model.hasLute))
                Button("Try a Sample") { model.addSample() }.buttonStyle(PillButton())
            }
            ViewThatFits(in: .horizontal) { HStack(spacing: 10) { row }; VStack(spacing: 10) { row } }.padding(.top, 8)
            if let sync = model.sync {
                if sync.folderName == nil { ChooseSyncFolder("Sync with Another Device…").buttonStyle(.plain).foregroundStyle(theme.muted).font(.system(size: 14)).padding(.top, 6) }
                else { Text(sync.activity ?? sync.problem ?? (sync.last == nil || sync.missing > 0 ? String(localized: "Fetching your books…") : String(localized: "Sync is on."))).foregroundStyle(theme.muted).font(.system(size: 14)).multilineTextAlignment(.center).frame(maxWidth: 340).padding(.top, 6) }
            }
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let activity = model.sync?.activity { Text(activity).font(.system(size: 14)).foregroundStyle(theme.muted).monospacedDigit().padding(.bottom, 14) }
                if let current { ContinueReading(book: current) }
                let books = shown
                if showingArchived {
                    HStack(alignment: .firstTextBaseline) {
                        // An iPhone has it as the title; on an iPad the title isn't shown above the page.
                        if !narrow { Text("Archived").font(.custom("Georgia", size: 26)); Spacer() }
                        Button("Back to Books") { showingArchived = false }.buttonStyle(PillButton())
                    }.padding(.bottom, 10)
                }
                if books.isEmpty {
                    HStack(spacing: 14) {
                        Text(!search.isEmpty ? "No books match “\(search)”." : showingArchived ? "No archived books." : "All your books are archived.").foregroundStyle(theme.muted)
                        if search.isEmpty, !showingArchived { Button("Show Archived") { showingArchived = true }.buttonStyle(PillButton()) }
                    }.padding(.vertical, 24)
                }
                if covers {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: narrow ? 100 : 140, maximum: 190), spacing: narrow ? 18 : 28, alignment: .top)], alignment: .leading, spacing: 30) {
                        ForEach(books) { book in BookTile(book: book, delete: { deleting = book }, edit: { editing = book }) }
                    }.padding(.top, 18)
                } else { ForEach(books) { book in
                    BookRow(book: book, delete: { deleting = book }, edit: { editing = book })
                    if book.id != books.last?.id { theme.line.frame(height: 1) }
                } }
            }
            .frame(maxWidth: 1000).padding(.horizontal, narrow ? 20 : 36).padding(.vertical, narrow ? 12 : 20)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct ContinueReading: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isNarrow) private var narrow

    var body: some View {
        Button { model.reading = book.id } label: {
            HStack(spacing: 32) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Continue Reading").font(.system(size: 13)).foregroundStyle(theme.muted)
                    Text(book.title).font(.custom("Georgia", size: narrow ? 23 : 28)).multilineTextAlignment(.leading).padding(.top, 4).padding(.bottom, 14)
                    GeometryReader { g in
                        Capsule().fill(theme.ink.opacity(0.12))
                            .overlay(alignment: .leading) { Capsule().fill(theme.accent).frame(width: max(6, g.size.width * Double(book.page) / Double(max(1, book.pageCount)))) }
                    }.frame(height: 4)
                    Text("Page \(book.page) of \(book.pageCount)").font(.system(size: 13)).monospacedDigit().foregroundStyle(theme.muted).padding(.top, 8)
                }
                if !narrow { Text("Open").font(.system(size: 14, weight: .semibold)).foregroundStyle(theme.onAccent)
                    .padding(.horizontal, 22).padding(.vertical, 10).background(theme.accent, in: .capsule) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(OpensBook())
        .padding(.bottom, 26)
        .overlay(alignment: .bottom) { theme.line.frame(height: 1) }
        .padding(.bottom, 10)
    }
}

/// Shows clearly that a book has been touched.
private struct OpensBook: ButtonStyle {
    @Environment(\.theme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background { if configuration.isPressed { theme.fill.clipShape(.rect(cornerRadius: 8)).padding(.horizontal, -10) } }.opacity(configuration.isPressed ? 0.75 : 1)
    }
}

private struct BookRow: View {
    let book: Book, delete: () -> Void, edit: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.isNarrow) private var narrow

    private var details: String {
        var parts: [String] = []
        if book.finished { parts.append(String(localized: "Finished")) } else if book.page > 1 { parts.append(String(localized: "Page \(book.page) of \(book.pageCount)")) }
        // A phone has room for one line.
        if !narrow || book.lastRead == nil { parts.append(String(localized: "\(book.wordCount) words")) }
        if let d = book.lastRead { parts.append(d.timeIntervalSinceNow > -60 ? String(localized: "Read just now") : String(localized: "Read \(d.formatted(.relative(presentation: .named)))")) }
        return parts.joined(separator: "  ·  ")
    }

    var body: some View {
        HStack(spacing: 20) {
            Button { model.reading = book.id } label: {
                HStack(spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(book.title).font(.custom("Georgia", size: 17)).foregroundStyle(theme.ink).multilineTextAlignment(.leading)
                        Text(details).font(.system(size: 13)).monospacedDigit().foregroundStyle(theme.muted).multilineTextAlignment(.leading)
                        if narrow, let store = model.store { CoverageBar(coverage: store.coverage(of: book.id)).frame(height: 6).padding(.top, 5) }
                    }
                    Spacer(minLength: 0)
                    if !narrow, let store = model.store { CoverageBar(coverage: store.coverage(of: book.id)).frame(width: 180, height: 7) }
                }
                .padding(.vertical, 13).contentShape(.rect)
            }
            .buttonStyle(OpensBook())
            Menu { BookActions(book: book, delete: delete, edit: edit) } label: { Image(systemName: "ellipsis").frame(width: 28, height: 28).contentShape(.rect) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(theme.muted)
                .accessibilityLabel("More")
        }
        .contextMenu { BookActions(book: book, delete: delete, edit: edit) }
    }
}

private struct BookActions: View {
    let book: Book, delete: () -> Void, edit: () -> Void
    @Environment(AppModel.self) private var model
    var body: some View {
        Button("Show Words") { model.wordsOf = book.id; model.section = .words }
        Button("Edit…", action: edit)
        Button(book.finished ? "Mark as Unfinished" : "Mark as Finished") { change { $0.finished.toggle() } }
        Button(book.archived ? "Move to Books" : "Archive") { change { $0.archived.toggle() } }
        Divider()
        Button("Delete…", role: .destructive, action: delete)
    }

    private func change(_ edit: (inout Book) -> Void) {
        var b = book
        edit(&b)
        model.perform { try $0.update(b) }
    }
}

private struct BookTile: View {
    let book: Book, delete: () -> Void, edit: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        Button { model.reading = book.id } label: {
            VStack(alignment: .leading, spacing: 7) {
                CoverView(book: book)
                Text(book.title).font(.custom("Georgia", size: 14)).foregroundStyle(theme.ink).lineLimit(2).multilineTextAlignment(.leading).padding(.top, 3)
                Text(book.finished ? String(localized: "Finished") : book.page > 1 ? percent(Int(Double(book.page) / Double(max(1, book.pageCount)) * 100)) : String(localized: "\(book.wordCount) words")).font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.muted)
                if let store = model.store { CoverageBar(coverage: store.coverage(of: book.id)).frame(height: 6) }
            }.contentShape(.rect)
        }.buttonStyle(OpensBook()).contextMenu { BookActions(book: book, delete: delete, edit: edit) }
    }
}

/// The book's cover, or a plain one with its title.
struct CoverView: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        Color.clear.aspectRatio(0.67, contentMode: .fit).overlay {
            if let data = model.store?.cover(of: book.id), let image = PlatformImage(data: data) { Image(platform: image).resizable().scaledToFill() } else {
                let tones = [0x5B6B5D, 0x7A5548, 0x4C5F7A, 0x7B6A3E, 0x6B4F6B, 0x3F6A6A], n = book.title.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
                Theme.rgb(tones[n % tones.count]).overlay {
                    VStack(spacing: 10) {
                        Text(book.title).font(.custom("Georgia", size: 17)).multilineTextAlignment(.center).minimumScaleFactor(0.7)
                        if !book.author.isEmpty { Text(book.author).font(.custom("Georgia", size: 12)).opacity(0.8).multilineTextAlignment(.center) }
                    }.foregroundStyle(Theme.rgb(0xF6EFDF)).padding(14)
                }
            }
        }
        .clipShape(.rect(cornerRadius: 4)).overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(theme.dark ? 0.5 : 0.18), radius: 6, y: 3)
    }
}

struct CoverageBar: View {
    let coverage: Coverage
    @Environment(\.theme) private var theme
    var body: some View {
        let parts = [(coverage.unknown, theme.barUnknown)] + zip(coverage.learning, Status.learning).map { ($0, theme.color($1)) } + [(coverage.known, theme.barKnown)]
        let known = coverage.total == 0 ? "" : String(localized: "\((1 - coverage.unknownShare).formatted(.percent.precision(.fractionLength(0)))) of the words are familiar")
        GeometryReader { g in
            HStack(spacing: 0) {
                ForEach(parts.indices, id: \.self) { i in
                    parts[i].1.frame(width: g.size.width * Double(parts[i].0) / Double(max(1, coverage.total)))
                }
            }
        }
        .clipShape(.capsule).help(known).accessibilityLabel(known)
    }
}

private struct BookEditor: View {
    @State var book: Book
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    private var languages: [Language] { Language.all + (Language.all.contains(book.language) ? [] : [book.language]) }
    var body: some View {
        Form {
            Section {
                FormField("Title", text: $book.title)
                FormField("Author", text: $book.author)
                Picker("Language", selection: $book.language) { ForEach(languages) { Text($0.name).tag($0) } }
                if !book.source.isEmpty { LabeledContent("Source", value: book.source) }
            }.listRowBackground(Device.isTouch ? theme.surface : nil)
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    model.perform { store in
                        if let old = store.books.first(where: { $0.id == book.id }), old.language != book.language { try store.setLanguage(book.language, of: old); book.wordCount = store.books.first { $0.id == book.id }?.wordCount ?? book.wordCount }
                        try store.update(book)
                    }
                    dismiss()
                }.unavailable(book.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .formSheet("Edit Book", width: 460)
    }
}

/// Turns pasted text, such as an article, into a book.
struct PasteTextView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    @State private var title = ""
    @State private var text = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Paste Text").font(.custom("Georgia", size: 22))
                // At the top the keyboard doesn't cover them.
                if Device.isTouch { Spacer(); buttons }
            }
            FieldBox { focus in TextField("Title", text: $title).textFieldStyle(.plain).padding(.vertical, 2).focused(focus) }
            TextEditor(text: $text).font(.custom("Georgia", size: 14)).scrollContentBackground(.hidden).padding(8).background(theme.fill, in: .rect(cornerRadius: 8)).frame(height: 260).accessibilityLabel("Text")
            if !Device.isTouch { HStack { Spacer(); buttons } }
        }.font(.system(size: 14)).padding(24).foregroundStyle(theme.ink).sheetSize(520, background: theme.surface)
        // A tap beside the sheet shouldn't lose what was written.
        .interactiveDismissDisabled(!text.isEmpty)
    }

    @ViewBuilder private var buttons: some View {
                Button("Cancel") { dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                Button("Add") { model.add(text: text, title: title); dismiss() }.buttonStyle(PillButton(prominent: true)).disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}
