import LuthierCore
import SwiftUI
import Translation

/// Floats beside the word: what you noted about it on the left, dictionaries on the right.
struct WordPanel: View {
    let lookup: Lookup
    /// The open book.
    var book: String?
    /// Fills a sheet of its own instead of floating over a page.
    var isSheet = false
    @Binding var translating: Bool
    /// The room there is, and the height the keyboard takes away from it.
    let window: CGSize, covered: CGFloat, word: CGRect
    let marked: Bool, highlight: () -> Void, copy: () -> Void
    let open: (String) -> Void, close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// The tab last used, for each language.
    @AppStorage("dictionaries") private var sources = ""
    private var source: String { sources.split(separator: "\n").first { $0.hasPrefix(lookup.language.code + " ") }.map { String($0.dropFirst(lookup.language.code.count + 1)) } ?? "" }
    private func choose(_ id: String) { sources = (sources.split(separator: "\n").filter { !$0.hasPrefix(lookup.language.code + " ") }.map(String.init) + [lookup.language.code + " " + id]).joined(separator: "\n") }
    /// Where the notes are a tab: whether they are in front. Not remembered, or every new word would open on an empty form.
    @State private var notes = false
    @State private var moved = CGSize.zero
    @State private var copied = false
    @GestureState private var drag = CGSize.zero
    private var dictionaries: Dictionaries { .shared }

    private var full: CGFloat { 470 }
    private var roomBelow: CGFloat { window.height - word.maxY - 22 }
    private var roomAbove: CGFloat { word.minY - 22 }
    private var goesBelow: Bool { roomBelow >= full || roomBelow >= roomAbove }

    /// On a phone the panel fills one half of the screen, the one without the word.
    private var compact: Bool { window.width < 600 || low }
    /// Judged without the keyboard: another layout would replace the field being written in, and the keyboard would go again.
    private var low: Bool { !isSheet && window.height + covered < 460 && Device.isTouch }

    /// On a phone held sideways the keyboard leaves room only for the field being written in.
    private var squeezed: Bool { low && covered > 0 }

    /// Shorter when there is little room, so it doesn't cover the word.
    private var size: CGSize {
        if isSheet { return window }
        if low { return CGSize(width: min(440, window.width / 2 - 14), height: window.height - 12) }
        if compact { return CGSize(width: window.width - 16, height: min(max(goesBelow ? roomBelow : roomAbove, 290), translating ? 300 : 430, window.height - 16)) }
        return CGSize(width: min(720, window.width - 24), height: min(translating ? 300 : full, max(260, goesBelow ? roomBelow : roomAbove), window.height - 24))
    }

