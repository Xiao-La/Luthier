import LuthierCore
import SwiftUI

/// The open page or pair of pages. Clicking a word or dragging over several reports them.
struct PageCanvas {
    struct Hit: Equatable { let range: NSRange, rect: CGRect }
    enum Key { case next, previous, escape, status(Status), translate, bookmark, highlight, nextWord(Bool), markRest, speak, copy }
    enum Edge { case left, right }

    let layout: PageLayout
    /// Index of the left column.
    let first: Int
    /// Words of the visible text.
    let tokens: [Token]
    let colors: [(range: NSRange, color: Color)]
    let marks: [NSRange]
    let selected: NSRange?
    let spoken: NSRange?
    let theme: Theme
    var onHit: (Hit?, Edge?) -> Void
    var onHover: (Hit?) -> Void
    var onKey: (Key) -> Void
}

extension PageLayout {
    /// Where a range is on the visible page.
    func rect(for range: NSRange, first: Int) -> CGRect {
        for i in 0..<type.columns {
            let boxes = boxes(for: range, inColumn: first + i)
            if let box = boxes.first { return boxes.dropFirst().reduce(box) { $0.union($1) }.offsetBy(dx: type.x(ofColumn: i), dy: type.top) }
        }
        return .zero
    }
}

#if os(macOS)
extension PageCanvas: NSViewRepresentable {
    func makeNSView(context: Context) -> PageView { PageView() }
    func updateNSView(_ view: PageView, context: Context) {
        view.page = self
        view.needsDisplay = true
    }
}

final class PageView: NSView {
    var page: PageCanvas!
    private var anchor: Int?
    private var dragged: NSRange? { didSet { needsDisplay = true } }
    private var swipe = 0.0, turned = false, lastTick = 0.0
    private var hovered: NSRange?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Keys work without clicking the page first.
        DispatchQueue.main.async { [weak self] in if let self { window?.makeFirstResponder(self) } }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let layout = page.layout, type = layout.type
        for i in 0..<type.columns {
            let column = page.first + i
            guard layout.columns.indices.contains(column) else { continue }
            let origin = CGPoint(x: type.x(ofColumn: i), y: type.top)
            func fill(_ range: NSRange, _ color: Color) {
                PlatformColor(color).setFill()
                for r in layout.boxes(for: range, inColumn: column) { NSBezierPath(roundedRect: r.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: 0), xRadius: 3, yRadius: 3).fill() }
            }
            func underline(_ range: NSRange, _ color: Color, _ width: CGFloat) {
                PlatformColor(color).setFill()
                for r in layout.boxes(for: range, inColumn: column) { NSBezierPath(roundedRect: CGRect(x: r.minX + origin.x, y: r.maxY + origin.y - 1, width: r.width, height: width), xRadius: width / 2, yRadius: width / 2).fill() }
            }
            for c in page.colors { fill(c.range, c.color) }
            if let spoken = page.spoken { fill(spoken, page.theme.ink.opacity(0.16)) }
            if let dragged { fill(dragged, page.theme.ink.opacity(0.18)) }
            if let selected = page.selected { underline(selected, page.theme.ink, 2) }
            for m in page.marks { underline(m, page.theme.marker, 2.5) }
            let glyphs = layout.manager.glyphRange(for: layout.columns[column])
            layout.manager.drawGlyphs(forGlyphRange: glyphs, at: origin)
        }
    }

    // MARK: Mouse

    private func column(at p: CGPoint) -> Int { page.layout.type.columns == 2 && p.x > page.layout.type.x(ofColumn: 1) - page.layout.type.gap / 2 ? 1 : 0 }

    private func character(at p: CGPoint, nearest: Bool = false) -> Int? {
        let i = column(at: p), type = page.layout.type
        return page.layout.character(at: CGPoint(x: p.x - type.x(ofColumn: i), y: p.y - type.top), inColumn: page.first + i, nearest: nearest)
    }

    private func token(at p: CGPoint) -> Token? { character(at: p).flatMap { i in page.tokens.first { NSLocationInRange(i, $0.range) } } }
    private func hit(_ range: NSRange) -> PageCanvas.Hit { .init(range: range, rect: page.layout.rect(for: range, first: page.first)) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        anchor = character(at: p, nearest: true)
        hover(nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor, let now = character(at: convert(event.locationInWindow, from: nil), nearest: true), abs(now - anchor) > 1 || dragged != nil else { return }
        let from = min(anchor, now), to = max(anchor, now)
        let touched = page.tokens.filter { NSMaxRange($0.range) > from && $0.range.location <= to }
        dragged = touched.first.map { NSRange(location: $0.range.location, length: NSMaxRange(touched.last!.range) - $0.range.location) }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let d = dragged { dragged = nil; page.onHit(hit(d), nil) } else if let t = token(at: p) { page.onHit(hit(t.range), nil) } else {
            let type = page.layout.type
            page.onHit(nil, p.x < type.left - 8 ? .left : p.x > bounds.width - type.left + 8 ? .right : nil)
        }
        anchor = nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { hover(token(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    private func hover(_ t: Token?) {
        guard t?.range != hovered else { return }
        hovered = t?.range
        (t == nil ? NSCursor.arrow : .pointingHand).set()
        page.onHover(t.map { hit($0.range) })
    }

    /// One swipe on a trackpad, or one notch of a wheel, turns one page.
    override func scrollWheel(with event: NSEvent) {
        let move = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        if event.phase.isEmpty && event.momentumPhase.isEmpty {
            guard abs(move) > 0, event.timestamp - lastTick > 0.25 else { return }
            lastTick = event.timestamp
            return page.onKey(move < 0 ? .next : .previous)
        }
        if event.phase == .began { swipe = 0; turned = false }
        guard event.momentumPhase.isEmpty, !turned else { return }
        swipe += move
        if abs(swipe) > 45 { turned = true; page.onKey(swipe < 0 ? .next : .previous) }
    }

    // MARK: Keys

    @objc func copy(_ sender: Any?) { page.onKey(.copy) }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return super.keyDown(with: event) }
        let shift = event.modifierFlags.contains(.shift), back = page.layout.section.language.isRightToLeft
        switch event.specialKey {
        case .rightArrow: return page.onKey(back ? .previous : .next)
        case .leftArrow: return page.onKey(back ? .next : .previous)
        case .pageDown, .downArrow: return page.onKey(.next)
        case .pageUp, .upArrow: return page.onKey(.previous)
        case .tab: return page.onKey(.nextWord(true))
        case .backTab: return page.onKey(.nextWord(false))
        default: break
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case " ": page.onKey(shift ? .previous : .next)
        case "\u{1B}": page.onKey(.escape)
        case let c? where "12345".contains(c) && c.count == 1: page.onKey(.status(Status(rawValue: Int(c)!)!))
        case "k": page.onKey(.status(.known))
        case "i": page.onKey(.status(.ignored))
        case "t": page.onKey(.translate)
        case "b": page.onKey(.bookmark)
        case "h": page.onKey(.highlight)
        case "m": page.onKey(.markRest)
        case "s": page.onKey(.speak)
        default: super.keyDown(with: event)
        }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { "Page" }
    override func accessibilityValue() -> Any? {
        let from = page.layout.characters(inColumn: page.first), to = page.layout.characters(inColumn: min(page.first + page.layout.type.columns, page.layout.columns.count) - 1)
        return (page.layout.section.text as NSString).substring(with: NSUnionRange(from, to)).replacingOccurrences(of: "# ", with: "")
    }
}
#endif
