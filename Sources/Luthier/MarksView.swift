import LuthierCore
import SwiftUI

/// Contents, bookmarks and highlights of the open book.
struct MarksView: View {
    enum Tab: CaseIterable {
        case contents, bookmarks, highlights
        var name: LocalizedStringKey { switch self { case .contents: "Contents"; case .bookmarks: "Bookmarks"; case .highlights: "Highlights" } }
    }
    let book: Book, go: (Int, Int) -> Void
    /// The page slider, where the bar has no room for it.
    var slider: AnyView?
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var tab = Tab.contents

    var body: some View {
        VStack(spacing: 0) {
            if let slider { slider.padding(.horizontal, 16).padding(.top, 22) }
            Picker("Show", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented).labelsHidden().padding(12)
            theme.line.frame(height: 1)
            switch tab {
            case .contents: contents
            case .bookmarks: bookmarks
            case .highlights: highlights
            }
        }.popoverSize(380, 480)
    }

    private var contents: some View {
        let chapters = model.store?.chapters(of: book.id) ?? [], current = chapters.last { $0.page <= book.page }
        return ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if chapters.isEmpty { note("This book has no chapter headings.") }
                    ForEach(chapters) { c in
                        Button { go(c.page, 0) } label: {
                            HStack(alignment: .firstTextBaseline) {
                                Text(c.title).fontWeight(c == current ? .semibold : .regular).multilineTextAlignment(.leading)
                                Spacer(minLength: 16)
                                Text("\(c.page)").monospacedDigit().foregroundStyle(theme.muted)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8).background(c == current ? theme.fill : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
                        }.buttonStyle(.plain).id(c.id)
                    }
                }.padding(8)
            }.onAppear { if let current { scroller.scrollTo(current.id, anchor: .center) } }
        }
    }

    private func note(_ s: LocalizedStringKey) -> some View { Text(s).foregroundStyle(theme.muted).padding(12).frame(maxWidth: .infinity, alignment: .leading) }

    private var bookmarks: some View {
        let marks = (model.store?.marks(in: book.id) ?? []).filter(\.isBookmark)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if marks.isEmpty { note(Device.isTouch ? "Tap the bookmark at the top to mark the open page." : "Press B or ⌘D to bookmark the open page.") }
                ForEach(marks) { m in row(m) { Text(m.text).font(.custom("Georgia", size: 14)).lineLimit(2) } }
            }.padding(8)
        }
    }

    private var highlights: some View {
        let marks = (model.store?.marks(in: book.id) ?? []).filter { !$0.isBookmark }
        return VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if marks.isEmpty { note(Device.isTouch ? "Hold and drag over a passage, or tap a word, then tap the pen to highlight it." : "Drag over a passage, or click a word, then press H to highlight it.") }
                    ForEach(marks) { m in
                        VStack(alignment: .leading, spacing: 0) {
                            row(m) { Text(m.text).font(.custom("Georgia", size: 14)).lineSpacing(2).lineLimit(5) }
                            NoteField(mark: m).padding(.horizontal, 12).padding(.bottom, 10)
                        }
                    }
                }.padding(8)
            }
            if !marks.isEmpty {
                theme.line.frame(height: 1)
                Button("Copy All") { Clipboard.copy(Export.markdown(marks, of: book)) }.buttonStyle(PillButton(small: true)).padding(10)
            }
        }
    }

    private func row(_ m: Mark, @ViewBuilder text: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button { go(m.page, m.offset) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    text().multilineTextAlignment(.leading)
                    Text("Page \(m.page)").font(.system(size: 12)).foregroundStyle(theme.muted)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain)
            Button { model.perform { try $0.delete(mark: m.id) } } label: { Image(systemName: "trash").font(.system(size: 12)).foregroundStyle(theme.muted).frame(width: 24, height: 24).contentShape(.rect) }
                .buttonStyle(.plain).help("Remove").accessibilityLabel("Remove")
        }.padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct NoteField: View {
    let mark: Mark
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var note = ""
    var body: some View {
        TextField("Add a note", text: $note, axis: .vertical).textFieldStyle(.plain).font(.system(size: 13)).padding(.horizontal, 9).padding(.vertical, 6).background(theme.fill, in: .rect(cornerRadius: 7))
            .onAppear { note = mark.note }
            .onChange(of: note) { if note != mark.note { var m = mark; m.note = note; model.perform { try $0.save(m) } } }
    }
}

struct SearchView: View {
    let book: Book, open: (Match) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @AppStorage("lastSearch") private var words = ""
    @State private var found: [Match] = []
    /// What was searched for: until then it isn't known that nothing is found.
    @State private var searched = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.muted)
                TextField("Search in this book", text: $words).textFieldStyle(.plain).focused($focused).onSubmit { if let m = found.first { open(m) } }
                if !words.isEmpty, !found.isEmpty || searched == words { Text(verbatim: found.count == 200 ? "200+" : "\(found.count)").font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.muted) }
            }.font(.system(size: 14)).padding(14)
            theme.line.frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if found.isEmpty, searched == words, words.trimmingCharacters(in: .whitespaces).count > 1 { Text("Nothing found.").foregroundStyle(theme.muted).padding(12) }
                    ForEach(found) { m in
                        Button { open(m) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                (Text(m.before) + Text(m.found).bold() + Text(m.after)).font(.custom("Georgia", size: 14)).lineSpacing(2).multilineTextAlignment(.leading)
                                Text("Page \(m.page)").font(.system(size: 12)).foregroundStyle(theme.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }.padding(8)
            }
        }
        .popoverSize(400, 460)
        .onAppear {
            focused = true
            #if !os(macOS)
            // As on a Mac, typing replaces what was searched for last.
            Task { try? await Task.sleep(for: .milliseconds(350)); UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil) }
            #endif
        }
        .task(id: words) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            found = words.trimmingCharacters(in: .whitespaces).count > 1 ? model.store?.search(words, in: book.id) ?? [] : []
            searched = words
        }
    }
}