    private var position: CGPoint {
        if isSheet { return .zero }
        if low { return CGPoint(x: word.midX < window.width / 2 ? window.width - size.width - 8 : 8, y: 4) }
        if compact { return CGPoint(x: 8, y: goesBelow ? window.height - size.height - 8 : 8) }
        let y = goesBelow ? word.maxY + 10 : word.minY - 10 - size.height
        return clamp(CGPoint(x: word.midX - size.width / 2 + moved.width + drag.width, y: y + moved.height + drag.height))
    }
    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 12), max(12, window.width - size.width - 12)), y: min(max(p.y, 12), max(12, window.height - size.height - 12)))
    }

    var body: some View {
        VStack(spacing: 0) {
            if !squeezed { header }
            if translating { PassageTranslation(sentence: lookup.sentence, language: lookup.language, compact: compact).id(lookup.sentence) } else if compact {
                if !squeezed { TermForm(lookup: lookup, book: book, part: .word).id(lookup.key) }
                HStack(spacing: 0) {
                    dictionary.frame(maxWidth: .infinity, maxHeight: .infinity)
                    #if !os(macOS)
                    // The keyboard of an iPhone has no key to put it away.
                    if squeezed { Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }.buttonStyle(PillButton(prominent: true, small: true)).padding(.trailing, 14) }
                    #endif
                }
            } else {
                HStack(spacing: 0) {
                    // Scrolls when the keyboard leaves little room.
                    ScrollView { TermForm(lookup: lookup, book: book).id(lookup.key).frame(minHeight: size.height - 44, alignment: .top) }.scrollBounceBehavior(.basedOnSize).frame(width: 250)
                    theme.line.frame(width: 1)
                    dictionary.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        // Takes clicks between the controls, which would otherwise reach the page and close the panel.
        .background { theme.surface.contentShape(.rect).onTapGesture {} }.clipShape(.rect(cornerRadius: isSheet ? 0 : 14))
        .overlay { if !isSheet { RoundedRectangle(cornerRadius: 14).strokeBorder(theme.line, lineWidth: 0.5) } }
        .shadow(color: .black.opacity(isSheet ? 0 : theme.dark ? 0.5 : 0.2), radius: 20, y: 8)
        // Laid out where it stands: a list that is only drawn elsewhere keeps clear of the bar at the top of the window.
        .padding(.leading, max(0, position.x)).padding(.top, max(0, position.y))
        .onChange(of: lookup.range) { moved = .zero; copied = false }
    }

    private var header: some View {
        HStack {
            if !lookup.isPassage, !lookup.sentence.isEmpty { Button(translating ? "Dictionary" : "Translate Sentence") { translating.toggle() }.buttonStyle(PillButton(small: true)) }
            if !isSheet {
            IconButton(name: marked ? "Remove Highlight (H)" : lookup.isPassage ? "Highlight (H)" : "Highlight Sentence (H)", icon: "highlighter", active: marked, action: highlight)
            IconButton(name: "Copy (⌘C)", icon: copied ? "checkmark" : "doc.on.doc") { copy(); copied = true }
            }
            Spacer()
            IconButton(name: "Close", icon: "xmark", action: close)
        }
        .padding(.horizontal, 10).frame(height: 44)
        .contentShape(.rect)
        .gesture(DragGesture(coordinateSpace: .named("reader")).updating($drag) { v, s, _ in s = v.translation }
            .onEnded { moved.width += $0.translation.width; moved.height += $0.translation.height })
    }

    private var dictionary: some View {
        let visible = dictionaries.visible(for: lookup.language), shown = (compact ? [DictionarySource(id: "notes", name: String(localized: "Notes"), kind: .notes)] : []) + visible
        let current = compact && notes ? shown.first : visible.first { $0.id == source } ?? visible.first ?? shown.first
        return VStack(spacing: 0) {
            if !squeezed {
            ScrollViewReader { tabs in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(shown) { s in
                        Button { notes = s.kind == .notes; if !notes { choose(s.id) } } label: {
                            Text(s.name).font(.system(size: 13, weight: s == current ? .semibold : .regular)).padding(.horizontal, 10).padding(.vertical, 5)
                                .foregroundStyle(s == current ? theme.ink : theme.muted).background(s == current ? theme.fill : .clear, in: .capsule).contentShape(.capsule)
                        }.buttonStyle(.plain).accessibilityAddTraits(s == current ? .isSelected : [])
                    }
                }.padding(.horizontal, 10)
            }.padding(.bottom, 9)
            // With many dictionaries the chosen one may be out of sight.
            .onAppear { if let current { tabs.scrollTo(current.id) } }
            .onChange(of: current?.id) { if let current { withAnimation { tabs.scrollTo(current.id) } } }
            }
            theme.line.frame(height: 1)
            }
            Group {
                switch current?.kind {
                case .mac: if let d = current.flatMap(dictionaries.appleDictionary) { AppleDictionaryView(lookup: lookup, dictionary: d, open: open).id(d.id) }
                case .notes: ScrollView { TermForm(lookup: lookup, part: .notes).padding(.top, 12) }.scrollDismissesKeyboard(.interactively).id(lookup.key)
                case .system:
                    #if os(macOS)
                    EmptyView()
                    #else
                    VStack(spacing: 0) {
                        SystemDictionaryView(word: lookup.query, background: theme.surface)
                        PasteBar(lookup: lookup)
                    }.id(lookup.key)
                    #endif
                case .builtIn: BuiltInView(lookup: lookup, open: open).id(lookup.key)
                case .pack: if let p = dictionaries.pack(for: lookup.language) { PackView(lookup: lookup, pack: p, open: open).id(p.id + lookup.key) }
                case .wiktionary: WiktionaryView(lookup: lookup, open: open).id(lookup.key)
                case .youdao: YoudaoView(lookup: lookup, open: open).id(lookup.key)
                case .web: if let url = current.flatMap(dictionaries.webDictionary)?.url(for: lookup) { WebPage(url: url, lookup: lookup).id(current?.id) }
                case .pictures: PicturesView(lookup: lookup).id(lookup.key)
                case .sentences: SentencesView(word: lookup.key).id(lookup.key)
                case nil: Text("Turn on a dictionary in Settings.").foregroundStyle(theme.muted).padding(16)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: lookup.key, initial: true) {
            // What was written about a word comes first when it is met again.
            let term = model.store?.terms[lookup.key]
            notes = term.map { !$0.translation.isEmpty } ?? false
        }
    }
}

/// Your notes on a word. Everything is saved as you type.
struct TermForm: View {
    enum Part { case all, word, notes }
    let lookup: Lookup
    var book: String?
    /// Where there is little room, the word and the notes are in different places.
    var part = Part.all
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var translation = ""
    @State private var parent = ""
    @State private var tags = ""
    @State private var base: String?

    private var term: Term? { model.store?.terms[lookup.key] }
    /// "couldn't" takes its status from "couldn" until it has one of its own.
    private var status: Status? { model.store?.term(for: lookup.key)?.status }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if part != .notes { word }
            if part != .word { notes }
        }
        .textFieldStyle(.plain).font(.system(size: 14)).padding(.horizontal, 14).padding(.bottom, part == .word ? 10 : 14).padding(.top, 4)
        .onAppear(perform: load)
        // Another view, such as a dictionary, may add to the translation.
        .onChange(of: term?.translation) { if let t = term?.translation, t != translation { translation = t } }
        .onChange(of: translation) { if part != .word { save { $0.translation = translation } } }
        // Not while it is being typed: "wa" would share its status with that of "wand" on the way.
        .onDisappear(perform: saveParent)
        .onChange(of: tags) { if part != .word { save { $0.tags = tags.split(whereSeparator: { $0 == "," || $0 == "，" }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } } } }
    }

    @ViewBuilder private var word: some View {
            HStack(alignment: .firstTextBaseline) {
                Text(lookup.text).font(.custom("Georgia", size: 21)).lineLimit(2).textSelection(.enabled)
                Spacer(minLength: 4)
                Button { Speaker.shared.say(lookup.text, language: lookup.language) } label: { Image(systemName: "speaker.wave.2").font(.system(size: 13)).frame(width: 26, height: 26).contentShape(.rect) }
                    .buttonStyle(.plain).foregroundStyle(theme.muted).help("Listen").accessibilityLabel("Listen")
            }
            if let reading = lookup.language.reading(of: lookup.text) { Text(reading).font(.system(size: 14)).foregroundStyle(theme.muted).textSelection(.enabled).padding(.top, -6) }
            HStack(spacing: 4) {
                ForEach(Status.learning) { s in statusButton(s) { Text("\(s.rawValue)") } }
                statusButton(.known) { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)) }
                statusButton(.ignored) { Image(systemName: "nosign").font(.system(size: 12, weight: .medium)) }
            }
            forms
            occurrences
    }

    /// How often the word is met, to judge whether it is worth learning.
    @ViewBuilder private var occurrences: some View {
        if let store = model.store, case let all = store.occurrences(of: lookup.key), all > 0 {
            let here = book.map { store.occurrences(of: lookup.key, in: $0) } ?? 0
            Text(times(here, of: all, isOnlyBook: store.books.count == 1))
                .font(.system(size: 12.5)).foregroundStyle(theme.muted).lineLimit(1).minimumScaleFactor(0.8).padding(.top, -2).help("All forms of the word counted together")
        }
    }

    private func times(_ here: Int, of all: Int, isOnlyBook: Bool) -> LocalizedStringKey {
        if here == 0 { return all == 1 ? "Once in your library" : "\(all)× in your library" }
        if here < all { return here == 1 ? "Once in this book, \(all)× in your library" : "\(here)× in this book, \(all)× in your library" }
        if isOnlyBook { return here == 1 ? "Once in this book" : "\(here)× in this book" }
        return here == 1 ? "Once in this book, in no other" : "\(here)× in this book, in no other"
    }

    /// Which other forms are learned along with this one, and a way out where the dictionary is wrong about it.
    @ViewBuilder private var forms: some View {
        if let store = model.store {
            let others = store.otherForms(of: lookup.key)
            if !others.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    (Text("Same word as ").foregroundStyle(theme.muted) + Text(others.formatted(.list(type: .and).locale(.interface))).font(.custom("Georgia", size: 13).italic())).lineLimit(2)
                    Spacer(minLength: 0)
                    if store.baseForm(of: lookup.key) != nil { Button("Separate") {
                        model.perform { var t = $0.draft(lookup.key, text: lookup.text, language: lookup.language); t.parent = lookup.word; try $0.save(t) }
                        parent = lookup.word
                    }.buttonStyle(.plain).foregroundStyle(theme.muted).underline().help("Learn “\(lookup.word)” as a word of its own") }
                }.font(.system(size: 12.5)).padding(.top, -2)
            }
        }
    }

    /// The base form the dictionary has found by itself.
    private var shared: String? { model.store?.baseForm(of: lookup.key).map { Language.word(ofKey: $0) } }

    /// What is noted about another form shows through where nothing is written.
    private var prompt: String {
        if let store = model.store {
            let known = store.meaning(of: store.draft(lookup.key, text: lookup.text, language: lookup.language))
            if !known.isEmpty { return known.replacingOccurrences(of: "\n", with: " ") }
        }
        return lookup.sentence.isEmpty ? String(localized: "Translation") : Device.isTouch ? String(localized: "Translation, or tap a meaning") : String(localized: "Translation, or click a meaning")
    }

    @ViewBuilder private var notes: some View {
            field { focus in TextField(prompt, text: $translation, axis: .vertical).lineLimit(3...6).focused(focus) }
            field { focus in
                HStack {
                    TextField(shared.map { String(localized: "Base form: \($0)") } ?? String(localized: "Base form"), text: $parent).focused(focus).onSubmit(saveParent).onChange(of: focus.wrappedValue) { if !focus.wrappedValue { saveParent() } }
                    if parent.isEmpty, shared == nil, let base { Button(base) { parent = base; saveParent() }.buttonStyle(.plain).underline().foregroundStyle(theme.muted).help("Use “\(base)” as the base form") }
                }
            }
            field { focus in TextField("Tags, separated by commas", text: $tags).focused(focus) }
            picture
            Spacer(minLength: 0)
            if term != nil {
                Button("Remove Word") { model.perform { try $0.delete(terms: [lookup.key]) }; load() }
                    .buttonStyle(.plain).font(.system(size: 13)).foregroundStyle(theme.danger).help("Forgets what you noted; the word counts as new again")
            }
    }

    /// The word's own picture, or its base form's.
    @ViewBuilder private var picture: some View {
        if let store = model.store, case let t = store.draft(lookup.key, text: lookup.text, language: lookup.language), let key = store.pictureKey(for: t), let data = store.picture(for: key), let image = PlatformImage(data: data) {
            Image(platform: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if key == t.key {
                        Button { model.perform { try $0.setPicture(nil, for: t) } } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.white, .black.opacity(0.55)).padding(5) }
                            .buttonStyle(.plain).help("Remove Picture").accessibilityLabel("Remove Picture")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: 130, alignment: .leading)
        }
    }

    private func load() {
        base = lookup.language == .english ? BuiltInDictionary.shared?.base(of: lookup.key)
            : lookup.language.baseForm(of: lookup.text, in: lookup.sentence)
        translation = term?.translation ?? ""
        parent = term?.parent ?? ""
        tags = term?.tags.joined(separator: ", ") ?? ""
    }

    private func saveParent() {
        let new = parent.trimmingCharacters(in: .whitespaces)
        if part != .word, new != term?.parent ?? "" { save { $0.parent = new } }
    }

    private func save(_ change: (inout Term) -> Void) {
        guard let store = model.store, term != nil || !translation.isEmpty || !parent.isEmpty || !tags.isEmpty else { return }
        var t = store.draft(lookup.key, text: lookup.text, language: lookup.language)
        let before = t
        change(&t)
        // Pinyin left without choosing characters has thin spaces between its syllables.
        t.translation = t.translation.replacingOccurrences(of: "\u{2006}", with: "")
        if t != before || term == nil { model.perform { try $0.save(t) } }
    }

    private func field(@ViewBuilder _ content: @escaping (FocusState<Bool>.Binding) -> some View) -> some View {
        FieldBox(content: content)
    }

    private func statusButton(_ s: Status, @ViewBuilder label: () -> some View) -> some View {
        Button {
            model.perform { store in
                var t = term ?? Term(text: lookup.text, status: s, language: lookup.language)
                t.status = s
                try store.save(t)
            }
        } label: {
            label().font(.system(size: 13, weight: .semibold)).foregroundStyle(s == .ignored ? theme.ink : Theme.rgb(0x262523))
                .frame(maxWidth: .infinity).frame(height: Device.isTouch ? 34 : 28).background(theme.color(s), in: .rect(cornerRadius: 7))
                .overlay { if status == s { RoundedRectangle(cornerRadius: 7).strokeBorder(theme.ink, lineWidth: 2) } }
        }
        .buttonStyle(.plain).help(s.name).accessibilityLabel(s.name)
        // The checkmark says "selected" by itself.
        .accessibilityRemoveTraits(status == s ? [] : .isSelected).accessibilityAddTraits(status == s ? .isSelected : [])
    }
}

