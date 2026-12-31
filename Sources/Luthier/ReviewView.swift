import LuthierCore
import SwiftUI

/// A few sentences from what you read, each with a word to recall. Nothing is scored or scheduled.
struct ReviewView: View {
    @State private var left: [Recall]
    @State private var shown = false
    private let total: Int
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss

    init(recalls: [Recall]) { _left = State(initialValue: recalls); total = recalls.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: left.isEmpty ? "" : "\(total - left.count + 1) / \(total)").font(.system(size: 13)).monospacedDigit().foregroundStyle(theme.muted)
                Spacer()
                IconButton(name: "Close", icon: "xmark") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(.bottom, 12)
            if let r = left.first {
                // The buttons stay in one place, however long the sentence is.
                ScrollView { card(r) }.scrollBounceBehavior(.basedOnSize).id(r.id)
                buttons(r).padding(.top, 14)
            } else { Text("No words here yet.").foregroundStyle(theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .padding(24).foregroundStyle(theme.ink)
        #if os(macOS)
        .frame(width: 540, height: 400).background(theme.surface)
        #else
        .frame(idealHeight: 420).presentationSizing(.form.fitted(horizontal: false, vertical: true)).presentationDetents([.medium, .large]).presentationBackground(theme.surface)
        #endif
    }

    private func card(_ r: Recall) -> some View {
        let picture = model.store.flatMap { s in s.pictureKey(for: r.term).flatMap { s.picture(for: $0) } }.flatMap(PlatformImage.init(data:))
        return VStack(alignment: .leading, spacing: 18) {
            Text(sentence(r)).font(.custom("Georgia", size: 20)).lineSpacing(7).fixedSize(horizontal: false, vertical: true)
                .environment(\.layoutDirection, r.term.language.isRightToLeft ? .rightToLeft : .leftToRight)
            HStack(alignment: .top, spacing: 16) {
                if let picture { Image(platform: picture).resizable().scaledToFit().frame(maxWidth: 130, maxHeight: 100).clipShape(.rect(cornerRadius: 6)).accessibilityHidden(true) }
                Text(model.meaning(of: r.term, in: r.sentence)).font(.system(size: 15)).lineSpacing(4).foregroundStyle(theme.muted).lineLimit(5).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func buttons(_ r: Recall) -> some View {
        HStack(spacing: 10) {
            if shown {
                IconButton(name: "Read Aloud", icon: "speaker.wave.2") { Speaker.shared.say(r.sentence, language: r.term.language) }
                Button("Mark as Known") { known(r) }.buttonStyle(.plain).font(.system(size: 14)).foregroundStyle(theme.muted).lineLimit(2)
                Spacer()
                Button("Again") { shown = false; left.append(left.removeFirst()) }.buttonStyle(PillButton()).fixedSize()
                Button("Got It") { next() }.buttonStyle(PillButton(prominent: true)).fixedSize().keyboardShortcut(.defaultAction)
            } else {
                Spacer()
                Button("Show Word") { shown = true }.buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction)
            }
        }.frame(minHeight: 38)
    }

    /// The first letter tells the word from others that would fit as well.
    private func sentence(_ r: Recall) -> AttributedString {
        var out = AttributedString(), at = 0
        let s = r.sentence as NSString
        for gap in r.gaps {
            out += AttributedString(s.substring(with: NSRange(location: at, length: gap.location - at)))
            let word = s.substring(with: gap)
            var piece = AttributedString(shown ? word : (r.term.language.isUnspaced ? "" : word.prefix(1)) + "______")
            piece.foregroundColor = theme.accent
            if shown { piece.font = .custom("Georgia", size: 20).bold() }
            out += piece
            at = NSMaxRange(gap)
        }
        return out + AttributedString(s.substring(from: at))
    }

    private func next() {
        shown = false
        if left.count > 1 { left.removeFirst() } else { dismiss() }
    }

    private func known(_ r: Recall) {
        model.perform { store in var t = store.terms[r.term.key] ?? r.term; t.status = .known; try store.save(t) }
        next()
    }
}
