import Foundation

/// Chooses type size, line spacing and columns for a window, so that lines keep a comfortable length.
///
/// Lines aim for about 62 characters in one column and 56 in each of two. Type grows with the height of the window,
/// lines get more space as they get longer, and a second column appears only when both would still be wide enough:
/// larger type goes back to one column by itself.
public struct Typography: Equatable, Sendable {
    public enum Columns: String, CaseIterable, Sendable { case auto, one, two }

    /// What the reader prefers, relative to the automatic result, so it still adapts to other windows.
    public struct Preference: Equatable, Sendable {
        public var size = 1.0, spacing = 1.0, margins = 1.0, columns = Columns.auto
        public init(size: Double = 1, spacing: Double = 1, margins: Double = 1, columns: Columns = .auto) { self.size = size; self.spacing = spacing; self.margins = margins; self.columns = columns }
    }

    public var size: Double, spacing: Double, columns: Int
    public var columnWidth: Double, columnHeight: Double, gap: Double
    public var top: Double, left: Double

    /// Average width of a letter with its share of spaces, in proportion to the type size.
    static let letter = 0.47

    public init(width: Double, height: Double, preference p: Preference = .init()) {
        let ideal = min(max(height / 42, width < 600 ? 16 : 17), 25)
        let size = min(max((ideal * p.size * 2).rounded() / 2, 11), 48)
        let side = min(max(width * 0.06, 20), 96) * p.margins, gap = max(size * 3.2, 44)
        let usable = max(120, width - 2 * side)
        let half = (usable - gap) / 2
        let fits = half / (size * Self.letter) >= 42 && width > height * 1.1
        let columns = p.columns == .one ? 1 : p.columns == .two ? 2 : fits ? 2 : 1
        let longest = (columns == 2 ? 62 : 68) * size * Self.letter / max(0.6, p.margins)
        let columnWidth = min(columns == 2 ? max(80, half) : usable, longest).rounded(.down)
        let characters = columnWidth / (size * Self.letter)
        // 1.42 for short lines up to 1.58 for long ones.
        let spacing = min(max(1.42 + (characters - 45) * 0.007, 1.42), 1.58) * p.spacing
        let vertical = min(max(height * 0.05, 18), 64)
        self.size = size; self.spacing = spacing; self.columns = columns; self.columnWidth = columnWidth; self.gap = gap
        // A whole number of lines, so columns end level.
        let line = (size * spacing).rounded(.up)
        columnHeight = max(1, ((height - 2 * vertical) / line).rounded(.down)) * line
        top = ((height - columnHeight) / 2).rounded(.down)
        left = ((width - columnWidth * Double(columns) - (columns == 2 ? gap : 0)) / 2).rounded(.down)
    }

    public func x(ofColumn i: Int) -> Double { left + Double(i) * (columnWidth + gap) }
}
