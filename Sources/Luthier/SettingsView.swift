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
                            Text(name.title).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }.buttonStyle(.plain).accessibilityLabel(name.title)
                }
            }
            Toggle("Switch between light and dark with the system", isOn: Binding(get: { themes.followsSystem }, set: { on in themes.prefersDark = themes.isDark; themes.followsSystem = on }))
            Divider()
            row("Text size") {
                HStack(spacing: 6) {
                    Button { TextSettings.changeSize(by: -1) } label: { Text("A").font(.custom("Georgia", size: 13)).frame(width: 30, height: 20) }.accessibilityLabel("Smaller")
                    Text(settings.size == 1 ? String(localized: "Auto") : settings.size.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().lineLimit(1).frame(width: 52)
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

    private func row(_ name: LocalizedStringKey, @ViewBuilder _ control: () -> some View) -> some View { HStack { Text(name); Spacer(minLength: 12); control() } }

    private func choice<T: Hashable>(_ name: LocalizedStringKey, _ value: Binding<T>, _ options: [(LocalizedStringKey, T)]) -> some View {
        row(name) { Picker(name, selection: value) { ForEach(options, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.segmented).labelsHidden().fixedSize() }
    }
}

#if os(macOS)
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        TabView {
            Tab("Reading", systemImage: "textformat.size") { TextStyleView().padding(24).frame(width: 380) }
            Tab("Dictionaries", systemImage: "character.book.closed") { DictionarySettings() }
            Tab("Speech", systemImage: "speaker.wave.2") { SpeechSettings() }
            Tab("Library", systemImage: "books.vertical") { ScrollView { LibrarySettings() }.frame(height: 660) }
        }
        .frame(width: 540)
    }
}
#else
struct SettingsView: View {
    @Environment(\.theme) private var theme
    @Environment(AppModel.self) private var model
    var body: some View {
        List {
            Section {
                link("Reading", "textformat.size") { scrolling { TextStyleView().padding(24) } }
                link("Dictionaries", "character.book.closed") { DictionarySettings() }
                link("Speech", "speaker.wave.2") { scrolling { SpeechSettings() } }
                link("Library", "books.vertical") { scrolling { LibrarySettings() } }
            }.listRowBackground(theme.surface)
            Section { Button("Keyboard Shortcuts") { model.showingShortcuts = true } } footer: { Text("For an iPad or iPhone with a keyboard.").foregroundStyle(theme.muted) }.listRowBackground(theme.surface)
            UpdateSettings()
        }
        .scrollContentBackground(.hidden).navigationTitle("Settings")
    }

    private func link(_ name: LocalizedStringKey, _ icon: String, @ViewBuilder _ page: @escaping () -> some View) -> some View {
        NavigationLink { page().frame(maxWidth: .infinity, maxHeight: .infinity).background(theme.paper, ignoresSafeAreaEdges: .all).barBackground(theme.paper).navigationTitle(name).navigationBarTitleDisplayMode(.inline) } label: { Label(name, systemImage: icon) }
    }
    private func scrolling(_ content: () -> some View) -> some View { let c = content(); return ScrollView { c.frame(maxWidth: 620).frame(maxWidth: .infinity) } }
}
#endif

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
    @AppStorage("explainIn") private var explainIn = "both"
    @AppStorage("translator") private var translator = Dictionaries.readsChinese ? "youdao" : "apple"
    @State private var problem: String?
    @State private var choosing = false
    @State private var adding = false
    private var dictionaries: Dictionaries { .shared }
    private var language: Language { model.language }

    var body: some View {
        content
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.item, .bundle, .package, .folder]) { if case .success(let url) = $0 { do { try dictionaries.install(url); problem = nil } catch { problem = error.localizedDescription } } }
        .sheet(isPresented: $adding) { WebDictionaryEditor(language: language) }
        #if os(macOS)
        // Back from the Dictionary app, there may be new ones.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in dictionaries.reload() }
        #endif
    }

    #if os(macOS)
    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 20) { LanguagePicker(); ReaderPicker() }
            Text("Shown beside a word, in this order. Drag to rearrange.").foregroundStyle(.secondary)
            List {
                ForEach(dictionaries.all(for: language)) { s in
                    HStack(spacing: 10) {
                        Toggle(s.name, isOn: Binding(get: { dictionaries.isVisible(s, for: language) }, set: { dictionaries.setVisible(s, $0, for: language) }))
                        Spacer()
                        Text(s.note).font(.system(size: 12)).foregroundStyle(.secondary)
                        if s.kind == .pack { PackControl(language: language) }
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
            if language == .english, Dictionaries.readsChinese { Picker("Built-in dictionary explains in", selection: $explainIn) { Text("Chinese and English").tag("both"); Text("Chinese").tag("zh"); Text("English").tag("en") }.fixedSize() }
            if language == .english, Dictionaries.readsChinese { Picker("Translate sentences with", selection: $translator) { Text("Youdao (Chinese, online)").tag("youdao"); Text("\(Device.system) (any language, on this \(Device.name))").tag("apple") }.fixedSize() } else { Text("Sentences are translated by \(Device.system), on this \(Device.name).").foregroundStyle(.secondary) }
        }
        .padding(24)
    }
    #else
    @Environment(\.theme) private var theme
    private var content: some View {
        List {
            Section {
                LanguagePicker()
                // In a row of its own making the choice is not shortened.
                HStack { Text("Explain words in"); Spacer(); ReaderPicker().labelsHidden().fixedSize() }
            }.listRowBackground(theme.surface)
            Section {
                ForEach(dictionaries.all(for: language)) { s in
                    Toggle(isOn: Binding(get: { dictionaries.isVisible(s, for: language) }, set: { dictionaries.setVisible(s, $0, for: language) })) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) { Text(s.name); Text(s.note).font(.system(size: 13)).foregroundStyle(theme.muted) }
                            Spacer(minLength: 8)
                            if s.kind == .pack { PackControl(language: language) }
                        }
                    }
                    .swipeActions { if case .web = s.kind { Button("Remove", role: .destructive) { dictionaries.remove(s) } } }
                }.onMove { dictionaries.move(from: $0, to: $1, for: language) }
            } footer: { Text("Shown beside a word, in this order. Hold and drag to rearrange.").foregroundStyle(theme.muted) }.listRowBackground(theme.surface)
            Section {
                Menu {
                    ForEach(WebDictionary.suggestions(for: language).filter { w in !dictionaries.web.contains { $0.address == w.address && $0.language == w.language } }) { w in Button(w.name) { dictionaries.add(w) } }
                    Divider()
                    Button("Other Website…") { adding = true }
                } label: {
                    // The whole row opens it, not only the words.
                    HStack { Text("Add a Website"); Spacer(); Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)) }.contentShape(.rect)
                }.accessibilityLabel("Add a Website")
                Button("Add a Dictionary File…") { choosing = true }
                if let problem { Text(problem).foregroundStyle(theme.danger).font(.system(size: 13)) }
            } footer: { Text("“Apple” shows the dictionaries chosen in the Settings app, under General, Dictionary, where more can be downloaded for free. If you own one made for the Mac’s Dictionary app, such as Collins, put its .dictionary folder in Files and add it here.").foregroundStyle(theme.muted) }.listRowBackground(theme.surface)
            Section {
                if language == .english, Dictionaries.readsChinese { Picker("Built-in explains in", selection: $explainIn) { Text("Chinese and English").tag("both"); Text("Chinese").tag("zh"); Text("English").tag("en") } }
                if language == .english, Dictionaries.readsChinese { Picker("Translate sentences with", selection: $translator) { Text("Youdao (Chinese, online)").tag("youdao"); Text("\(Device.system) (offline)").tag("apple") } }
            } footer: { if language != .english || !Dictionaries.readsChinese { Text("Sentences are translated by \(Device.system), on this \(Device.name).").foregroundStyle(theme.muted) } }.listRowBackground(theme.surface)
        }.scrollContentBackground(.hidden)
    }
    #endif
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
    @Environment(\.theme) private var theme
    @State private var name = ""
    @State private var address = "https://"
    private var valid: Bool { !name.isEmpty && address.contains("%s") && WebDictionary(name: name, address: address).url(for: "a")?.scheme == "https" }
    var body: some View {
        Form {
            Section {
                FormField("Name", text: $name)
                FormField("Address", text: $address)
                Text("Look up a word on the website, copy the address, and put %s where the word is.").font(.system(size: 12)).foregroundStyle(.secondary)
            }.listRowBackground(Device.isTouch ? theme.surface : nil)
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Add") { Dictionaries.shared.add(WebDictionary(name: name, address: address, language: language.code)); dismiss() }.unavailable(!valid) }
        }
        #if !os(macOS)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        #endif
        .formSheet("Add Website", width: 460)
    }
}