private struct YoudaoView: View {
    let lookup: Lookup, open: (String) -> Void
    @State private var entry: Youdao.Entry?
    @State private var note: String?

    var body: some View {
        DictionaryPage {
            if let entry {
                let layout = entry.layout.leading(with: PartOfSpeech.of(lookup.text, in: lookup.sentence, at: lookup.offset))
                EntryView(word: entry.word.isEmpty ? lookup.text : entry.word, sounds: sounds(entry), forms: layout.forms, layout: layout, lookup: lookup, open: open)
                if layout.forms.isEmpty, !entry.base.isEmpty, entry.base != lookup.key { OtherWord(label: String(localized: "Base form:"), word: entry.base, open: open) }
            } else { DictionaryNote(text: note) }
        }
        .task {
            do {
                entry = try await Youdao.lookup(lookup.key)
                if entry == nil { note = String(localized: "Youdao has no entry for “\(lookup.text)”.") }
            } catch { if !Task.isCancelled { note = String(localized: "Can’t reach Youdao. Check the internet connection.") } }
        }
    }

    private func sounds(_ e: Youdao.Entry) -> [EntryView.Sound] {
        [(String(localized: "UK"), e.uk, false), (String(localized: "US"), e.us, true)].filter { !$0.1.isEmpty }.map { label, phonetic, american in
            .init(label: label, phonetic: phonetic) { Speaker.shared.play(Youdao.voice(lookup.key, american: american)) }
        }
    }
}

