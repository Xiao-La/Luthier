import AVFoundation
import LuthierCore
import SwiftUI
import UniformTypeIdentifiers

/// Shared by the reader's popover and the settings window.
struct TextStyleView: View {
    private var themes = ThemeSettings()
    private var settings = TextSettings()
    init() {}

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                ForEach(Theme.Name.allCases) { name in
                    Button { themes.choose(name) } label: {
                        VStack(spacing: 5) {
                            Text("Aa").font(.custom("Georgia", size: 18)).foregroundStyle(name.theme.ink)
                                .frame(maxWidth: .infinity).frame(height: 44).background(name.theme.paper, in: .rect(cornerRadius: 9))
                                .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(themes.name == name ? Color.primary : .gray.opacity(0.35), lineWidth: themes.name == name ? 2 : 1) }
                            Text(name.rawValue.capitalized).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain).accessibilityLabel(name.rawValue.capitalized)
                }
            }
            Toggle("Switch between light and dark with the system", isOn: Binding(get: { themes.followsSystem }, set: { on in themes.prefersDark = themes.isDark; themes.followsSystem = on }))
            Divider()
            row("Text size") {
                HStack(spacing: 6) {
                    Button { TextSettings.changeSize(by: -1) } label: { Text("A").font(.custom("Georgia", size: 13)).frame(width: 30, height: 20) }.accessibilityLabel("Smaller")
                    Text(settings.size == 1 ? "Auto" : settings.size.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().frame(width: 44)
                    Button { TextSettings.changeSize(by: 1) } label: { Text("A").font(.custom("Georgia", size: 18)).frame(width: 30, height: 20) }.accessibilityLabel("Larger")
                }
            }
            choice("Line spacing", settings.$spacing, [("Tight", 0.88), ("Auto", 1), ("Loose", 1.16)])
            choice("Margins", settings.$margins, [("Narrow", 0.75), ("Auto", 1), ("Wide", 1.4)])
            choice("Columns", settings.$columns, [("Auto", .auto), ("One", .one), ("Two", .two)])
            row("Font") { Picker("Font", selection: settings.$font) { ForEach(TextSettings.fonts, id: \.self) { Text($0).font(.custom($0, size: 13)).tag($0) } }.labelsHidden().fixedSize() }
            Toggle("Justify text", isOn: settings.$justified)
            Toggle("Highlight new and learning words", isOn: settings.$highlights)
        }
    }

    private func row(_ name: String, @ViewBuilder _ control: () -> some View) -> some View { HStack { Text(name); Spacer(minLength: 12); control() } }

    private func choice<T: Hashable>(_ name: String, _ value: Binding<T>, _ options: [(String, T)]) -> some View {
        row(name) { Picker(name, selection: value) { ForEach(options, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        TabView {
            Tab("Reading", systemImage: "textformat.size") { TextStyleView().padding(24).frame(width: 380) }
            Tab("Dictionaries", systemImage: "character.book.closed") { DictionarySettings() }
            Tab("Speech", systemImage: "speaker.wave.2") { SpeechSettings() }
            Tab("Library", systemImage: "books.vertical") { LibrarySettings() }
        }
        .frame(width: 540)
    }
}

/// Which language the settings below are for. Only shown once there are books in several.
private struct LanguagePicker: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        if model.languages.count > 1 { Picker("Language", selection: $model.language) { ForEach(model.languages) { Text($0.name).tag($0) } }.fixedSize() }
    }
}

