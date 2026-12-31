import LuthierCore
import SwiftUI

/// The word, phrase or passage being looked at.
struct Lookup: Equatable {
    var key: String, text: String, sentence: String
    /// Position in the section, and where it is in the page for placing the panel.
    var range: NSRange, rect: CGRect
    /// Longer selections are for translating, highlighting and copying rather than for a dictionary.
    var isPassage = false
    /// How far into the sentence the word stands.
    var offset = 0
    var language: Language { Language(ofKey: key) }
    /// The word as dictionaries list it, and as it stands in the text where capitals matter.
    var word: String { Language.word(ofKey: key) }
    var query: String { language.keepsCapitals ? text : word }
}

struct ReaderView: View {
    let book: Book
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    private var settings = TextSettings()
    @State private var cache = LayoutCache()
    @State private var lookup: Lookup?
    @State private var translating = false
    @State private var popover: Popover?
    @State private var dragging: Double?
    @State private var undo: [String]?
    @State private var reviewing: [Recall]?
    /// The place the book was opened at, or that was last gone to here.
    @State private var here: [Int] = []
    @State private var opened = Date.distantFuture
    @State private var declined: SyncPlace?
    @State private var hovered: PageCanvas.Hit?
    @State private var clock = ReadingClock()
    @State private var voice = ReadAloud()
    @State private var names: Set<String> = []
    @State private var speed: Double?
    /// How much of the page the on-screen keyboard covers.
    @State private var keyboard = 0.0
    @State private var narrow = false
    /// The page is set once the window has changed to the reader, so that a tap on a book is answered at once.
    @State private var ready = false
    @Environment(\.scenePhase) private var phase

    private enum Popover: Identifiable { case contents, search, style; var id: Self { self } }

    init(book: Book) { self.book = book }

    private var store: Store { model.store! }

    /// Everything about the visible page that the views and actions need.
    @MainActor private struct Screen {
        let section: LuthierCore.Section, layout: PageLayout, first: Int, visible: NSRange
        let tokens: [Token], terms: [Term?]
        let allTokens: [Token]
        var isLastInSection: Bool { first + layout.type.columns >= layout.columns.count }
    }

    private var preference: Typography.Preference {
        var p = settings.style.preference
        // Two columns would have to run from right to left as well.
        if book.language.isRightToLeft { p.columns = .one }
        return p
    }

    private func screen(in size: CGSize) -> Screen { screen(of: book, in: size) }

    private func screen(of book: Book, in size: CGSize) -> Screen {
        cache.size = size
        let section = cache.section(store, book)
        let type = Typography(width: size.width, height: size.height, preference: preference)
        let layout = cache.layout(store, section, type: type, style: settings.style, theme: theme)
        let column = layout.column(at: section.position(of: book.page, offset: book.offset)), first = column - column % type.columns
        let last = min(first + type.columns, layout.columns.count) - 1
        let visible = NSUnionRange(layout.characters(inColumn: first), layout.characters(inColumn: last))
        let all = cache.tokens(store, section)
        let tokens = all.filter { NSIntersectionRange($0.range, visible).length > 0 }
        return Screen(section: section, layout: layout, first: first, visible: visible, tokens: tokens, terms: tokens.map { store.term(for: $0.key) }, allTokens: all)
    }