/// The room every dictionary is set in.
private struct DictionaryPage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) { content }
                .font(.system(size: 15)).lineSpacing(3).padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 20).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Why there is no entry, or that one is on its way.
private struct DictionaryNote: View {
    let text: String?
    @Environment(\.theme) private var theme
    var body: some View { if let text { Text(text).foregroundStyle(theme.muted) } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 30) } }
}

/// A way to another word.
private struct OtherWord: View {
    let label: String, word: String, open: (String) -> Void
    @Environment(\.theme) private var theme
    var body: some View {
        Button { open(word) } label: { Text(label + " ").foregroundStyle(theme.muted) + Text(word).font(.custom("Georgia", size: 15)).underline() }.buttonStyle(.plain)
    }
}

/// The words a phrase without an entry is made of.
private struct Parts: View {
    let lookup: Lookup, open: (String) -> Void
    var body: some View {
        let parts = Tokenizer.tokens(in: lookup.word, language: lookup.language).map { Language.word(ofKey: $0.key) }
        if parts.count > 1 { HStack { ForEach(parts, id: \.self) { p in Button(p) { open(p) }.buttonStyle(.plain).underline() } } }
    }
}

#if !os(macOS)
/// The system draws its dictionaries itself, out of reach of the app. What is copied there can be added with one tap.
private struct PasteBar: View {
    let lookup: Lookup
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    /// Seen without reading what was copied, which would ask for permission.
    @State private var before = UIPasteboard.general.changeCount
    @State private var copied = false
    @State private var added: String?