private struct DictionarySettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("explainIn") private var explainIn = Dictionaries.readsChinese ? "both" : "en"
    @AppStorage("translator") private var translator = Dictionaries.readsChinese ? "youdao" : "apple"
    @State private var problem: String?
    @State private var choosing = false
    @State private var adding = false
    private var dictionaries: Dictionaries { .shared }
    private var language: Language { model.language }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LanguagePicker()
            Text("Shown beside a word, in this order. Drag to rearrange.").foregroundStyle(.secondary)
            List {
                ForEach(dictionaries.all(for: language)) { s in
                    HStack(spacing: 10) {
                        Toggle(s.name, isOn: Binding(get: { dictionaries.isVisible(s, for: language) }, set: { dictionaries.setVisible(s, $0, for: language) }))
                        Spacer()
                        Text(s.note).font(.system(size: 12)).foregroundStyle(.secondary)
                        if case .web = s.kind { Button { dictionaries.remove(s) } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Remove").accessibilityLabel("Remove \(s.name)") }
                    }.padding(.vertical, 2)
                }.onMove { dictionaries.move(from: $0, to: $1, for: language) }
            }.frame(height: 220).clipShape(.rect(cornerRadius: 8)).overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary) }
            HStack {
                Button("Get More from Apple…") { dictionaries.openDictionaryApp() }
                    .help("Opens the Dictionary app. In its Settings, tick a dictionary such as Oxford and macOS downloads it for free. It then appears here.")
                Menu("Add") {
                    ForEach(WebDictionary.suggestions(for: language).filter { w in !dictionaries.web.contains { $0.address == w.address && $0.language == w.language } }) { w in Button(w.name) { dictionaries.add(w) } }
                    Divider()
                    Button("Other Website…") { adding = true }
                    Button("Dictionary File…") { choosing = true }
                }.fixedSize()
                Spacer()
                Button { dictionaries.reload() } label: { Image(systemName: "arrow.clockwise") }.help("Look for newly installed dictionaries").accessibilityLabel("Reload")
            }
            Text("“Get More from Apple” opens the Dictionary app. Tick the ones you want in its Settings; macOS downloads them for free, including Oxford’s. If you own another dictionary made for that app, such as Collins, add its .dictionary file here.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let problem { Text(problem).foregroundStyle(.red).font(.system(size: 12)) }
            Divider()
            if language == .english { Picker("Built-in dictionary explains in", selection: $explainIn) { Text("Chinese and English").tag("both"); Text("Chinese").tag("zh"); Text("English").tag("en") }.fixedSize() }
            if language == .english { Picker("Translate sentences with", selection: $translator) { Text("Youdao (Chinese, online)").tag("youdao"); Text("macOS (any language, on this Mac)").tag("apple") }.fixedSize() } else { Text("Sentences are translated by macOS, on this Mac.").foregroundStyle(.secondary) }
        }
        .padding(24)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.item, .bundle, .package, .folder]) { if case .success(let url) = $0 { do { try dictionaries.install(url); problem = nil } catch { problem = error.localizedDescription } } }
        .sheet(isPresented: $adding) { WebDictionaryEditor(language: language) }
        #if os(macOS)
        // Back from the Dictionary app, there may be new ones.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in dictionaries.reload() }
        #endif
    }
}

extension Dictionaries {
    func openDictionaryApp() {
        #if os(macOS)
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Dictionary.app"))
        #endif
    }
}

private struct WebDictionaryEditor: View {
    let language: Language
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var address = "https://"
    private var valid: Bool { !name.isEmpty && address.contains("%s") && WebDictionary(name: name, address: address).url(for: "a")?.scheme == "https" }
    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("Address", text: $address)
            Text("Look up a word on the website, copy the address, and put %s where the word is.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .formStyle(.grouped).frame(width: 460)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Add") { Dictionaries.shared.add(WebDictionary(name: name, address: address, language: language.code)); dismiss() }.disabled(!valid) }
        }
    }
}

private struct SpeechSettings: View {
    @Environment(AppModel.self) private var model
    @State private var voice = ""
    @AppStorage("speechRate") private var rate = 0.9
    @State private var voices: [AVSpeechSynthesisVoice] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LanguagePicker()
            Picker("Voice", selection: Binding(get: { voice }, set: { voice = $0; UserDefaults.standard.set($0, forKey: Voice.setting(for: model.language)) })) {
                Text("Automatic").tag("")
                ForEach(voices, id: \.identifier) { v in Text("\(v.name) (\(Locale(identifier: "en").localizedString(forIdentifier: v.language) ?? v.language))\(v.quality == .default ? "" : ", high quality")").tag(v.identifier) }
            }
            HStack { Text("Speed"); Slider(value: $rate, in: 0.6...1.3).frame(width: 220).accessibilityLabel("Speed") }
            Button("Play a Sample") { Speaker.shared.say(sample, language: model.language) }
            Text("More natural voices can be downloaded for free in System Settings, under Accessibility, Spoken Content.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading).onChange(of: model.language, initial: true) {
            voices = Voice.available(for: model.language)
            voice = UserDefaults.standard.string(forKey: Voice.setting(for: model.language)) ?? ""
        }
    }

    /// Something from a book in that language.
    private var sample: String {
        guard let store = model.store, let book = store.books.first(where: { $0.language.code == model.language.code }) else { return "Alice was beginning to get very tired of sitting by her sister on the bank." }
        let text = store.text(of: book.id, page: max(1, book.pageCount / 2))
        return Tokenizer.sentence(in: text, at: (text as NSString).length / 2, language: book.language)
    }
}