private struct SpeechSettings: View {
    @Environment(AppModel.self) private var model
    @State private var voice = ""
    @AppStorage("speechRate") private var rate = 0.9
    @State private var voices: [AVSpeechSynthesisVoice] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.languages.count > 1 { HStack { Text("Language"); LanguagePicker().labelsHidden() } }
            HStack { Text("Voice"); Picker("Voice", selection: Binding(get: { voice }, set: { voice = $0; UserDefaults.standard.set($0, forKey: Voice.setting(for: model.language)) })) {
                Text("Automatic").tag("")
                ForEach(voices, id: \.identifier) { v in Text(name(of: v)).tag(v.identifier) }
            }.labelsHidden() }
            HStack { Text("Speed"); Slider(value: $rate, in: 0.6...1.3).frame(maxWidth: 220).accessibilityLabel("Speed") }
            Button("Play a Sample") { Speaker.shared.say(sample, language: model.language) }.pillOnTouch()
            Text(Device.isTouch ? "More natural voices can be downloaded for free in Settings, under Accessibility, \(Device.spokenContent)." : "More natural voices can be downloaded for free in System Settings, under Accessibility, \(Device.spokenContent).").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading).onChange(of: model.language, initial: true) {
            voices = Voice.available(for: model.language)
            voice = UserDefaults.standard.string(forKey: Voice.setting(for: model.language)) ?? ""
        }
    }

    private func name(of v: AVSpeechSynthesisVoice) -> String {
        let language = Locale.interface.localizedString(forIdentifier: v.language) ?? v.language
        return v.quality == .default ? "\(v.name) (\(language))" : String(localized: "\(v.name) (\(language)), high quality")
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
            text("Marks easy words as known, so only the harder ones are highlighted. Nothing you noted yourself changes.")
            if model.languages.count > 1 { LanguagePicker() }
            Button("Set Vocabulary Level…") { model.settingUp = model.language }.pillOnTouch()
            Divider().padding(.vertical, 4)
            #if os(macOS)
            if model.hasLute {
                Text("Import from Lute").font(.headline)
                text("Brings in books, your place in them, words, pictures and web dictionaries. You can repeat it: the newer version of each word is kept, and Lute’s own data is never changed.")
                Button("Import from Lute…") { model.importLute() }
                Divider().padding(.vertical, 4)
            }
            #endif
            SyncSettings()
            Divider().padding(.vertical, 4)
            Text("Export to Lute").font(.headline)
            text("Makes a ZIP file with your words and the text of your books. In Lute, add the language, read the words in with Import Terms, and create a book from each text file. Lute can’t read in pictures or your place in a book.")
            Button("Export to Lute…") { model.exportToLute() }.pillOnTouch().disabled(!model.hasLibrary)
            Divider().padding(.vertical, 4)
            Text("Your library").font(.headline)
            text("Everything is stored on this \(Device.name). A copy is kept for each of the last five days you used Luthier.")
            #if os(macOS)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Store.defaultFolder.appending(path: "library.db")]) }
            Divider().padding(.vertical, 4)
            UpdateSettings()
            #endif
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }
    private func text(_ s: LocalizedStringKey) -> some View { Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

/// Which language words are explained in.
struct ReaderPicker: View {
    var title: LocalizedStringKey = "Explain words in"
    @AppStorage(Dictionaries.readerSetting) private var reader = ""
    var body: some View {
        let automatic = Dictionaries.reader(of: .english)
        Picker(title, selection: $reader) {
            Text(reader.isEmpty ? "Automatic (\((Dictionaries.known.first ?? automatic).plainName))" : "Automatic").tag("")
            Divider()
            ForEach(DictionaryPack.readers) { Text($0.plainTitle).tag($0.tag) }
        }
        #if os(macOS)
        .fixedSize()
        #endif
    }
}

/// Fetches or removes the dictionary of a language.
private struct PackControl: View {
    let language: Language
    private var dictionaries: Dictionaries { .shared }
    var body: some View {
        if let p = dictionaries.pack(for: language) {
            if let part = dictionaries.fetching[p.id] { ProgressView(value: part).frame(width: 60) }
            else if dictionaries.packs[p.id] == nil { Button(dictionaries.problems[p.id] == nil ? "Download" : "Try Again") { dictionaries.fetch(p) }.buttonStyle(PillButton(small: true)) }
            else { Button { dictionaries.delete(p) } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(.secondary).help("Remove the download").accessibilityLabel("Remove the download") }
        }
    }
}

/// Once for every language someone starts to read in: what to explain words in, and roughly how much they know, so the first book isn't one big highlight.
struct SetupView: View {
    let language: Language
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Dictionaries.readerSetting) private var reader = ""
    @State private var level = -1.0
    private var dictionaries: Dictionaries { .shared }
    private func words(_ n: Int) -> String { String(localized: "\(n) words") }
    private var levels: [(value: Double, name: LocalizedStringKey, about: LocalizedStringKey, count: String)] {
        language == .english
            ? [(1000, "Beginner", "Simple everyday sentences", words(1000)), (3000, "Intermediate", "Everyday conversation, easy books", words(3000)), (6000, "Upper intermediate", "News, most novels with a dictionary", words(6000)), (10000, "Advanced", "Novels with few unknown words", words(10000)), (0, "Start from nothing", "Every word is new until you mark it", "")]
            : [(1, "Beginner", "Simple everyday sentences", "A1"), (1.7, "Elementary", "Everyday conversation", "A2"), (2.4, "Intermediate", "Easy books", "B1"), (3.2, "Advanced", "Most novels with a dictionary", "B2"), (0, "Start from nothing", "Every word is new until you mark it", "")]
    }

    var body: some View {
        let pack = dictionaries.pack(for: language), missing = pack.flatMap { dictionaries.packs[$0.id] == nil ? $0 : nil }
            VStack(alignment: .leading, spacing: 0) {
                Text("Reading in \(language.plainName)").font(.custom("Georgia", size: 23))
                VStack(alignment: .leading, spacing: 4) {
                    HStack { if Device.isTouch { Text("Explain words in"); Spacer() }; ReaderPicker() }
                    Text(missing.map { "The \($0.name) dictionary is downloaded once, \($0.megabytes), and then works offline." } ?? (pack == nil && language != .english ? "Wiktionary explains words in English, online." : "The dictionary is on this \(Device.name) and works offline.") as LocalizedStringKey)
                        .font(.system(size: 13)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 12)
                if language == .english || pack != nil {
                    Text("How much \(language.plainName) do you know?").font(.custom("Georgia", size: 18)).padding(.top, 20)
                    Text("Easy words up to your level are marked as known, and the rest are highlighted. You can change any word later.").font(.system(size: 13)).foregroundStyle(theme.muted).padding(.top, 4).padding(.bottom, 8).fixedSize(horizontal: false, vertical: true)
                    ForEach(levels, id: \.value) { l in
                        let on = chosen == l.value
                        Button { level = l.value } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? theme.accent : theme.muted)
                                VStack(alignment: .leading, spacing: 2) { Text(l.name).fontWeight(.medium); Text(l.about).font(.system(size: 13)).foregroundStyle(theme.muted).fixedSize(horizontal: false, vertical: true) }.layoutPriority(1)
                                Spacer()
                                Text(l.count).monospacedDigit().fixedSize().foregroundStyle(theme.muted)
                            }.padding(.horizontal, 12).padding(.vertical, 8).background(on ? theme.fill : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                HStack {
                    Spacer()
                    Button("Not Now") { dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                    Button(missing == nil ? "Done" : "Download") { if let missing { dictionaries.fetch(missing) }; model.setLevel(chosen, for: language); dismiss() }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction)
                }.padding(.top, 16)
            }.padding(24)
        .font(.system(size: 14)).foregroundStyle(theme.ink).sheetSize(460, background: theme.surface)
    }

    private var chosen: Double { level >= 0 ? level : levels[1].value }
}

struct ShortcutsView: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    private let keys: [(String, LocalizedStringKey)] = [(String(localized: "← →  Space"), "Turn the page"), ("Tab  ⇧Tab", "Next or previous new word"), ("1 – 5", "Set how well you know the word"), ("K   I", "Known, ignored"), ("M", "Mark the rest of the page as known"),
                        ("T", "Translate the sentence"), ("H", "Highlight the sentence or selection"), (String(localized: "B  or  ⌘D"), "Bookmark"), ("S", "Read aloud, stop"), ("⌘F", "Search in the book"), ("⌘T", "Contents"), ("⌘+  ⌘−  ⌘0", "Text size"), ("Esc", "Close the word")]
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Keyboard Shortcuts").font(.custom("Georgia", size: 22)).padding(.bottom, 6)
            Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 9) { ForEach(keys, id: \.0) { k, about in GridRow { Text(k).fontWeight(.medium); Text(about).foregroundStyle(theme.muted) } } }
            HStack { Spacer(); Button("Done") { dismiss() }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction) }.padding(.top, 10)
        }.font(.system(size: 14)).padding(24).foregroundStyle(theme.ink).sheetSize(420, background: theme.surface)
    }
}
