import SwiftUI

/// "42%", as the interface language writes it.
func percent(_ n: Int) -> String { (Double(n) / 100).formatted(.percent.precision(.fractionLength(0))) }

/// Words and sizes that differ between a Mac, an iPad and an iPhone.
@MainActor enum Device {
    #if os(macOS)
    static let name = "Mac", isTouch = false, system = "macOS"
    #else
    static let name = UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad", isTouch = true
    static let system = name == "iPhone" ? "iOS" : "iPadOS"
    #endif
    /// Where the system keeps its voices; it was renamed in version 26.
    static var spokenContent: String { if #available(macOS 26, iOS 26, *) { String(localized: "Read & Speak") } else { String(localized: "Spoken Content") } }
}

extension View {
    /// The bar above the page has the page's colour.
    func barBackground(_ color: Color) -> some View {
        #if os(macOS)
        toolbarBackground(color, for: .windowToolbar)
        #else
        toolbarBackground(color, for: .navigationBar)
        #endif
    }

    /// A popover of this size, or the whole sheet where popovers become sheets.
    @ViewBuilder func popoverSize(_ width: CGFloat, _ height: CGFloat? = nil) -> some View {
        #if os(macOS)
        frame(width: width, height: height)
        #else
        if let height {
            frame(idealWidth: width, maxWidth: .infinity, idealHeight: height, maxHeight: .infinity).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        } else {
            FittedSheet(content: self, width: width)
        }
        #endif
    }

    /// Sheets are as wide as they need on a Mac, and scroll on smaller screens.
    @ViewBuilder func sheetSize(_ width: CGFloat, background: Color) -> some View {
        #if os(macOS)
        frame(width: width).background(background)
        #else
        ScrollView { frame(maxWidth: 560).frame(maxWidth: .infinity) }.scrollBounceBehavior(.basedOnSize).background(background, ignoresSafeAreaEdges: .all).presentationSizing(.form.fitted(horizontal: false, vertical: true))
            // Also what shows beside the keyboard as it moves.
            .presentationBackground(background)
        #endif
    }

    /// Forms with a title bar, which a sheet on a Mac has by itself.
    @ViewBuilder func formSheet(_ title: LocalizedStringKey, width: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width)
        #else
        FormSheet(content: self, title: title)
        #endif
    }
}

/// A line to write in, in a form. On a Mac the field brings its own label.
struct FormField: View {
    let name: LocalizedStringKey
    @Binding var text: String
    init(_ name: LocalizedStringKey, text: Binding<String>) { self.name = name; _text = text }
    var body: some View {
        #if os(macOS)
        TextField(name, text: $text)
        #else
        LabeledContent(name) { TextField(name, text: $text).multilineTextAlignment(.trailing) }
        #endif
    }
}

#if !os(macOS)
/// A form on the colour of the page.
private struct FormSheet<Content: View>: View {
    let content: Content, title: LocalizedStringKey
    @Environment(\.theme) private var theme
    var body: some View {
        NavigationStack {
            content.scrollContentBackground(.hidden).background(theme.paper, ignoresSafeAreaEdges: .all)
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
        .foregroundStyle(theme.ink).tint(theme.accent).frame(idealHeight: 380)
        .presentationSizing(.form.fitted(horizontal: false, vertical: true)).presentationDetents([.medium, .large]).presentationBackground(theme.paper)
    }
}

/// A popover as high as what is in it, also where it becomes a sheet.
private struct FittedSheet<Content: View>: View {
    let content: Content, width: CGFloat
    @State private var height: CGFloat = 420
    var body: some View {
        let measured = content.fixedSize(horizontal: false, vertical: true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        Group {
            // On its side a phone is lower than the content.
            if Device.name == "iPhone" { ScrollView { measured.padding(.top, 14) }.scrollBounceBehavior(.basedOnSize) } else { measured }
        }
        .frame(idealWidth: width, maxWidth: .infinity).presentationDetents([.height(height + 14)]).presentationDragIndicator(.visible)
    }
}
#endif

extension View {
    /// Disabled, and also looking so in the bar of a sheet, where the theme's colour would hide it.
    func unavailable(_ on: Bool) -> some View { disabled(on).opacity(on && Device.isTouch ? 0.35 : 1) }
}

/// A box around a text field. All of it can be tapped to write, not just the line of text.
struct FieldBox<Content: View>: View {
    @ViewBuilder let content: (FocusState<Bool>.Binding) -> Content
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme
    var body: some View {
        content($focused).padding(.horizontal, 10).padding(.vertical, 8)
            .background { RoundedRectangle(cornerRadius: 8).fill(theme.fill).contentShape(.rect).onTapGesture { focused = true } }
    }
}