private struct LibrarySettings: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Words you know").font(.headline)
            text("Marks the most common English words as known, so only the less common ones are highlighted. Nothing you noted yourself changes.")
            Button("Set Vocabulary Level…") { model.choosingLevel = true }
            Divider().padding(.vertical, 4)
            Text("Import from Lute").font(.headline)
            text("Brings in books, your place in them, words, pictures and web dictionaries. You can repeat it: the newer version of each word is kept, and Lute’s own data is never changed.")
            Button("Import from Lute…") { model.importLute() }.disabled(!model.hasLute)
            Divider().padding(.vertical, 4)
            Text("Your library").font(.headline)
            text("Everything is stored on this Mac. A copy is kept for each of the last five days you used Luthier.")
            #if os(macOS)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.defaultFolder.appending(path: "library.db")]) }
            #endif
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func text(_ s: String) -> some View { Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// Asks roughly how many words someone knows, so the first book isn't one big highlight.
struct LevelView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var level = 3000
    private let levels = [(1000, "Beginner", "Simple everyday sentences"), (3000, "Intermediate", "Everyday conversation, easy books"), (6000, "Upper intermediate", "News, most novels with a dictionary"), (10000, "Advanced", "Novels with few unknown words"), (0, "Start from nothing", "Every word is new until you mark it")]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("How much English do you know?").font(.custom("Georgia", size: 23))
            Text("Common words up to your level are marked as known, and the rest are highlighted. You can change any word later.").foregroundStyle(theme.muted).padding(.top, 6).padding(.bottom, 14).fixedSize(horizontal: false, vertical: true)
            ForEach(levels, id: \.0) { n, name, about in
                Button { level = n } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: level == n ? "largecircle.fill.circle" : "circle").foregroundStyle(level == n ? theme.accent : theme.muted)
                        VStack(alignment: .leading, spacing: 2) { Text(name).fontWeight(.medium); Text(about).font(.system(size: 13)).foregroundStyle(theme.muted) }
                        Spacer()
                        if n > 0 { Text("\(n.formatted()) words").monospacedDigit().foregroundStyle(theme.muted) }
                    }.padding(.horizontal, 12).padding(.vertical, 9).background(level == n ? theme.fill : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(level == n ? .isSelected : [])
            }
            HStack {
                Spacer()
                Button("Not Now") { dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                Button("Done") { model.setLevel(level); dismiss() }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction)
            }.padding(.top, 16)
        }
        .font(.system(size: 14)).padding(24).frame(width: 460).background(theme.surface).foregroundStyle(theme.ink)
    }
}

struct ShortcutsView: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    private let keys = [("← →  Space", "Turn the page"), ("Tab  ⇧Tab", "Next or previous new word"), ("1 – 5", "Set how well you know the word"), ("K   I", "Known, ignored"), ("M", "Mark the rest of the page as known"),
                        ("T", "Translate the sentence"), ("H", "Highlight the sentence or selection"), ("B  or  ⌘D", "Bookmark"), ("S", "Read aloud, stop"), ("⌘F", "Search in the book"), ("⌘T", "Contents"), ("⌘+  ⌘−  ⌘0", "Text size"), ("Esc", "Close the word")]
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Keyboard Shortcuts").font(.custom("Georgia", size: 22)).padding(.bottom, 6)
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 9) { ForEach(keys, id: \.0) { k, about in GridRow { Text(k).fontWeight(.medium); Text(about).foregroundStyle(theme.muted) } } }
            HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction) }.padding(.top, 10)
        }.font(.system(size: 14)).padding(24).frame(width: 420).background(theme.surface).foregroundStyle(theme.ink)
    }
}
