import LuthierCore
import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
typealias PlatformImage = UIImage
#endif

/// A section of a book set in columns of a fixed size. Highlights are drawn separately, so changing a word's status needs no new layout.
@MainActor final class PageLayout {
    let section: LuthierCore.Section
    let type: Typography
    let manager = NSLayoutManager()
    private let storage: NSTextStorage
    private(set) var columns: [NSTextContainer] = []
    let bodyFont: PlatformFont

    init(section: LuthierCore.Section, type: Typography, style: TextStyle, theme: Theme, image: (String) -> Data?) {
        self.section = section
        self.type = type
        bodyFont = Self.font(style.font, size: type.size)
        storage = NSTextStorage(attributedString: Self.attributed(section, type: type, style: style, theme: theme, image: image))
        storage.addLayoutManager(manager)
        manager.allowsNonContiguousLayout = false
        repeat {
            let c = NSTextContainer(size: CGSize(width: type.columnWidth, height: type.columnHeight))
            c.lineFragmentPadding = 0
            manager.addTextContainer(c)
            columns.append(c)
            manager.ensureLayout(for: c)
            keepLinesTogether(c)
            let laid = manager.glyphRange(for: c)
            if NSMaxRange(laid) >= manager.numberOfGlyphs || laid.length == 0 { break }
        } while true
    }

    /// Moves a line along when the last line of a paragraph would stand alone at the top of the next column.
    private func keepLinesTogether(_ c: NSTextContainer) {
        let end = NSMaxRange(manager.characterRange(forGlyphRange: manager.glyphRange(for: c), actualGlyphRange: nil)), text = section.text as NSString
        guard end > 0, end < text.length, text.character(at: end - 1) != 10 else { return }
        let paragraph = text.paragraphRange(for: NSRange(location: end, length: 0)), rest = NSMaxRange(paragraph) - end
        let line = (type.size * type.spacing).rounded(.up)
        let onLine = type.columnWidth / (type.size * (section.language.isWide ? 1 : 0.47))
        // Close enough to one line; three lines above keep the paragraph from being torn up instead.
        guard Double(rest) < onLine, Double(end - paragraph.location) > 3 * onLine else { return }
        c.size.height -= line
        manager.ensureLayout(for: c)
    }

    func characters(inColumn i: Int) -> NSRange {
        guard columns.indices.contains(i) else { return NSRange(location: section.length, length: 0) }
        return manager.characterRange(forGlyphRange: manager.glyphRange(for: columns[i]), actualGlyphRange: nil)
    }

    func column(at position: Int) -> Int {
        guard section.length > 0 else { return 0 }
        let glyph = manager.glyphIndexForCharacter(at: min(max(0, position), section.length - 1))
        guard let c = manager.textContainer(forGlyphAt: glyph, effectiveRange: nil) else { return 0 }
        return columns.firstIndex(of: c) ?? 0
    }