    var body: some View {
        HStack(spacing: 10) {
            Text(added.map { "Added “\($0)”" } ?? (copied ? "Add what you copied:" : "To add a meaning, hold it and choose Copy.") as LocalizedStringKey).lineLimit(1).foregroundStyle(theme.muted)
            Spacer(minLength: 0)
            if copied {
                PasteButton(payloadType: String.self) { items in
                    Task { @MainActor in
                        guard let text = items.first.map(NotedText.clean), !text.isEmpty else { return }
                        if !Meanings.contains(text, in: model.store?.terms[lookup.key]?.translation ?? "") { model.toggle(text, for: lookup) }
                        added = text; copied = false
                    }
                }.labelStyle(.titleAndIcon).buttonBorderShape(.capsule).controlSize(.small).tint(theme.accent)
            }
        }
        .font(.system(size: 13)).padding(.horizontal, 16).frame(height: 44)
        .overlay(alignment: .top) { theme.line.frame(height: 1) }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(400))
                let now = UIPasteboard.general.changeCount
                if now != before { before = now; copied = true; added = nil }
            }
        }
    }
}
#endif

/// Puts a meaning into your translation, or takes it out.
private struct NoteButton: View {
    let text: String, lookup: Lookup
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        let on = Meanings.contains(text, in: model.store?.terms[lookup.key]?.translation ?? "")
        Button { model.toggle(text, for: lookup) } label: { Image(systemName: on ? "checkmark.circle.fill" : "plus.circle").foregroundStyle(on ? theme.accent : theme.muted).contentShape(.rect) }
            .buttonStyle(.plain).help(on ? "Remove from Translation" : "Add to Translation").accessibilityLabel(on ? "Remove from Translation" : "Add to Translation")
    }
}

extension AppModel {
    func toggle(_ meaning: String, for lookup: Lookup) {
        perform { store in
            var t = store.draft(lookup.key, text: lookup.text, language: lookup.language)
            t.translation = Meanings.toggle(meaning, in: t.translation)
            try store.save(t)
        }
    }
}

/// Explanations in English for words of any language.
private struct WiktionaryView: View {
    let lookup: Lookup, open: (String) -> Void
    @Environment(\.theme) private var theme
    @State private var entries: [Wiktionary.Entry]?
    /// For "plural of cheval", what "cheval" means.
    @State private var base: (word: String, entries: [Wiktionary.Entry])?
    @State private var failed = false

    var body: some View {
        DictionaryPage {
            if let entries {
                if entries.isEmpty {
                    DictionaryNote(text: String(localized: "Wiktionary has no entry for “\(lookup.text)”."))
                    Parts(lookup: lookup, open: open)
                } else { EntryView(word: lookup.text, layout: Wiktionary.layout(entries), lookup: lookup, open: open) }
                if let base {
                    theme.line.frame(height: 1)
                    EntryView(word: base.word, layout: Wiktionary.layout(base.entries), lookup: lookup, open: open)
                }
                Link("Open in Wiktionary", destination: Wiktionary.page(lookup.text)).font(.system(size: 12)).foregroundStyle(theme.muted)
            } else { DictionaryNote(text: failed ? String(localized: "Can’t reach Wiktionary. Check the internet connection.") : nil) }
        }
        .task {
            do {
                let found = try await Wiktionary.lookup(lookup.text, language: lookup.language)
                entries = found
                if let word = found.lazy.compactMap(\.base).first, word != lookup.text, let more = try? await Wiktionary.lookup(word, language: lookup.language), !more.isEmpty { base = (word, more) }
            } catch { failed = !Task.isCancelled }
        }
    }
}

/// A dictionary fetched for the language of the book, or the offer to fetch it.
private struct PackView: View {
    let lookup: Lookup, pack: DictionaryPack, open: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        DictionaryPage {
            if let d = Dictionaries.shared.packs[pack.id] {
                let entries = d.lookup(lookup.query, base: base)
                if entries.isEmpty {
                    DictionaryNote(text: String(localized: "There is no entry for “\(lookup.text)”. Try the other dictionaries."))
                    Parts(lookup: lookup, open: open)
                }
                ForEach(entries) { e in
                    if e.id != entries.first?.id { theme.line.frame(height: 1) }
                    EntryView(word: e.word, sounds: e.phonetic.isEmpty ? [] : [.init(label: "", phonetic: e.phonetic, play: nil)], layout: e.layout, lookup: lookup, open: open, own: true)
                }
            } else { PackOffer(pack: pack) }
        }
    }

    private var base: String? {
        lookup.language == .english ? BuiltInDictionary.shared?.base(of: lookup.key) : lookup.language.baseForm(of: lookup.text, in: lookup.sentence)
    }
}

