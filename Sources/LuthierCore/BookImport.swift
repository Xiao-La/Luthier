import Foundation

/// Turns EPUB and plain text files into pages.
public enum BookImport {
    struct Problem: LocalizedError { var errorDescription: String? }

    public static func read(_ url: URL) throws -> ImportedBook {
        let data = try Data(contentsOf: url)
        var book = Book(title: url.deletingPathExtension().lastPathComponent)
        let paragraphs: [String]
        var images: [String: Data] = [:], cover: Data?, declared: String?
        if url.pathExtension.lowercased() == "epub" {
            let epub = try Epub(data)
            if !epub.title.isEmpty { book.title = epub.title }
            book.author = epub.author
            declared = epub.language
            paragraphs = epub.paragraphs
            images = epub.images
            cover = epub.cover
        } else {
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) ?? String(data: data, encoding: .windowsCP1252)
            else { throw Problem(errorDescription: String(localized: "The text encoding isn’t recognised.")) }
            paragraphs = Self.paragraphs(plain: text)
        }
        book.source = url.lastPathComponent
        // From the middle, past the title page and the publisher's notes.
        let sample = paragraphs.dropFirst(paragraphs.count / 3).prefix(60).joined(separator: "\n")
        book.language = Language.detect(sample.isEmpty ? paragraphs.joined(separator: "\n") : sample, declared: declared)
        let pages = paginate(paragraphs, language: book.language)
        guard !pages.isEmpty else { throw Problem(errorDescription: String(localized: "There is no text in this file.")) }
        return ImportedBook(book: book, pages: pages, images: images, cover: cover)
    }

    /// Hard-wrapped files separate paragraphs with blank lines; others use one line each.
    static func paragraphs(plain text: String) -> [String] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let filled = lines.filter { !$0.isEmpty }
        let wrapped = filled.count > 20 && filled.filter { $0.count < 90 }.count > filled.count * 9 / 10 && lines.contains("")
        guard wrapped else { return filled }
        return lines.split(separator: "").map { $0.joined(separator: " ") }
    }

    /// Pages of about 250 words, ending at paragraphs where possible. Headings start a new page.
    static func paginate(_ paragraphs: [String], target: Int = 250, language: Language = .english) -> [String] {
        var pages: [String] = [], current: [String] = [], words = 0
        func flush() { if !current.isEmpty { pages.append(current.joined(separator: "\n")) }; current = []; words = 0 }
        for paragraph in paragraphs {
            let heading = Headings.isMarked(paragraph) || Headings.isChapterLine(paragraph)
            if heading, words > 0 { flush() }
            for piece in split(paragraph, over: target * 3 / 2, target: target, language) {
                let n = Tokenizer.roughCount(piece, language)
                if words >= target || (words > target / 2 && words + n > target * 3 / 2) { flush() }
                current.append(piece)
                if !heading { words += n }
            }
        }
        flush()
        return pages
    }

    private static func split(_ paragraph: String, over limit: Int, target: Int, _ language: Language) -> [String] {
        guard Tokenizer.roughCount(paragraph, language) > limit, !paragraph.hasPrefix(Markup.image) else { return [paragraph] }
        var out: [String] = [], current = "", words = 0
        for range in Tokenizer.sentences(in: paragraph, language: language) {
            let s = (paragraph as NSString).substring(with: range)
            current += s
            words += Tokenizer.roughCount(s, language)
            if words >= target { out.append(current.trimmingCharacters(in: .whitespaces)); current = ""; words = 0 }
        }
        if !current.isEmpty { out.append(current.trimmingCharacters(in: .whitespaces)) }
        return out
    }
}

struct Epub {
    var title = "", author = "", language: String?, paragraphs: [String] = [], images: [String: Data] = [:], cover: Data?