    /// Boxes around the letters of a range within one column, one for each line, without the space between lines.
    func boxes(for range: NSRange, inColumn i: Int) -> [CGRect] {
        guard columns.indices.contains(i) else { return [] }
        let glyphs = NSIntersectionRange(manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil), manager.glyphRange(for: columns[i]))
        guard glyphs.length > 0 else { return [] }
        var out: [CGRect] = []
        manager.enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
            let part = NSIntersectionRange(glyphs, lineGlyphs)
            guard part.length > 0 else { return }
            var r = self.manager.boundingRect(forGlyphRange: part, in: self.columns[i])
            if self.section.language.isRightToLeft {
                // For text from right to left that box also takes in the margin; add up the letters instead.
                let line = CTLineCreateWithAttributedString(self.storage.attributedSubstring(from: self.manager.characterRange(forGlyphRange: lineGlyphs, actualGlyphRange: nil)))
                let start = self.manager.characterIndexForGlyph(at: lineGlyphs.location), chars = self.manager.characterRange(forGlyphRange: part, actualGlyphRange: nil)
                let edge = self.type.columnWidth - CTLineGetTypographicBounds(line, nil, nil, nil)
                let a = CTLineGetOffsetForStringIndex(line, chars.location - start, nil), b = CTLineGetOffsetForStringIndex(line, NSMaxRange(chars) - start, nil)
                r.origin.x = min(a, b) + edge; r.size.width = abs(b - a)
            }
            let at = self.manager.characterIndexForGlyph(at: part.location)
            let font = self.storage.attribute(.font, at: at, effectiveRange: nil) as? PlatformFont ?? self.bodyFont
            let baseline = line.minY + self.manager.location(forGlyphAt: part.location).y
            out.append(CGRect(x: r.minX, y: baseline - font.ascender, width: r.width, height: font.ascender - font.descender + 1))
        }
        return out
    }

    /// The character under a point in a column, if there is one.
    func character(at p: CGPoint, inColumn i: Int, nearest: Bool = false) -> Int? {
        guard columns.indices.contains(i), section.length > 0 else { return nil }
        let glyph = manager.glyphIndex(for: p, in: columns[i])
        if !nearest, !manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: columns[i]).insetBy(dx: -1, dy: 0).contains(p) { return nil }
        return manager.characterIndexForGlyph(at: glyph)
    }

    // MARK: Text

    static func font(_ name: String, size: CGFloat, italic: Bool = false, bold: Bool = false) -> PlatformFont {
        let system = PlatformFont.systemFont(ofSize: size)
        var d = name == "New York" ? system.fontDescriptor.withDesign(.serif) ?? system.fontDescriptor
            : name == "San Francisco" ? system.fontDescriptor : (PlatformFont(name: name, size: size) ?? system).fontDescriptor
        #if os(macOS)
        var traits = NSFontDescriptor.SymbolicTraits()
        if italic { traits.insert(.italic) }
        if bold { traits.insert(.bold) }
        if !traits.isEmpty { d = d.withSymbolicTraits(traits) }
        return NSFont(descriptor: d, size: size) ?? system
        #else
        var traits = UIFontDescriptor.SymbolicTraits()
        if italic { traits.insert(.traitItalic) }
        if bold { traits.insert(.traitBold) }
        if !traits.isEmpty { d = d.withSymbolicTraits(traits) ?? d }
        return UIFont(descriptor: d, size: size)
        #endif
    }

    private static func attributed(_ section: LuthierCore.Section, type: Typography, style: TextStyle, theme: Theme, image: (String) -> Data?) -> NSAttributedString {
        let out = NSMutableAttributedString(string: section.text), s = section.text as NSString
        let size = type.size, font = font(style.font, size: size), ink = PlatformColor(theme.ink), muted = PlatformColor(theme.muted)
        var location = 0, afterChapterLine = false
        let lines = section.text.components(separatedBy: "\n")
        for (n, line) in lines.enumerated() {
            let length = (line as NSString).length, range = NSRange(location: location, length: min(length + 1, s.length - location))
            defer { location += length + 1 }
            guard range.length > 0 else { continue }
            let p = NSMutableParagraphStyle()
            if section.language.isRightToLeft { p.baseWritingDirection = .rightToLeft }
            var lineFont = font
            // "Chapter One" above a title is set small, whichever way the book marks it.
            let above = Headings.isMarked(line) && Headings.isChapterLine(String(line.dropFirst(2))) && n + 1 < lines.count && Headings.isMarked(lines[n + 1])
            let chapter = above || Headings.isChapterLine(line), title = !above && Headings.isMarked(line) || (afterChapterLine && Headings.isTitle(line))
            if title { lineFont = Self.font(style.font, size: size * 1.55) } else if chapter { lineFont = Self.font(style.font, size: size * 0.85) }
            let height = (lineFont.pointSize * (title ? 1.25 : type.spacing)).rounded(.up)
            p.minimumLineHeight = height
            if !line.contains("\u{FFFC}") { p.maximumLineHeight = height }
            p.paragraphSpacing = (size * type.spacing * (chapter ? 0.3 : title ? 1.1 : 0.62)).rounded()
            if chapter || title || line == "\u{FFFC}" { p.alignment = .center } else if style.justified { p.alignment = .justified; p.hyphenationFactor = 1 }
            out.addAttributes([.font: lineFont, .paragraphStyle: p, .foregroundColor: chapter ? muted : ink], range: range)
            // Chinese and Japanese draw many characters differently.
            out.addAttribute(.languageIdentifier, value: section.language.code == "lzh" ? "zh-Hant" : section.language.tag, range: range)
            if Headings.isMarked(line) {
                out.addAttributes([.font: PlatformFont.systemFont(ofSize: 0.01), .foregroundColor: PlatformColor.clear], range: NSRange(location: location, length: 2))
            }
            afterChapterLine = chapter
        }
        for span in section.spans where span.start + span.length <= s.length {
            let range = NSRange(location: span.start, length: span.length)
            if span.kind == .image {
                guard let data = span.name.flatMap(image), let picture = PlatformImage(data: data), picture.size.width > 0, picture.size.height > 0 else { continue }
                // Never larger than the page, nor blown up.
                let scale = min(1, type.columnWidth / picture.size.width, type.columnHeight * 0.86 / picture.size.height)
                let shown = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
                let a = NSTextAttachment()
                #if os(macOS)
                picture.size = shown
                a.attachmentCell = NSTextAttachmentCell(imageCell: picture)
                #else
                a.image = picture
                a.bounds = CGRect(origin: .zero, size: shown)
                #endif
                out.addAttribute(.attachment, value: a, range: range)
            } else {
                out.enumerateAttribute(.font, in: range) { value, r, _ in
                    guard let f = value as? PlatformFont, f.pointSize > 1 else { return }
                    let traits = f.fontDescriptor.symbolicTraits
                    #if os(macOS)
                    let italic = traits.contains(.italic), bold = traits.contains(.bold)
                    #else
                    let italic = traits.contains(.traitItalic), bold = traits.contains(.traitBold)
                    #endif
                    out.addAttribute(.font, value: Self.font(style.font, size: f.pointSize, italic: italic || span.kind == .italic, bold: bold || span.kind == .bold), range: r)
                }
            }
        }
        return out
    }
}