/// What there is to download, how far it is, or why it failed.
struct PackOffer: View {
    let pack: DictionaryPack
    @Environment(\.theme) private var theme
    private var dictionaries: Dictionaries { .shared }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(pack.name) dictionary").font(.custom("Georgia", size: 18))
            if let part = dictionaries.fetching[pack.id] {
                ProgressView(value: part).tint(theme.accent).frame(maxWidth: 260)
                HStack(spacing: 14) {
                    Text(part < 1 ? "Downloading…" : "Getting it ready…").foregroundStyle(theme.muted)
                    if part < 1 { Button("Cancel") { dictionaries.cancel(pack) }.buttonStyle(.plain).underline().foregroundStyle(theme.muted) }
                }
            } else {
                Text(dictionaries.problems[pack.id] ?? String(localized: "Free to download, \(pack.megabytes). After that it works offline.")).foregroundStyle(dictionaries.problems[pack.id] == nil ? theme.muted : theme.danger).fixedSize(horizontal: false, vertical: true)
                Button(dictionaries.problems[pack.id] == nil ? "Download" : "Try Again") { dictionaries.fetch(pack) }.buttonStyle(PillButton(prominent: true))
                Text("Another language can be chosen in Settings, under Dictionaries.").font(.system(size: 12.5)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The dictionary that comes with Luthier.
private struct BuiltInView: View {
    let lookup: Lookup, open: (String) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let entries = BuiltInDictionary.shared?.lookup(lookup.key, as: PartOfSpeech.of(lookup.text, in: lookup.sentence, at: lookup.offset)) ?? []
        DictionaryPage {
            if entries.isEmpty {
                DictionaryNote(text: lookup.text.first?.isUppercase == true && !lookup.text.contains(" ") ? String(localized: "There is no entry for “\(lookup.text)”. It may be a name, which Pictures or a dictionary online can explain.") : String(localized: "There is no entry for “\(lookup.text)”."))
                Parts(lookup: lookup, open: open)
            }
            ForEach(entries) { e in
                if e.id != entries.first?.id { theme.line.frame(height: 1) }
                EntryView(word: e.word, sounds: e.phonetic.isEmpty ? [] : [.init(label: "", phonetic: e.phonetic, play: nil)], rank: e.rank, forms: e.forms, layout: Dictionaries.reader(of: .english).tag == "zh-Hant" ? e.layout.traditional : e.layout, lookup: lookup, open: open)
            }
        }
    }
}

/// An entry, set the same way whichever dictionary it is from: translations first, each of them a button, then explanations in English.
@MainActor private struct EntryView: View {
    struct Sound: Identifiable { let label: String, phonetic: String, play: (() -> Void)?; var id: String { label + phonetic } }
    let word: String
    var sounds: [Sound] = [], rank: Int?, forms: [String] = []
    let layout: EntryLayout, lookup: Lookup, open: (String) -> Void
    @Environment(\.theme) private var theme
    /// A dictionary that explains in the reader's language only.
    var own = false
    @AppStorage("explainIn") private var chosen = "both"
    private var language: String { own ? "both" : Dictionaries.readsChinese ? chosen : "en" }
    @State private var all = false
    /// The sound of the form itself: "fell" isn't said as "fall".
    /// Left out where the form has an entry of its own to show it.
    private var said: String {
        guard lookup.language == .english, sounds.allSatisfy({ $0.play == nil }) else { return "" }
        return BuiltInDictionary.shared?.lookup(lookup.key).contains { Tokenizer.key($0.word) == lookup.key } == true ? "" : BuiltInDictionary.shared?.phonetic(of: lookup.key).flatMap { $0.isEmpty ? nil : " /\($0)/" } ?? ""
    }
    private var isTheWord: Bool { Tokenizer.key(word, language: lookup.language) == lookup.key }

    /// Without the old, long explanations of words such as "to", where there is a translation.
    private var explained: [EntryLayout.Group] {
        layout.groups.map { g in
            var g = g
            if language != "en", layout.groups.contains(where: { !$0.chinese.isEmpty }) { g.english.removeAll { $0.isDated && (rank ?? .max <= 1000 || $0.text.count > 120) } }
            return g
        }.filter { !$0.english.isEmpty }
    }

    var body: some View {
        let translated = layout.groups.filter { !$0.chinese.isEmpty }, oneByOne = layout.isExplained
        // Someone who chose one language still sees the other when that is all there is.
        let chinese = !translated.isEmpty && (language != "en" || !translated.isEmpty && self.explained.isEmpty)
        // Explanations that stand with the translations needn't come again.
        let explained = !(chinese && oneByOne) ? self.explained : self.explained.compactMap { g in var g = g; g.english.removeAll { !$0.isExtra }; return g.english.isEmpty ? nil : g }
        let english = !explained.isEmpty && (language != "zh" || translated.isEmpty)
        let most = chinese ? oneByOne ? 0 : 2 : 4, examples = chinese && translated.contains { $0.chinese.contains { !$0.example.isEmpty } }, more = english ? explained.reduce(0) { $0 + max(0, $1.english.count - most) } : 0
        VStack(alignment: .leading, spacing: 12) {
            heading
            if chinese {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(translated) { g in
                        ForEach(Array(g.chinese.enumerated()), id: \.element) { n, row in
                            let label = row.label.isEmpty ? g.short : row.label
                            Choices(label: n > 0 && g.chinese[n - 1].label == row.label ? "" : label, words: row.words, row: language == "zh" ? nil : row, examples: all, lookup: lookup).accessibilityLabel(PartOfSpeech.name(g.part))
                        }
                    }
                    if !layout.also.isEmpty { Choices(label: String(localized: "also"), words: layout.also, lookup: lookup, quiet: true).padding(.top, 2) }
                    ForEach(layout.fields, id: \.self) { Choices(label: Self.names[$0.name] ?? $0.name, words: $0.words, lookup: lookup, wide: true) }
                }
            }
            if english {
                VStack(alignment: .leading, spacing: 9) {
                    if chinese, all || most > 0 { Text("In English").font(.system(size: 12, weight: .medium)).foregroundStyle(theme.muted).padding(.top, 4) }
                    ForEach(explained) { g in
                        ForEach(Array((all ? g.english : Array(g.english.prefix(most))).enumerated()), id: \.element) { n, m in MeaningRow(label: n == 0 ? g.short : "", meaning: m, whole: all, lookup: lookup) }
                    }
                }
            }
            if more > 0 || examples { Button(all ? "Show Less" : examples ? more > 0 ? "Examples and More" : "Examples" : most == 0 ? "More in English" : "Show \(more) More") { all.toggle() }.buttonStyle(PillButton(small: true)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(word).font(.custom("Georgia", size: 20))
                ForEach(sounds) { s in
                    if let play = s.play {
                        Button(action: play) {
                            HStack(spacing: 4) { Text(s.label).font(.system(size: 12)); Text(verbatim: "/\(s.phonetic)/"); Image(systemName: "speaker.wave.2").font(.system(size: 11)) }.contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityLabel("Listen, \(s.label)")
                    } else { Text(verbatim: "/\(s.phonetic)/") }
                }.font(.system(size: 14)).foregroundStyle(theme.muted).lineLimit(1)
                Spacer(minLength: 0)
                if let r = rank { Text(r <= 1000 ? "Top 1,000" : r <= 5000 ? "Common" : r <= 15000 ? "Less common" : "Rare").font(.system(size: 12)).foregroundStyle(theme.muted).fixedSize().help("Number \(r) by frequency") }
            }
            ForEach(forms, id: \.self) { f in
                let shown = EntryLayout.name(ofForm: f), line = Text(verbatim: isTheWord ? shown : "\(lookup.word)\(said): \(shown)").font(.custom("Georgia", size: 14).italic()).foregroundStyle(theme.muted)
                // "past tense of tug" under "tugged" leads to "tug".
                if isTheWord, let base = f.range(of: " of ", options: .backwards).map({ String(f[$0.upperBound...]) }) { Button { open(base) } label: { line.underline() }.buttonStyle(.plain).help("Look up “\(base)”") } else { line }
            }
        }
    }

    private static let names = ["计": String(localized: "computing"), "医": String(localized: "medicine"), "化": String(localized: "chemistry"), "法": String(localized: "law"), "经": String(localized: "business"), "机": String(localized: "engineering"),
                                "电": String(localized: "electricity"), "建": String(localized: "building"), "体": String(localized: "sport"), "人名": String(localized: "name"), "地名": String(localized: "place"), "电影": String(localized: "film"), "地质": String(localized: "geology")]
}

/// The part of speech in a column of its own, as in a printed dictionary.
private struct PartLabel: View {
    let text: String
    @Environment(\.theme) private var theme
    var body: some View { Text(text).font(.custom("Georgia", size: 13.5).italic()).foregroundStyle(theme.muted).lineLimit(1).fixedSize().frame(width: 38, alignment: .leading) }
}

/// Short translations next to each other. A click notes just that one, another takes it back.
private struct Choices: View {
    let label: String, words: [String]
    /// The meaning they stand for, if it is explained.
    var row: EntryLayout.Row?, examples = false
    let lookup: Lookup
    /// For labels longer than a part of speech.
    var wide = false
    var quiet = false
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    var body: some View {
        let noted = model.store?.terms[lookup.key]?.translation ?? ""
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if wide { Text(label).font(.custom("Georgia", size: 12.5).italic()).foregroundStyle(theme.muted).padding(.trailing, 6) } else { PartLabel(text: label) }
            VStack(alignment: .leading, spacing: 3) {
                if !words.isEmpty { Flow(spacing: 5) { ForEach(words, id: \.self) { w in Choice(word: w, on: Meanings.contains(w, in: noted), quiet: wide || quiet) { model.toggle(w, for: lookup) } } } }
                if let row, !row.note.isEmpty {
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.note).font(.system(size: 13.5)).foregroundStyle(theme.ink.opacity(0.72)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        if words.isEmpty { NoteButton(text: row.note, lookup: lookup) }
                    }.padding(.leading, 6)
                }
                if let row, examples, !row.example.isEmpty {
                    VStack(alignment: .leading, spacing: 1) { Text(row.example).font(.custom("Georgia", size: 13.5).italic()); if !row.exampleTranslation.isEmpty { Text(row.exampleTranslation).font(.system(size: 13)) } }
                        .foregroundStyle(theme.muted).textSelection(.enabled).padding(.leading, 6).padding(.bottom, 3)
                }
            }
        }
    }
}

private struct Choice: View {
    let word: String, on: Bool, quiet: Bool, action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Text(word).font(.system(size: quiet ? 13.5 : 15.5)).lineSpacing(1).multilineTextAlignment(.leading).padding(.horizontal, 6).padding(.vertical, Device.isTouch ? 5 : 2)
                .foregroundStyle(on ? theme.onAccent : quiet ? theme.muted : theme.ink).background(on ? theme.accent : hovering ? theme.fill : theme.fill.opacity(quiet ? 0 : 0.6), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.help(on ? "Remove from Translation" : "Add to Translation").accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct MeaningRow: View {
    let label: String, meaning: EntryLayout.Meaning, whole: Bool, lookup: Lookup
    @Environment(\.theme) private var theme
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            PartLabel(text: label).padding(.trailing, 6)
            VStack(alignment: .leading, spacing: 3) {
                (Text(meaning.field.isEmpty ? "" : meaning.field + "  ").font(.custom("Georgia", size: 13).italic()).foregroundStyle(theme.muted) + Text(meaning.text))
                    .lineLimit(whole ? nil : 3).textSelection(.enabled)
                if !meaning.example.isEmpty { Text(meaning.example).font(.custom("Georgia", size: 13.5).italic()).foregroundStyle(theme.muted).lineLimit(whole ? nil : 2).textSelection(.enabled) }
            }.font(.system(size: 14)).foregroundStyle(theme.ink.opacity(0.82)).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
            NoteButton(text: meaning.text, lookup: lookup)
        }
    }
}

/// Lays views out like words in a line.
private struct Flow: Layout {
    var spacing: CGFloat
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, arrange(bounds.width, subviews)) { v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size)) }
    }
    private func arrange(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        var out: [CGRect] = [], x = 0.0, y = 0.0, line = 0.0
        for v in views {
            let size = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            out.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing; line = max(line, size.height)
        }
        return out
    }
}