    var body: some View {
        GeometryReader { window in
            // At first there may be no size yet, and setting a chapter in columns of no width takes seconds.
            if ready, window.size.width > 150 { reader(window) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task { try? await Task.sleep(for: .milliseconds(20)); ready = true }
        .coordinateSpace(.named("reader"))
        .background(theme.paper)
        .navigationTitle(book.title)
        .toolbar { toolbar }
        .barBackground(theme.paper)
        // Another device went on reading: the word that was looked up here is no longer on the page.
        .onChange(of: [book.page, book.offset]) { _, now in if now != here { voice.stop(); close(); here = now } }
        .onAppear { here = [book.page, book.offset]; opened = book.moved; touch(); names = store.names(in: book.id); speed = store.readingSpeed() }
        .onDisappear { voice.stop(); record(words: 0) }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in clock.pause() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in clock.resume() }
        #else
        .ignoresSafeArea(.keyboard)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { phase == .active ? clock.resume() : clock.pause() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { n in
            guard let frame = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
            // Not animated: the frame and the content of the word panel could end up at different heights.
            keyboard = max(0, window.bounds.height - window.safeAreaInsets.bottom - window.convert(frame, from: nil).minY)
        }
        // Reading a page takes longer than the screen stays on by itself.
        .task(id: "\(book.page) \(book.offset) \(lookup?.key ?? "")") {
            UIApplication.shared.isIdleTimerDisabled = true
            try? await Task.sleep(for: .seconds(300))
            if !Task.isCancelled { UIApplication.shared.isIdleTimerDisabled = false }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        #endif
    }

    private func reader(_ window: GeometryProxy) -> some View {
        let size = CGSize(width: window.size.width, height: max(100, window.size.height - footerHeight)), screen = screen(in: size)
        return VStack(spacing: 0) {
            page(screen).frame(height: size.height)
            footer(screen)
        }
        .overlay(alignment: .topLeading) { hoverCard(screen, in: size) }
        .overlay(alignment: .topLeading) {
            if let lookup {
                WordPanel(lookup: lookup, book: book.id, translating: $translating, window: CGSize(width: window.size.width, height: window.size.height - keyboard), covered: keyboard, word: screen.layout.rect(for: lookup.range, first: screen.first),
                          marked: mark(covering: lookup, screen) != nil, highlight: { toggleHighlight(screen) }, copy: { copy() },
                          open: { word in self.lookup = Lookup(key: Tokenizer.key(word, language: book.language), text: word, sentence: lookup.sentence, range: lookup.range, rect: lookup.rect) },
                          close: close)
            }
        }
        .overlay(alignment: .bottom) { VStack(spacing: 0) { elsewhereBar; undoBar }.padding(.bottom, footerHeight) }
        .background { shortcuts(screen) }
        .onChange(of: window.size.width, initial: true) { narrow = window.size.width < 600 }
        .sheet(isPresented: Binding(get: { reviewing != nil }, set: { if !$0 { reviewing = nil } })) { ReviewView(recalls: reviewing ?? []).environment(model).environment(\.theme, theme) }
        .onChange(of: voice.finished) { if voice.isOn { continueSpeaking(screen) } }
    }

    private func canvas(_ s: Screen) -> PageCanvas {
        let marks = store.marks(in: book.id)
        return PageCanvas(
            layout: s.layout, first: s.first, tokens: s.tokens,
            colors: settings.highlights ? zip(s.tokens, s.terms).compactMap { t, term in
                if term == nil, names.contains(t.key) { return nil }
                return theme.highlight(term?.status).map { (t.range, $0) }
            } : [],
            marks: marks.filter { !$0.isBookmark && $0.page >= s.section.first && $0.page <= s.section.last }.map { NSRange(location: s.section.position(of: $0.page, offset: $0.offset), length: $0.length) },
            selected: lookup?.range, spoken: voice.isOn ? voice.range : nil, theme: theme,
            onHit: { hit, edge in
                if let hit { select(hit, s) } else if lookup != nil { close() } else if let edge { (edge == .left) == book.language.isRightToLeft ? next(s) : previous(s) }
            },
            onHover: { hovered = $0 }, onKey: { key($0, s) })
    }

    private func page(_ s: Screen) -> some View {
        var c = canvas(s)
        c.beside = { forward in
            guard let size = cache.size, let place = forward ? following(s) : preceding(s) else { return nil }
            var there = book
            there.page = place.page; there.offset = place.offset
            return canvas(screen(of: there, in: size))
        }
        return c
        .overlay(alignment: .topTrailing) {
            if isBookmarked(s) {
                if !Device.isTouch { Image(systemName: "bookmark.fill").font(.system(size: 22)).foregroundStyle(theme.marker).padding(.trailing, 22).offset(y: -4).accessibilityLabel("Bookmarked") }
            }
        }
    }

    /// What you noted about a word, shown while the pointer rests on it.
    @ViewBuilder private func hoverCard(_ s: Screen, in window: CGSize) -> some View {
        if lookup == nil, let hovered, let i = s.tokens.firstIndex(where: { $0.range == hovered.range }), let term = s.terms[i] {
            let meaning = store.meaning(of: term), picture = store.pictureKey(for: term).flatMap { store.picture(for: $0) }
            if !meaning.isEmpty || picture != nil {
                HoverCard(term: term, meaning: meaning, picture: picture).id(hovered.range.location).modifier(NearWord(word: hovered.rect, window: window)).allowsHitTesting(false)
            }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { model.reading = nil } label: { Label("Books", systemImage: "chevron.backward") }.help("Back to Books").keyboardShortcut("[")
        }
        ToolbarItem(placement: .principal) {
            if narrow { EmptyView() } else { slider }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            tool(.contents, "Contents, Bookmarks and Highlights", "list.bullet", "t") { MarksView(book: book, go: { go(to: $0, offset: $1); popover = nil }, slider: narrow ? AnyView(slider) : nil) }
            tool(.search, "Search in This Book", "magnifyingglass", "f") { SearchView(book: book) { m in go(to: m.page, offset: m.offset, found: m.length); popover = nil } }
            Button { voice.isOn ? voice.stop() : speakNow() } label: { Label(voice.isOn ? "Stop Reading" : "Read Aloud", systemImage: voice.isOn ? "stop.fill" : "speaker.wave.2") }.help(voice.isOn ? "Stop Reading" : "Read Aloud")
            tool(.style, "Text and Theme", "textformat.size", nil) { TextStyleView().padding(18).popoverSize(320) }
            #if !os(macOS)
            Button { if let s = now { toggleBookmark(s) } } label: { Label("Bookmark", systemImage: now.map(isBookmarked) == true ? "bookmark.fill" : "bookmark") }
            #endif
        }
    }

    private var slider: some View {
            HStack(spacing: 10) {
                Slider(value: Binding(get: { dragging ?? Double(book.page) }, set: { dragging = $0 }), in: 1...Double(max(2, book.pageCount))) { editing in
                    if !editing, let d = dragging { go(to: Int(d.rounded())); dragging = nil }
                }
                .controlSize(.small).frame(width: narrow ? nil : 180).accessibilityLabel("Page").accessibilityValue("\(book.page) of \(book.pageCount)")
                Text("\(Int((dragging ?? Double(book.page)).rounded())) of \(book.pageCount)").font(.system(size: 12)).monospacedDigit().foregroundStyle(theme.muted)
                    .frame(minWidth: 76, alignment: .leading)
            }.padding(.horizontal, 12)
    }

    private func tool(_ p: Popover, _ name: LocalizedStringKey, _ icon: String, _ key: KeyEquivalent?, @ViewBuilder content: @escaping () -> some View) -> some View {
        Button { popover = popover == p ? nil : p } label: { Label(name, systemImage: icon) }.help(name)
            .keyboardShortcut(key.map { KeyboardShortcut($0) })
            .popover(isPresented: Binding(get: { popover == p }, set: { if !$0, popover == p { popover = nil } }), arrowEdge: .bottom) { content().themedPopover(theme) }
    }

    private func shortcuts(_ s: Screen) -> some View {
        Button("Bookmark") { toggleBookmark(s) }.keyboardShortcut("d").opacity(0).accessibilityHidden(true)
    }

    // MARK: Bottom line

    private func footer(_ s: Screen) -> some View {
        let recalls = s.isLastInSection ? cache.recalls(store, s.section) : []
        return HStack(spacing: 12) {
            if !narrow { Text(s.section.title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
            markRest(s, short: narrow && !recalls.isEmpty)
            Group {
                if !recalls.isEmpty {
                    Button("Review") { voice.stop(); close(); reviewing = recalls }.buttonStyle(PillButton(small: true)).fixedSize().help("Recall words from this chapter that you’re learning")
                } else { Text(left(s)).monospacedDigit().lineLimit(1) }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.system(size: 12)).foregroundStyle(theme.muted).padding(.horizontal, narrow ? 20 : 24).frame(height: footerHeight)
    }
    private var footerHeight: Double { Device.name == "iPhone" ? 34 : 44 }

    /// The page as it is now, for actions that don't start from the page itself.
    private var now: Screen? { cache.size.map(screen(in:)) }

    private func left(_ s: Screen) -> String {
        let share = percent(Int((Double(book.page) / Double(max(1, book.pageCount)) * 100).rounded()))
        let end = NSMaxRange(s.visible), words = s.allTokens.reduce(0) { $0 + ($1.range.location >= end ? 1 : 0) }
        if narrow { return share }
        if s.isLastInSection { return s.section.last >= book.pageCount ? String(localized: "End of book") : String(localized: "Last page of chapter") }
        let turns = (s.layout.columns.count - 1 - s.first) / s.layout.type.columns
        if let speed { return String(localized: "\(max(1, Int((Double(words) / speed).rounded()))) min left in chapter") + "  ·  " + share }
        return String(localized: "\(turns) pages left in chapter") + "  ·  " + share
    }

    private func rest(_ s: Screen) -> Set<String> { Set(zip(s.tokens, s.terms).filter { $1 == nil && !names.contains($0.key) }.map { t, _ in t.key }) }

    @ViewBuilder private func markRest(_ s: Screen, short: Bool) -> some View {
        let last = s.isLastInSection && s.section.last >= book.pageCount, n = rest(s).count
        if last, n == 0 { Button("Finish Book") { finish(s) }.buttonStyle(PillButton(prominent: true, small: true)) } else if n > 0 {
            Button(last || short ? "Mark Rest as Known" : "Mark Rest as Known & Continue") { markRestKnown(s) }
                .buttonStyle(PillButton(small: true)).fixedSize().help("Marks the \(n) highlighted new words on this page as known (M)")
        }
    }

    /// Both were read without hearing of each other. The later one counts, and the other place is one tap away.
    @ViewBuilder private var elsewhereBar: some View {
        if let place = model.sync?.places[book.id], place != declined, place.moved > opened, place.moved < book.moved, place.page != book.page {
            HStack(spacing: 14) {
                Text("Page \(place.page) on your \(place.device)")
                Button("Go There") { declined = place; go(to: place.page, offset: place.offset) }.buttonStyle(.plain).fontWeight(.semibold)
                Button { declined = place } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Stay Here")
            }
            .font(.system(size: 14)).foregroundStyle(theme.onAccent).padding(.horizontal, 18).padding(.vertical, 10)
            .background(theme.accent, in: .capsule).padding(.bottom, 12)
        }
    }

    @ViewBuilder private var undoBar: some View {
        if let words = undo {
            HStack(spacing: 14) {
                Text("Marked \(words.count) words as known")
                Button("Undo") { model.perform { try $0.delete(terms: words) }; undo = nil }.buttonStyle(.plain).fontWeight(.semibold)
            }
            .font(.system(size: 14)).foregroundStyle(theme.onAccent).padding(.horizontal, 18).padding(.vertical, 10)
            .background(theme.accent, in: .capsule).padding(.bottom, 12)
            .task(id: words) { try? await Task.sleep(for: .seconds(8)); if !Task.isCancelled { undo = nil } }
        }
    }

    // MARK: Words

    private func select(_ hit: PageCanvas.Hit, _ s: Screen) {
        let text = (s.section.text as NSString).substring(with: hit.range), key = Tokenizer.key(text, language: book.language)
        let passage = s.tokens.count { NSIntersectionRange($0.range, hit.range).length > 0 } > 7 || text.contains("\n")
        let place = passage ? (text: text, offset: 0) : Tokenizer.sentence(around: hit.range.location, in: s.section.text, language: book.language)
        lookup = Lookup(key: key, text: text, sentence: place.text, range: hit.range, rect: hit.rect, isPassage: passage, offset: place.offset)
        translating = passage
        hovered = nil
    }

    private func close() { lookup = nil; translating = false }

    private func key(_ key: PageCanvas.Key, _ s: Screen) {
        switch key {
        case .next: next(s)
        case .previous: previous(s)
        case .escape: if voice.isOn { voice.stop() } else { close() }
        case .translate: if let lookup, !lookup.isPassage { translating.toggle() }
        case .bookmark: toggleBookmark(s)
        case .highlight: if lookup != nil { toggleHighlight(s) }
        case .markRest: if !rest(s).isEmpty { markRestKnown(s) }
        case .speak: voice.isOn ? voice.stop() : speakNow()
        case .copy: copy()
        case .nextWord(let forward):
            let words = zip(s.tokens, s.terms).filter { t, term in term.map { $0.status.isLearning } ?? !names.contains(t.key) }.map(\.0)
            let at = lookup?.range.location
            let target = forward ? words.first { at == nil || $0.range.location > at! } : words.last { at == nil || $0.range.location < at! }
            if let target { select(.init(range: target.range, rect: s.layout.rect(for: target.range, first: s.first)), s) }
        case .status(let status):
            guard let lookup, !lookup.isPassage else { return }
            model.perform { store in
                var t = store.draft(lookup.key, text: lookup.text, language: lookup.language)
                t.status = status
                try store.save(t)
            }
        }
    }

    private func markRestKnown(_ s: Screen) {
        let words = rest(s)
        model.perform { try $0.save(words.map { Term(text: Language.word(ofKey: $0), status: .known, language: Language(ofKey: $0)) }) }
        undo = Array(words)
        if !(s.isLastInSection && s.section.last >= book.pageCount) { next(s) }
    }

    private func copy() {
        guard let lookup else { return }
        Clipboard.copy(lookup.text)
    }

    // MARK: Bookmarks and highlights

    /// A highlight covers the passage selected, or the sentence around a word.
    private func span(_ lookup: Lookup, _ s: Screen) -> NSRange {
        if lookup.isPassage { return lookup.range }
        let text = s.section.text as NSString, line = text.paragraphRange(for: lookup.range), found = text.range(of: lookup.sentence, range: line)
        // The sentence may occur twice in a paragraph; take the one around the word.
        var r = found
        while r.location != NSNotFound, NSMaxRange(r) <= lookup.range.location { r = text.range(of: lookup.sentence, range: NSRange(location: NSMaxRange(r), length: NSMaxRange(line) - NSMaxRange(r))) }
        return r.location == NSNotFound ? lookup.range : r
    }

    private func mark(covering lookup: Lookup, _ s: Screen) -> Mark? {
        let r = span(lookup, s)
        return store.marks(in: book.id).first { m in
            !m.isBookmark && (s.section.first...s.section.last).contains(m.page) && NSIntersectionRange(NSRange(location: s.section.position(of: m.page, offset: m.offset), length: m.length), r).length > 0
        }
    }

    private func toggleHighlight(_ s: Screen) {
        guard let lookup else { return }
        if let old = mark(covering: lookup, s) { return model.perform { try $0.delete(mark: old.id) } }
        let r = span(lookup, s), at = s.section.page(at: r.location)
        model.perform { try $0.save(Mark(book: book.id, page: at.page, offset: at.offset, length: r.length, text: (s.section.text as NSString).substring(with: r))) }
    }

    private func isBookmarked(_ s: Screen) -> Bool {
        store.marks(in: book.id).contains { $0.isBookmark && (s.section.first...s.section.last).contains($0.page) && NSLocationInRange(s.section.position(of: $0.page, offset: $0.offset), s.visible) }
    }

    private func toggleBookmark(_ s: Screen) {
        let here = store.marks(in: book.id).filter { $0.isBookmark && (s.section.first...s.section.last).contains($0.page) && NSLocationInRange(s.section.position(of: $0.page, offset: $0.offset), s.visible) }
        if !here.isEmpty { return model.perform { store in for m in here { try store.delete(mark: m.id) } } }
        let at = s.section.page(at: s.visible.location)
        let start = (s.section.text as NSString).substring(with: NSRange(location: s.visible.location, length: min(90, s.visible.length))).replacingOccurrences(of: "# ", with: "").replacingOccurrences(of: "\n", with: " ")
        model.perform { try $0.save(Mark(book: book.id, page: at.page, offset: at.offset, length: 0, text: Store.wholeWords(start) + "…")) }
    }

    // MARK: Reading aloud

    private func speakNow() { if let s = now { speak(s) } }

    private func speak(_ s: Screen) {
        close()
        voice.speak((s.section.text as NSString).substring(with: s.visible), from: s.visible.location, language: book.language)
    }

    private func continueSpeaking(_ s: Screen) {
        if s.isLastInSection && s.section.last >= book.pageCount { return voice.stop() }
        guard let place = following(s), let size = cache.size else { return voice.stop() }
        next(s)
        // Not `now`, which still shows the page that was just read.
        var b = book
        b.page = place.page; b.offset = place.offset
        let new = screen(of: b, in: size)
        Task { speak(new) }
    }

    // MARK: Turning pages

    private func next(_ s: Screen) {
        record(words: s.tokens.count)
        model.perform { store in
            let from = s.section.page(at: s.visible.location).page, to = s.section.page(at: NSMaxRange(s.visible)).page
            for page in from...max(from, to) { try store.markRead(book.id, page: page) }
        }
        if let p = following(s) { move(to: p.page, p.offset) }
    }

    private func previous(_ s: Screen) { if let p = preceding(s) { move(to: p.page, p.offset) } }

    /// Where the next page starts.
    private func following(_ s: Screen) -> (page: Int, offset: Int)? {
        if !s.isLastInSection { return s.section.page(at: s.layout.characters(inColumn: s.first + s.layout.type.columns).location) }
        return s.section.last < book.pageCount ? (s.section.last + 1, 0) : nil
    }

    private func preceding(_ s: Screen) -> (page: Int, offset: Int)? {
        if s.first > 0 { return s.section.page(at: s.layout.characters(inColumn: max(0, s.first - s.layout.type.columns)).location) }
        // The end of the section before, which then shows its last page.
        return s.section.first > 1 ? (s.section.first - 1, .max / 4) : nil
    }

    private func go(to page: Int, offset: Int = 0, found: Int = 0) {
        guard (1...max(1, book.pageCount)).contains(page) else { return }
        voice.stop()
        move(to: page, offset)
        if found > 0 {
            var b = book
            b.page = page; b.offset = offset
            let section = cache.section(store, b), range = NSRange(location: section.position(of: page, offset: offset), length: found)
            // Not `now`, which still shows the place that was left.
            guard let size = cache.size else { return }
            let s = screen(of: b, in: size)
            Task { select(.init(range: range, rect: s.layout.rect(for: range, first: s.first)), s) }
        }
    }

    private func move(to page: Int, _ offset: Int) {
        lookup = nil; translating = false; hovered = nil
        var b = book
        b.page = page
        b.offset = min(offset, max(0, (store.text(of: book.id, page: page) as NSString).length - 1))
        b.lastRead = .now; b.finished = false
        here = [b.page, b.offset]
        model.perform { try $0.update(b) }
    }

    /// Adds the time since the last page turn. Leafing through quickly isn't counted as reading.
    private func record(words: Int) {
        let seconds = min(clock.take(), 240)
        guard seconds > 3, words == 0 || Double(words) / seconds < 15 else { return }
        model.perform { try $0.addReading(book: book.id, seconds: seconds, words: words) }
        if words > 0 { speed = store.readingSpeed() }
    }

    private func touch() {
        var b = book
        b.lastRead = .now
        model.perform { try $0.update(b) }
    }

    private func finish(_ s: Screen) {
        record(words: s.tokens.count)
        var b = book
        b.finished = true; b.lastRead = .now
        model.perform { try $0.markRead(b.id, page: b.page); try $0.update(b) }
        model.reading = nil
    }
}

/// Time spent on the page while Luthier is in front.
@MainActor final class ReadingClock {
    private var sum = 0.0, start: Date? = .now
    func pause() { if let start { sum += -start.timeIntervalSinceNow }; start = nil }
    func resume() { if start == nil { start = .now } }
    func take() -> Double { pause(); defer { sum = 0; start = .now }; return sum }
}

enum Clipboard {
    @MainActor static func copy(_ s: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        #else
        UIPasteboard.general.string = s
        #endif
    }
}

private struct HoverCard: View {
    let term: Term, meaning: String, picture: Data?
    @Environment(\.theme) private var theme
    @State private var shown = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let picture, let image = PlatformImage(data: picture) { Image(platform: image).resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 150).clipShape(.rect(cornerRadius: 6)) }
            if !meaning.isEmpty { Text(meaning).font(.system(size: 14)).lineSpacing(3).lineLimit(6).fixedSize(horizontal: false, vertical: true) }
            if let reading = term.language.reading(of: term.text) { Text(reading).font(.system(size: 13)).foregroundStyle(theme.muted) }
            if !term.parent.isEmpty { Text(term.parent).font(.custom("Georgia", size: 13)).foregroundStyle(theme.muted) }
        }
        .padding(12).frame(maxWidth: 280, alignment: .leading).fixedSize()
        .background(theme.surface, in: .rect(cornerRadius: 10)).overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(theme.line, lineWidth: 0.5) }
        .shadow(color: .black.opacity(theme.dark ? 0.5 : 0.16), radius: 12, y: 4)
        .opacity(shown ? 1 : 0)
        .task { try? await Task.sleep(for: .milliseconds(350)); withAnimation(.easeOut(duration: 0.12)) { shown = !Task.isCancelled } }
    }
}

/// Places a card under a word, or above it near the bottom of the window.
private struct NearWord: ViewModifier {
    let word: CGRect, window: CGSize
    @State private var size = CGSize.zero
    func body(content: Content) -> some View {
        let below = word.maxY + 8 + size.height < window.height
        content.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .offset(x: min(max(word.midX - size.width / 2, 10), max(10, window.width - size.width - 10)), y: below ? word.maxY + 8 : word.minY - 8 - size.height)
    }
}

extension Image {
    init(platform: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: platform)
        #else
        self.init(uiImage: platform)
        #endif
    }
}

extension View {
    /// Coloured like the page all the way into the popover's arrow.
    func themedPopover(_ theme: Theme) -> some View {
        closesOnItsSide().foregroundStyle(theme.ink).tint(theme.accent).environment(\.theme, theme).background { theme.surface.padding(-80) }
            #if !os(macOS)
            // An open popover doesn't follow the window when another theme is chosen in it.
            .preferredColorScheme(theme.dark ? .dark : .light)
            #endif
    }

    private func closesOnItsSide() -> some View {
        #if os(macOS)
        self
        #else
        modifier(CloseOnItsSide())
        #endif
    }
}

#if !os(macOS)
/// On an iPhone held sideways these fill the screen, with nothing to show that they can be pulled down.
private struct CloseOnItsSide: ViewModifier {
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        HStack(alignment: .top, spacing: 0) {
            content
            if height == .compact {
                Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.ink).frame(width: 34, height: 34).background(theme.fill, in: .circle).contentShape(.circle) }
                    .buttonStyle(.plain).accessibilityLabel("Close").padding(.top, 14)
            }
        }
    }
}
#endif