/// Keeps the current section and its layout, so redrawing for other reasons costs nothing.
@MainActor final class LayoutCache {
    private struct Key: Equatable { let section: LuthierCore.Section, type: Typography, style: TextStyle, theme: Theme }
    /// The section being read and the one last looked into, as a page dragged aside shows the next.
    private var sections: [LuthierCore.Section] = []
    /// Size of the page area at the last drawing.
    var size: CGSize?
    private var layouts: [(key: Key, value: PageLayout)] = []
    private var tokens: [(text: String, phrases: Int, value: [Token])] = []

    func section(_ store: Store, _ book: Book) -> LuthierCore.Section {
        if let s = sections.last(where: { $0.book == book.id && ($0.first...$0.last).contains(book.page) }) { return s }
        let s = store.section(of: book, page: book.page)
        sections = sections.suffix(1) + [s]
        return s
    }

    func layout(_ store: Store, _ section: LuthierCore.Section, type: Typography, style: TextStyle, theme: Theme) -> PageLayout {
        // Whether words are highlighted, and the reader's wishes already contained in `type`, don't change the layout.
        var plain = style
        plain.highlights = true; plain.preference = .init()
        let key = Key(section: section, type: type, style: plain, theme: theme)
        if let layout = layouts.last(where: { $0.key == key }) { return layout.value }
        let value = PageLayout(section: section, type: type, style: style, theme: theme) { store.image($0, in: section.book) }
        layouts = layouts.suffix(1) + [(key, value)]
        return value
    }

    func tokens(_ store: Store, _ section: LuthierCore.Section) -> [Token] {
        if let t = tokens.last(where: { $0.text == section.text && $0.phrases == store.phrasesVersion }) { return t.value }
        let value = store.tokens(in: section.text, language: section.language)
        tokens = tokens.suffix(1) + [(section.text, store.phrasesVersion, value)]
        return value
    }

    private var recalls: (text: String, version: Int, value: [Recall])?

    func recalls(_ store: Store, _ section: LuthierCore.Section) -> [Recall] {
        if let r = recalls, r.text == section.text, r.version == store.termsVersion { return r.value }
        let value = store.recalls(in: section, tokens: tokens(store, section))
        recalls = (section.text, store.termsVersion, value)
        return value
    }
}