private struct SentencesView: View {
    let word: String
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var examples: [Example]?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if examples?.isEmpty == true { Text("No other sentences in your books.").foregroundStyle(theme.muted) }
                ForEach(examples ?? []) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(marked(e.sentence)).font(.custom("Georgia", size: 15)).lineSpacing(3).textSelection(.enabled)
                        Text("\(e.book), page \(e.page)").font(.system(size: 12)).foregroundStyle(theme.muted)
                    }
                }
            }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { examples = model.store?.examples(of: word) }
    }

    private func marked(_ sentence: String) -> AttributedString {
        var out = AttributedString(sentence)
        let language = Language(ofKey: word)
        if language.isUnspaced {
            if let r = out.range(of: Language.word(ofKey: word)) { out[r].font = .custom("Georgia", size: 15).bold() }
            return out
        }
        let words = Tokenizer.tokens(in: Language.word(ofKey: word), language: language).map(\.key), tokens = Tokenizer.tokens(in: sentence, language: language)
        for i in tokens.indices where tokens[i...].prefix(words.count).map(\.key) == words {
            let start = tokens[i].range.location, end = NSMaxRange(tokens[i + words.count - 1].range)
            if let r = Range(NSRange(location: start, length: end - start), in: out) { out[r].font = .custom("Georgia", size: 15).bold() }
        }
        return out
    }
}

