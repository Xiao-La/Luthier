import Foundation

/// How well a word is known. The numbers match Lute's.
public enum Status: Int, CaseIterable, Sendable, Identifiable {
    case new = 1, seen, familiar, almost, learned, ignored = 98, known = 99
    public var id: Int { rawValue }
    public static let learning: [Status] = [.new, .seen, .familiar, .almost, .learned]
    public var isLearning: Bool { rawValue <= 5 }
    public var name: String {
        switch self {
        case .ignored: String(localized: "Ignored")
        case .known: String(localized: "Known")
        default: String(localized: "Learning \(rawValue)")
        }
    }
}

/// A word or phrase. `updated` and the tombstone in the database exist so two devices can be merged: the newer row wins.
public struct Term: Identifiable, Hashable, Sendable {
    public var key: String
    public var text: String
    public var status: Status
    public var translation = ""
    public var parent = ""
    public var tags: [String] = []
    public var created = Date.now
    public var updated = Date.now
    public var id: String { key }

    public var language: Language { Language(ofKey: key) }

    public init(text: String, status: Status, language: Language = .english) {
        self.key = Tokenizer.key(text, language: language)
        self.text = text
        self.status = status
    }
}

public struct Book: Identifiable, Hashable, Sendable {
    public var id = UUID().uuidString
    public var title: String
    public var author = ""
    public var language = Language.english
    public var source = ""
    public var added = Date.now
    /// Current page, counted from 1.
    public var page = 1
    /// Where on that page the screen starts, in UTF-16 units.
    public var offset = 0
    public var pageCount = 0
    public var wordCount = 0
    public var lastRead: Date?
    public var finished = false
    public var archived = false
    /// When the title, author, language or place in the library last changed.
    public var updated = Date.now
    /// When the page last changed. A book just added hasn’t been read, so the place another device has in it counts.
    public var moved = Date(timeIntervalSince1970: 1)
    public init(title: String) { self.title = title }
}

public struct Chapter: Identifiable, Hashable, Sendable {
    public var page: Int
    public var title: String
    public var id: Int { page }
    public init(page: Int, title: String) { self.page = page; self.title = title }
}

/// A book with its text, ready to be saved.
public struct ImportedBook: Sendable {
    public var book: Book
    /// Paragraphs are separated by newlines; a line starting with "# " is a heading.
    public var pages: [String]
    public var chapters: [Chapter]
    public var words: [String: Int]
    /// Words that are always capitalised, such as "Dursley".
    public var names: Set<String>
    /// Italics, bold and pictures, by page index.
    public var spans: [Int: [Span]]
    public var images: [String: Data]
    public var cover: Data?

    public init(book: Book, pages marked: [String], images: [String: Data] = [:], cover: Data? = nil) {
        self.book = book
        self.images = images
        self.cover = cover
        var pages: [String] = [], spans: [Int: [Span]] = [:]
        for page in marked {
            let (text, found) = Markup.strip(page)
            if !found.isEmpty { spans[pages.count] = found }
            pages.append(text)
        }
        self.pages = pages
        self.spans = spans
        names = Names.find(in: pages, language: book.language)
        chapters = Headings.chapters(in: pages)
        words = Self.words(in: pages, book.language)
        self.book.pageCount = pages.count
        self.book.wordCount = words.values.reduce(0, +)
    }

    /// A book that was read in before, on another device.
    init(book: Book, pages: [String], spans: [Int: [Span]], chapters: [Chapter], words: [String: Int], names: Set<String>, images: [String: Data]) {
        self.book = book; self.pages = pages; self.spans = spans; self.chapters = chapters; self.words = words; self.names = names; self.images = images
    }

    static func words(in pages: [String], _ language: Language) -> [String: Int] {
        var words: [String: Int] = [:]
        for page in pages { for token in Tokenizer.tokens(in: page, language: language) { words[token.key, default: 0] += 1 } }
        return words
    }
}

/// How much of a book's running text is unknown, being learned and known.
public struct Coverage: Equatable, Sendable {
    public var unknown = 0
    public var learning = [0, 0, 0, 0, 0]
    public var known = 0
    public init() {}
    public var total: Int { unknown + known + learning.reduce(0, +) }
    public var unknownShare: Double { total == 0 ? 0 : Double(unknown) / Double(total) }
}

public struct Example: Identifiable, Sendable {
    public let id = UUID()
    public let sentence: String
    public let book: String
    public let page: Int
}

/// Styling of a stretch of a page's text.
public struct Span: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case italic = "i", bold = "b", image = "m" }
    public var start: Int, length: Int, kind: Kind
    /// Which picture, for images.
    public var name: String?
    public init(start: Int, length: Int, kind: Kind, name: String? = nil) { self.start = start; self.length = length; self.kind = kind; self.name = name }
    enum CodingKeys: String, CodingKey { case start = "s", length = "l", kind = "k", name = "n" }
}

/// A stretch of a book that is laid out in one go: a chapter, or part of a very long one.
public struct Section: Equatable, Sendable {
    public let book: String, language: Language
    public let first: Int, last: Int
    public let title: String
    public let text: String
    public let spans: [Span]
    /// Where each stored page starts in `text`.
    public let starts: [Int]

    public var length: Int { (text as NSString).length }
    public func position(of page: Int, offset: Int = 0) -> Int { min(starts[min(max(page - first, 0), starts.count - 1)] + offset, max(0, length - 1)) }
    public func page(at position: Int) -> (page: Int, offset: Int) {
        let i = max(0, (starts.firstIndex { $0 > position } ?? starts.count) - 1)
        return (first + i, position - starts[i])
    }
}

/// A bookmark, or a highlighted passage with an optional note.
public struct Mark: Identifiable, Hashable, Sendable {
    public var id = UUID().uuidString
    public var book: String
    public var page: Int
    public var offset: Int
    /// 0 for a bookmark.
    public var length: Int
    public var text: String
    public var note = ""
    public var created = Date.now
    public var isBookmark: Bool { length == 0 }
    public init(book: String, page: Int, offset: Int, length: Int, text: String) { self.book = book; self.page = page; self.offset = offset; self.length = length; self.text = text }
}

public struct Match: Identifiable, Sendable, Equatable {
    public let page: Int, offset: Int, length: Int
    public let before: String, found: String, after: String
    public var id: String { "\(page):\(offset)" }
}

public struct ReadingDay: Identifiable, Equatable, Sendable {
    public let day: Date
    public var seconds = 0.0, words = 0
    public var id: Date { day }
    public init(day: Date, seconds: Double = 0, words: Int = 0) { self.day = day; self.seconds = seconds; self.words = words }
}
