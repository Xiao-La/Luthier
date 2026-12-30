import LuthierCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Pictures of a word from the web. Clicking one attaches it, so the word shows it from then on.
struct PicturesView: View {
    let lookup: Lookup
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var words = ""
    @State private var found: [Pictures.Result] = []
    @State private var note: String?
    @State private var searching = true
    @State private var saving: URL?
    @State private var saved: URL?
    @State private var asked: PictureSearch?
    @State private var meanings: [PictureSearch] = []
    @State private var choosing = false
    @State private var choosingPhoto = false
    @State private var photo: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Search pictures", text: $words).textFieldStyle(.plain).padding(.horizontal, 10).padding(.vertical, 6).background(theme.fill, in: .rect(cornerRadius: 8)).onSubmit { let w = words.trimmingCharacters(in: .whitespaces); if !w.isEmpty { asked = PictureSearch(label: "", words: [w]) } }
                Menu {
                    Button("Choose File…") { choosing = true }
                    #if os(macOS)
                    Button("Paste") { if let d = NSPasteboard.general.data(forType: .png) ?? NSPasteboard.general.data(forType: .tiff) { attach(d) } else { note = String(localized: "There is no picture on the clipboard.") } }
                    #else
                    Button("Choose Photo…") { choosingPhoto = true }
                    Button("Paste") { if let d = UIPasteboard.general.image?.pngData() { attach(d) } else { note = String(localized: "There is no picture on the clipboard.") } }
                    #endif
                } label: { Image(systemName: "ellipsis").frame(width: 24, height: 24).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }.font(.system(size: 13)).padding(10)
            if meanings.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(meanings, id: \.self) { m in
                            Button { asked = m } label: {
                                Text(m.label).font(.system(size: 12.5)).lineLimit(1).frame(maxWidth: 210).fixedSize(horizontal: true, vertical: false).padding(.horizontal, 10).padding(.vertical, Device.isTouch ? 6 : 4)
                                    .foregroundStyle(m == asked ? theme.onAccent : theme.ink).background(m == asked ? theme.accent : theme.fill, in: .capsule).contentShape(.capsule)
                            }.buttonStyle(.plain).accessibilityAddTraits(m == asked ? .isSelected : []).help("Pictures of this meaning")
                        }
                    }.padding(.horizontal, 10)
                }.padding(.bottom, 10)
            }
            ScrollView {
                if let note { Text(note).font(.system(size: 14)).foregroundStyle(theme.muted).padding(16).frame(maxWidth: .infinity, alignment: .leading) }
                if searching { ProgressView().controlSize(.small).padding(24).frame(maxWidth: .infinity) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                    ForEach(found) { r in
                        Button { Task { await attach(r) } } label: {
                            Color.clear.frame(height: 92).overlay {
                                AsyncImage(url: r.thumbnail) { $0.resizable().scaledToFill() } placeholder: { theme.fill }
                            }
                            .overlay { if saving == r.id { ProgressView().controlSize(.small).padding(8).background(.regularMaterial, in: .circle) } }
                            .overlay(alignment: .bottomTrailing) { if saved == r.id { Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(.white, .green).padding(6) } }
                            .clipShape(.rect(cornerRadius: 8)).contentShape(.rect)
                        }.buttonStyle(.plain).help(r.title).accessibilityLabel(r.title.isEmpty ? String(localized: "Picture") : r.title)
                    }
                }.padding(.horizontal, 10).padding(.bottom, 12)
            }
        }
        .onAppear {
            let english = lookup.language == .english ? BuiltInDictionary.shared : nil
            meanings = english?.pictureSearches(for: lookup.key, as: PartOfSpeech.of(lookup.text, in: lookup.sentence, at: lookup.offset)) ?? []
            words = english?.lookup(lookup.key).first?.word ?? lookup.text
            asked = meanings.first ?? PictureSearch(label: "", words: [lookup.text])
        }
        .task(id: asked) {
            guard let asked else { return }
            searching = true; note = nil; found = []
            // A few are chosen by the editors of Youdao for just this word.
            async let chosen = asked == meanings.first ? picked() : []
            do {
                let results = try await Pictures.search(asked.words, language: lookup.language)
                found = Pictures.mixed([await chosen + results])
                if found.isEmpty { note = String(localized: "No pictures found.") }
            } catch { if !Task.isCancelled { found = await chosen; if found.isEmpty { note = String(localized: "Picture search can’t be reached. Check the internet connection.") } } }
            if !Task.isCancelled { searching = false }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let d = try? Data(contentsOf: url) { attach(d) }
        }
        .photosPicker(isPresented: $choosingPhoto, selection: $photo, matching: .images)
        .onChange(of: photo) { if let photo { Task { if let d = try? await photo.loadTransferable(type: Data.self) { attach(d) } } } }
        .dropDestination(for: Data.self) { items, _ in items.first.map(attach) != nil }
    }

    private func picked() async -> [Pictures.Result] {
        guard lookup.language == .english, Dictionaries.shared.visible(for: .english).contains(where: { $0.kind == .youdao }) else { return [] }
        let pictures = (try? await Youdao.lookup(words.isEmpty ? lookup.word : words))??.pictures ?? []
        return pictures.map { .init(thumbnail: $0, full: $0, title: "") }
    }

    private func attach(_ r: Pictures.Result) async {
        saving = r.id; note = nil
        do {
            let data = try await Pictures.download(r)
            model.perform { try $0.setPicture(data, for: $0.draft(lookup.key, text: lookup.text, language: lookup.language)) }
            saved = r.id
        } catch { note = String(localized: "That picture couldn’t be downloaded. Try another one.") }
        saving = nil
    }

    private func attach(_ data: Data) {
        guard let small = Pictures.reduced(data) else { note = String(localized: "That isn’t a picture."); return }
        model.perform { try $0.setPicture(small, for: $0.draft(lookup.key, text: lookup.text, language: lookup.language)) }
    }
}