/// A sentence or passage in your language.
private struct PassageTranslation: View {
    let sentence: String, language: Language
    /// On an iPhone a long sentence fills the panel, so the translation goes first. The sentence is on the page above anyway.
    let compact: Bool
    @Environment(\.theme) private var theme
    @AppStorage("translator") private var translator = Dictionaries.readsChinese ? "youdao" : "apple"
    @State private var result: String?
    @State private var note: String?
    @State private var apple: TranslationSession.Configuration?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !compact { original }
                if let result { Text(result).font(.system(size: 18)).lineSpacing(6).textSelection(.enabled) }
                else if let note {
                    Text(note).foregroundStyle(theme.muted)
                    if apple == nil { Button("Translate on This \(Device.name)") { useApple() }.buttonStyle(PillButton(small: true)) }
                } else { ProgressView().controlSize(.small) }
                if compact { original }
            }.padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
        .task {
            guard translator == "youdao", language == .english, Dictionaries.readsChinese else { return useApple() }
            do { result = try await Youdao.translate(sentence); if result == nil { note = String(localized: "Youdao returned no translation.") } }
            catch { if !Task.isCancelled { note = String(localized: "Can’t reach Youdao. Check the internet connection.") } }
        }
        .translationTask(apple) { session in
            do { result = try await session.translate(sentence).targetText } catch { note = Device.isTouch ? String(localized: "\(Device.system) couldn’t translate this. Languages can be downloaded in the Translate app.") : String(localized: "macOS couldn’t translate this. Languages can be downloaded in System Settings, under Language & Region.") }
        }
    }

    private var original: some View { Text(sentence).font(.custom("Georgia", size: 16)).foregroundStyle(theme.muted).lineSpacing(4).textSelection(.enabled) }

    private func useApple() {
        note = nil
        let mine = Dictionaries.reader(of: language)
        guard mine.code != language.code else { note = String(localized: "Choose your language in Settings, under Dictionaries, to translate into it."); return }
        apple = .init(source: Locale.Language(identifier: language.code == "lzh" ? "zh-Hant" : language.tag), target: Locale.Language(identifier: mine.tag))
    }
}
