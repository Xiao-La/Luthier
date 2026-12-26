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

/// What the page looks like and what is where on it, the same on every device.
@MainActor extension PageCanvas {
    func draw(dragged: NSRange?) {
        let type = layout.type
        func box(_ r: CGRect, _ radius: CGFloat) {
            #if os(macOS)
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
            #else
            UIBezierPath(roundedRect: r, cornerRadius: radius).fill()
            #endif
        }
        for i in 0..<type.columns {
            let column = first + i
            guard layout.columns.indices.contains(column) else { continue }
            let origin = CGPoint(x: type.x(ofColumn: i), y: type.top)
            func fill(_ range: NSRange, _ color: Color) {
                PlatformColor(color).setFill()
                for r in layout.boxes(for: range, inColumn: column) { box(r.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: 0), 3) }
            }
            func underline(_ range: NSRange, _ color: Color, _ width: CGFloat) {
                PlatformColor(color).setFill()
                for r in layout.boxes(for: range, inColumn: column) { box(CGRect(x: r.minX + origin.x, y: r.maxY + origin.y - 1, width: r.width, height: width), width / 2) }
            }
            for c in colors { fill(c.range, c.color) }
            if let spoken { fill(spoken, theme.ink.opacity(0.16)) }
            if let dragged { fill(dragged, theme.ink.opacity(0.18)) }
            if let selected { underline(selected, theme.ink, 2) }
            for m in marks { underline(m, theme.marker, 2.5) }
            layout.manager.drawGlyphs(forGlyphRange: layout.manager.glyphRange(for: layout.columns[column]), at: origin)
        }
    }

    func character(at p: CGPoint, nearest: Bool = false) -> Int? {
        let type = layout.type, i = type.columns == 2 && p.x > type.x(ofColumn: 1) - type.gap / 2 ? 1 : 0
        return layout.character(at: CGPoint(x: p.x - type.x(ofColumn: i), y: p.y - type.top), inColumn: first + i, nearest: nearest)
    }
    func token(at p: CGPoint) -> Token? { character(at: p).flatMap { i in tokens.first { NSLocationInRange(i, $0.range) } } }
    func hit(_ range: NSRange) -> Hit { .init(range: range, rect: layout.rect(for: range, first: first)) }
    /// Whole words between two places.
    func words(from a: Int, to b: Int) -> NSRange? {
        let from = min(a, b), to = max(a, b), touched = tokens.filter { NSMaxRange($0.range) > from && $0.range.location <= to }
        return touched.first.map { NSRange(location: $0.range.location, length: NSMaxRange(touched.last!.range) - $0.range.location) }
    }
    var visibleText: String {
        let from = layout.characters(inColumn: first), to = layout.characters(inColumn: min(first + layout.type.columns, layout.columns.count) - 1)
        return (layout.section.text as NSString).substring(with: NSUnionRange(from, to)).replacingOccurrences(of: "# ", with: "")
    }

    static func key(for text: String, shift: Bool) -> Key? {
        switch text.lowercased() {
        case " ": shift ? .previous : .next
        case "\u{1B}": .escape
        case let c where "12345".contains(c) && c.count == 1: .status(Status(rawValue: Int(c)!)!)
        case "k": .status(.known)
        case "i": .status(.ignored)
        case "t": .translate
        case "b": .bookmark
        case "h": .highlight
        case "m": .markRest
        case "s": .speak
        default: nil
        }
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

    override func draw(_ dirtyRect: NSRect) { page.draw(dragged: dragged) }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        anchor = page.character(at: p, nearest: true)
        hover(nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor, let now = page.character(at: convert(event.locationInWindow, from: nil), nearest: true), abs(now - anchor) > 1 || dragged != nil else { return }
        dragged = page.words(from: anchor, to: now)
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let d = dragged { dragged = nil; page.onHit(page.hit(d), nil) } else if let t = page.token(at: p) { page.onHit(page.hit(t.range), nil) } else {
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
    override func mouseMoved(with event: NSEvent) { hover(page.token(at: convert(event.locationInWindow, from: nil))) }
    override func mouseExited(with event: NSEvent) { hover(nil) }
    private func hover(_ t: Token?) {
        guard t?.range != hovered else { return }
        hovered = t?.range
        (t == nil ? NSCursor.arrow : .pointingHand).set()
        page.onHover(t.map { page.hit($0.range) })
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
        if let key = PageCanvas.key(for: event.charactersIgnoringModifiers ?? "", shift: shift) { page.onKey(key) } else { super.keyDown(with: event) }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { "Page" }
    override func accessibilityValue() -> Any? { page.visibleText }
}
#else
extension PageCanvas: UIViewRepresentable {
    func makeUIView(context: Context) -> PageView { PageView() }
    func updateUIView(_ view: PageView, context: Context) { view.show(self) }
}

/// Tap a word, or hold and drag over several. Swiping, or tapping beside the text, turns the page.
final class PageView: UIView {
    private(set) var page: PageCanvas!
    private var anchor: Int?
    private var dragged: NSRange? { didSet { if dragged != oldValue { setNeedsDisplay() } } }
    private var turned = false, hovered: NSRange?
    /// Which way the page was turned, until the next one is shown.
    private var turning: CATransitionSubtype?

    init() {
        super.init(frame: .zero)
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = "Page"
        accessibilityTraits = [.staticText, .causesPageTurn]
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:)))
        hold.minimumPressDuration = 0.3
        let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
        pan.allowedScrollTypesMask = .all
        pan.maximumNumberOfTouches = 1
        [hold, pan, UITapGestureRecognizer(target: self, action: #selector(tap(_:))), UIHoverGestureRecognizer(target: self, action: #selector(hover(_:)))].forEach(addGestureRecognizer)
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ new: PageCanvas) {
        let moved = page.map { $0.layout !== new.layout || $0.first != new.first } ?? false
        page = new
        if moved, let turning {
            let t = CATransition()
            t.type = UIAccessibility.isReduceMotionEnabled ? .fade : .push
            t.subtype = turning; t.duration = 0.28; t.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(t, forKey: "turn")
        }
        if moved { turning = nil }
        accessibilityValue = page.visibleText
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) { page?.draw(dragged: dragged) }

    private func turn(_ forward: Bool) {
        turning = forward != page.layout.section.language.isRightToLeft ? .fromRight : .fromLeft
        page.onKey(forward ? .next : .previous)
        // At either end of the book nothing moves.
        DispatchQueue.main.async { [weak self] in self?.turning = nil }
    }

    // MARK: Fingers

    /// The word touched, or one so close that it was meant.
    private func touched(_ p: CGPoint) -> Token? {
        for (x, y) in [(0, 0), (0, 7), (0, -7), (8, 0), (-8, 0)] { if let t = page.token(at: CGPoint(x: p.x + CGFloat(x), y: p.y + CGFloat(y))) { return t } }
        return nil
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        becomeFirstResponder()
        let p = g.location(in: self)
        if let t = touched(p) { return page.onHit(page.hit(t.range), nil) }
        let edge: PageCanvas.Edge? = p.x < bounds.width * 0.25 ? .left : p.x > bounds.width * 0.75 ? .right : nil
        // With a word open the tap only closes it.
        if let edge, page.selected == nil { turn((edge == .left) == page.layout.section.language.isRightToLeft) } else { page.onHit(nil, nil) }
    }

    @objc private func hold(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            anchor = touched(p)?.range.location
            guard let anchor else { return }
            UISelectionFeedbackGenerator().selectionChanged()
            dragged = page.words(from: anchor, to: anchor)
        case .changed:
            if let anchor, let now = page.character(at: p, nearest: true) { dragged = page.words(from: anchor, to: now) ?? dragged }
        case .ended:
            if let dragged { page.onHit(page.hit(dragged), nil) }
            fallthrough
        default: anchor = nil; dragged = nil
        }
    }

    /// One swipe, on the screen or a trackpad, turns one page.
    @objc private func pan(_ g: UIPanGestureRecognizer) {
        if g.state == .began { turned = false }
        guard g.state == .changed, !turned else { return }
        let t = g.translation(in: self)
        // A trackpad or wheel may also scroll down to go on.
        let scrolling = g.numberOfTouches == 0, move = scrolling && abs(t.y) > abs(t.x) ? t.y : t.x
        guard abs(move) > 36, scrolling || abs(t.x) > abs(t.y) else { return }
        turned = true
        let back = page.layout.section.language.isRightToLeft && move == t.x
        turn((move < 0) != back)
    }

    @objc private func hover(_ g: UIHoverGestureRecognizer) {
        let t = g.state == .ended || g.state == .cancelled ? nil : page.token(at: g.location(in: self))
        guard t?.range != hovered else { return }
        hovered = t?.range
        page.onHover(t.map { page.hit($0.range) })
    }

    // MARK: Keyboard

    override var canBecomeFirstResponder: Bool { true }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        DispatchQueue.main.async { [weak self] in if self?.window != nil { self?.becomeFirstResponder() } }
    }
    override var keyCommands: [UIKeyCommand]? {
        func command(_ input: String, _ flags: UIKeyModifierFlags = []) -> UIKeyCommand {
            let c = UIKeyCommand(input: input, modifierFlags: flags, action: #selector(press(_:)))
            c.wantsPriorityOverSystemBehavior = true
            return c
        }
        return [UIKeyCommand.inputRightArrow, UIKeyCommand.inputLeftArrow, UIKeyCommand.inputDownArrow, UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageDown, UIKeyCommand.inputPageUp, UIKeyCommand.inputEscape, "\t", " "].map { command($0) }
            + [command("\t", .shift), command(" ", .shift)] + "12345kitbhms".map { command(String($0)) }
    }
    @objc private func press(_ c: UIKeyCommand) {
        let back = page.layout.section.language.isRightToLeft, shift = c.modifierFlags.contains(.shift)
        switch c.input {
        case UIKeyCommand.inputRightArrow: turn(!back)
        case UIKeyCommand.inputLeftArrow: turn(back)
        case UIKeyCommand.inputDownArrow, UIKeyCommand.inputPageDown: turn(true)
        case UIKeyCommand.inputUpArrow, UIKeyCommand.inputPageUp: turn(false)
        case " ": turn(!shift)
        case "\t": page.onKey(.nextWord(!shift))
        case UIKeyCommand.inputEscape: page.onKey(.escape)
        default: if let key = PageCanvas.key(for: c.input ?? "", shift: shift) { page.onKey(key) }
        }
    }
    override func copy(_ sender: Any?) { page.onKey(.copy) }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { action == #selector(copy(_:)) ? page?.selected != nil : super.canPerformAction(action, withSender: sender) }

    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard direction == .left || direction == .right else { return false }
        turn((direction == .left) != page.layout.section.language.isRightToLeft)
        UIAccessibility.post(notification: .pageScrolled, argument: nil)
        return true
    }
}
#endif
