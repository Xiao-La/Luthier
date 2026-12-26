import SwiftUI

/// Words and sizes that differ between a Mac, an iPad and an iPhone.
@MainActor enum Device {
    #if os(macOS)
    static let name = "Mac", isTouch = false, system = "macOS"
    #else
    static let name = UIDevice.current.userInterfaceIdiom == .phone ? "iPhone" : "iPad", isTouch = true
    static let system = name == "iPhone" ? "iOS" : "iPadOS"
    #endif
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
    func popoverSize(_ width: CGFloat, _ height: CGFloat? = nil) -> some View {
        #if os(macOS)
        frame(width: width, height: height)
        #else
        frame(idealWidth: width, maxWidth: .infinity, idealHeight: height, maxHeight: height == nil ? nil : .infinity).presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        #endif
    }

    /// Sheets are as wide as they need on a Mac, and scroll on smaller screens.
    @ViewBuilder func sheetSize(_ width: CGFloat, background: Color) -> some View {
        #if os(macOS)
        frame(width: width).background(background)
        #else
        ScrollView { frame(maxWidth: 560).frame(maxWidth: .infinity) }.scrollBounceBehavior(.basedOnSize).background(background, ignoresSafeAreaEdges: .all).presentationSizing(.form.fitted(horizontal: false, vertical: true))
        #endif
    }

    /// Forms with a title bar, which a sheet on a Mac has by itself.
    @ViewBuilder func formSheet(_ title: String, width: CGFloat) -> some View {
        #if os(macOS)
        frame(width: width)
        #else
        NavigationStack { navigationTitle(title).navigationBarTitleDisplayMode(.inline) }
        #endif
    }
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