    init(_ data: Data) throws {
        let zip = try ZipArchive(data)
        let container = Elements(try zip.read("META-INF/container.xml")).all
        guard let root = container.first(where: { $0.name == "rootfile" })?.attributes["full-path"]
        else { throw BookImport.Problem(errorDescription: String(localized: "The EPUB doesn’t say where its contents are.")) }
        let package = Elements(try zip.read(root)).all
        title = package.first { $0.name == "title" }?.text ?? ""
        author = package.filter { $0.name == "creator" }.map(\.text).joined(separator: ", ")
        language = package.first { $0.name == "language" }?.text
        var files: [String: String] = [:]
        for item in package where item.name == "item" && item.attributes["properties"] != "nav" {
            if let id = item.attributes["id"], let href = item.attributes["href"] { files[id] = href }
        }
        let folder = (root as NSString).deletingLastPathComponent
        if zip.contains("META-INF/rights.xml") { throw BookImport.Problem(errorDescription: String(localized: "This book is copy-protected, so only the shop’s own app can open it.")) }
        let coverID = package.first { $0.name == "meta" && $0.attributes["name"] == "cover" }?.attributes["content"]
        if let item = package.first(where: { $0.name == "item" && ($0.attributes["properties"]?.contains("cover-image") == true || ($0.attributes["id"] == coverID && coverID != nil)) }),
           item.attributes["media-type"]?.hasPrefix("image/") == true, let href = item.attributes["href"] {
            cover = try? zip.read(Self.path(href, in: folder))
        }
        var italics = Set<String>(), bolds = Set<String>()
        for item in package where item.name == "item" && item.attributes["media-type"] == "text/css" {
            guard let href = item.attributes["href"], let data = try? zip.read(Self.path(href, in: folder)) else { continue }
            let css = String(decoding: data, as: UTF8.self)
            italics.formUnion(HTMLText.classes(in: css, with: #"font-style\s*:\s*(?:italic|oblique)"#))
            bolds.formUnion(HTMLText.classes(in: css, with: #"font-weight\s*:\s*(?:bold|[6-9]00)"#))
        }
        let contents = Self.contents(package, folder: folder, zip: zip)
        for ref in package where ref.name == "itemref" && ref.attributes["linear"] != "no" {
            guard let href = files[ref.attributes["idref"] ?? ""] else { continue }
            let path = Self.path(href, in: folder)
            guard zip.contains(path) else { continue }
            let bytes = try zip.read(path)
            guard let html = String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .utf16) else {
                throw BookImport.Problem(errorDescription: String(localized: "The text is protected or damaged, so it can’t be read."))
            }
            let here = (path as NSString).deletingLastPathComponent
            paragraphs += Self.titled(HTMLText.paragraphs(html, italics: italics, bolds: bolds) { src in
                let name = Self.path(src, in: here)
                if images[name] == nil, let data = try? zip.read(name), !data.isEmpty { images[name] = data }
                return images[name] == nil ? nil : name
            }, contents[path])
        }
    }

    private static func path(_ href: String, in folder: String) -> String {
        let file = String(href.prefix { $0 != "#" }), relative = file.removingPercentEncoding ?? file
        return folder.isEmpty ? relative : ((folder as NSString).appendingPathComponent(relative) as NSString).standardizingPath
    }

    /// The book's own table of contents: the title of the first entry for each file.
    private static func contents(_ package: [Elements.Element], folder: String, zip: ZipArchive) -> [String: String] {
        let items = package.filter { $0.name == "item" }
        guard let item = items.first(where: { $0.attributes["properties"]?.contains("nav") == true })
                ?? items.first(where: { $0.attributes["media-type"] == "application/x-dtbncx+xml" }),
              let href = item.attributes["href"], let data = try? zip.read(path(href, in: folder)) else { return [:] }
        let base = (path(href, in: folder) as NSString).deletingLastPathComponent
        var out: [String: String] = [:], label = ""
        for e in Elements(data).all {
            var target: String?
            switch e.name {
            case "text": label = e.text                                  // toc.ncx: <text> comes before <content src>
            case "content": target = e.attributes["src"]
            case "a": label = e.text; target = e.attributes["href"]      // nav.xhtml
            default: break
            }
            let title = label.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            // Converted scans list pages ("page-16") or file names instead of chapters.
            if title.range(of: #"^(page[\s_-]*\d+|\S+\.x?html?)$"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            if let target, !title.isEmpty, out[path(target, in: base)] == nil { out[path(target, in: base)] = title }
        }
        return out
    }

    /// Marks a file's opening as a heading when the contents list it and the file doesn't already say so.
    static func titled(_ paragraphs: [String], _ title: String?) -> [String] {
        guard let title, let first = paragraphs.first, !paragraphs.prefix(3).contains(where: { Headings.isMarked($0) || Headings.isChapterLine($0) }) else { return paragraphs }
        func plain(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let same = first.count < 80 && (plain(title).contains(plain(first)) || plain(first).contains(plain(title)))
        return ["# " + (same ? first : title)] + (same ? Array(paragraphs.dropFirst()) : paragraphs)
    }

    private final class Elements: NSObject, XMLParserDelegate {
        struct Element { let name: String, attributes: [String: String]; var text = "" }
        var all: [Element] = []
        private var open: [Int] = []
        init(_ data: Data) {
            super.init()
            let parser = XMLParser(data: data)
            parser.delegate = self
            parser.parse()
        }
        func parser(_: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String]) {
            open.append(all.count)
            all.append(Element(name: name.split(separator: ":").last.map(String.init) ?? name, attributes: attributes))
        }
        func parser(_: XMLParser, foundCharacters s: String) {
            guard let i = open.last else { return }
            all[i].text += s
            // Text of <a><span>…</span></a> belongs to the link too.
            for j in open.dropLast() where all[j].name == "a" { all[j].text += s }
        }
        func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) {
            if let i = open.popLast() { all[i].text = all[i].text.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }
}

public enum HTMLText {
    private static let dropped = try! NSRegularExpression(
        pattern: #"<!--.*?-->|<(head|script|style|svg)\b[^>]*>.*?</\1\s*>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
    private static let tag = try! NSRegularExpression(pattern: #"<(/?)([a-zA-Z][\w:-]*)[^>]*>|<[!?][^>]*>"#)
    private static let blocks: Set<String> = [
        "p", "div", "br", "li", "ul", "ol", "tr", "td", "table", "section", "article", "blockquote", "body", "hr", "dt", "dd", "pre",
        "h1", "h2", "h3", "h4", "h5", "h6", "header", "footer", "aside", "figure", "figcaption",
    ]

    /// Class names in a style sheet whose rules match.
    static func classes(in css: String, with rule: String) -> Set<String> {
        guard let regex = try? NSRegularExpression(pattern: #"([^{}]+)\{[^}]*?"# + rule, options: .caseInsensitive) else { return [] }
        let s = css as NSString
        var out = Set<String>()
        for m in regex.matches(in: css, range: NSRange(location: 0, length: s.length)) {
            for selector in s.substring(with: m.range(at: 1)).split(separator: ",") {
                // Only plain ".name" or "span.name"; anything longer depends on where it is.
                let parts = selector.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
                if parts.count == 2, ["", "span", "p", "div"].contains(parts[0]), !parts[1].contains(where: { " :>+#[".contains($0) }) { out.insert(String(parts[1])) }
            }
        }
        return out
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let r = tag.range(of: "\\b\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*')", options: [.regularExpression, .caseInsensitive]) else { return nil }
        return decode(String(tag[r].drop { $0 != "\"" && $0 != "'" }.dropFirst().dropLast()))
    }

    /// The text of a page, one string per paragraph; headings start with "# ", and Markup marks italics, bold and pictures.
    static func paragraphs(_ html: String, italics: Set<String> = [], bolds: Set<String> = [], image: (String) -> String? = { _ in nil }) -> [String] {
        let clean = dropped.stringByReplacingMatches(in: html, range: NSRange(html.startIndex..., in: html), withTemplate: "")
        let s = clean as NSString
        var out: [String] = [], current = "", heading = false, position = 0
        var open: [(name: String, italic: Bool, bold: Bool)] = []
        var italic: Bool { !heading && open.contains { $0.italic } }
        var bold: Bool { !heading && open.contains { $0.bold } }
        func start() { current = (italic ? Markup.italicOn : "") + (bold ? Markup.boldOn : "") }
        func flush() {
            if italic { current += Markup.italicOff }
            if bold { current += Markup.boldOff }
            let text = decode(current).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let plain = Markup.strip(text).text
            if !plain.trimmingCharacters(in: .whitespaces).isEmpty { out.append(heading ? "# " + plain : text) }
        }
        for m in tag.matches(in: clean, range: NSRange(location: 0, length: s.length)) {
            current += s.substring(with: NSRange(location: position, length: m.range.location - position))
            position = NSMaxRange(m.range)
            guard m.range(at: 2).location != NSNotFound else { continue }
            let name = s.substring(with: m.range(at: 2)).lowercased(), closing = m.range(at: 1).length > 0, whole = s.substring(with: m.range)
            if name == "img" {
                // Pictures inside a line are usually ornaments.
                if Markup.strip(current).text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !heading, let src = attribute("src", in: whole), let found = image(src) { out.append(Markup.image + found + Markup.image) } else { current += " " }
                continue
            }
            // A line break inside a heading joins its halves.
            if name == "br", heading { current += " "; continue }
            let block = blocks.contains(name)
            if block { flush() }
            if name != "br", name != "hr", !whole.hasSuffix("/>") {
                let before = (italic, bold)
                if closing {
                    if let i = open.lastIndex(where: { $0.name == name }) { open.removeSubrange(i...) }
                } else {
                    let names = attribute("class", in: whole)?.split(separator: " ").map(String.init) ?? [], style = attribute("style", in: whole) ?? ""
                    open.append((name, ["i", "em", "cite"].contains(name) || !italics.isDisjoint(with: names) || style.contains("italic"),
                                 ["b", "strong"].contains(name) || !bolds.isDisjoint(with: names) || style.contains("bold")))
                }
                if !block {
                    if before.0 != italic { current += italic ? Markup.italicOn : Markup.italicOff }
                    if before.1 != bold { current += bold ? Markup.boldOn : Markup.boldOff }
                }
            }
            if ["h1", "h2", "h3"].contains(name) { heading = !closing }
            if block { start() }
        }
        current += s.substring(from: position)
        flush()
        return out
    }

    private static let entity = try! NSRegularExpression(pattern: #"&(#[xX]?[0-9a-fA-F]+|\w+);"#)
    private static let names: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—", "hellip": "…",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "eacute": "é", "egrave": "è", "ecirc": "ê", "agrave": "à", "acirc": "â",
        "ccedil": "ç", "ntilde": "ñ", "ouml": "ö", "uuml": "ü", "auml": "ä", "copy": "©", "pound": "£", "deg": "°", "shy": "", "ensp": " ", "emsp": " ",
    ]

    public static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let s = text as NSString
        var out = "", position = 0
        for m in entity.matches(in: text, range: NSRange(location: 0, length: s.length)) {
            out += s.substring(with: NSRange(location: position, length: m.range.location - position))
            position = NSMaxRange(m.range)
            let name = s.substring(with: m.range(at: 1))
            if name.hasPrefix("#") {
                let hex = name.dropFirst().lowercased().hasPrefix("x")
                let code = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                out += code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? ""
            } else { out += names[name] ?? s.substring(with: m.range) }
        }
        return out + s.substring(from: position)
    }
}

/// Private characters that carry styling through import, before it is stored beside the text.
enum Markup {
    static let italicOn = "\u{E000}", italicOff = "\u{E001}", boldOn = "\u{E002}", boldOff = "\u{E003}", image = "\u{E004}"

    static func strip(_ marked: String) -> (text: String, spans: [Span]) {
        guard marked.unicodeScalars.contains(where: { (0xE000...0xE004).contains($0.value) }) else { return (marked, []) }
        var text = "", length = 0, spans: [Span] = [], italic: Int?, bold: Int?, name: String?
        for c in marked.unicodeScalars {
            switch c.value {
            case 0xE000: italic = length
            case 0xE001: if let i = italic, i < length { spans.append(Span(start: i, length: length - i, kind: .italic)) }; italic = nil
            case 0xE002: bold = length
            case 0xE003: if let b = bold, b < length { spans.append(Span(start: b, length: length - b, kind: .bold)) }; bold = nil
            case 0xE004:
                if let n = name { spans.append(Span(start: length, length: 1, kind: .image, name: n)); text += "\u{FFFC}"; length += 1; name = nil } else { name = "" }
            default:
                if name != nil { name!.unicodeScalars.append(c) } else { text.unicodeScalars.append(c); length += UTF16.width(c) }
            }
        }
        // A long paragraph may have been cut inside a styled part.
        if let i = italic, i < length { spans.append(Span(start: i, length: length - i, kind: .italic)) }
        if let b = bold, b < length { spans.append(Span(start: b, length: length - b, kind: .bold)) }
        return (text, spans)
    }
}
