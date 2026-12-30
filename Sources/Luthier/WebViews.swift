import LuthierCore
import SwiftUI
import WebKit

/// An entry from a dictionary installed on this Mac, in the dictionary's own design.
struct AppleDictionaryView: View {
    let lookup: Lookup, dictionary: AppleDictionary, open: (String) -> Void
    @Environment(\.theme) private var theme

    @Environment(AppModel.self) private var model

    var body: some View {
        WebContent(html: page(dictionary), dictionary: dictionary, open: open).noting(model.store?.terms[lookup.key]?.translation ?? "") { model.toggle($0, for: lookup) }
    }

    private func page(_ dictionary: AppleDictionary) -> String {
        var body: String
        do { body = try dictionary.lookup(lookup.word, language: lookup.language, base: lookup.language.baseForm(of: lookup.text, in: lookup.sentence)).joined(separator: "<hr>") } catch { body = "<p>\(String(localized: "The dictionary can’t be read."))</p>" }
        if body.isEmpty {
            func escape(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
            body = "<p>\(String(localized: "\(dictionary.name) has no entry for “\(escape(lookup.text))”."))</p>"
            let parts = Tokenizer.tokens(in: lookup.word, language: lookup.language).map { Language.word(ofKey: $0.key) }
            if parts.count > 1 { body += "<p>\(String(localized: "Look up:")) " + parts.map { "<a href=\"lookup:\($0)\"><u>\($0)</u></a>" }.joined(separator: " · ") + "</p>" }
        }
        return """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <link rel="stylesheet" href="dict:///DefaultStyle.css">
        <style>a[href^="lookup:"]{color:inherit}:root{color-scheme:\(theme.dark ? "dark" : "light")}html,body{background:transparent!important}body{font-size:15px;margin:12px 16px 24px;padding:0;color:\(theme.dark ? "#cfc7b8" : "#2b2822")}.collinsbody{margin:.6em 0 1.5em;font-size:95%}
        p{margin:.5em 0}hr{border:0;border-top:1px solid rgba(128,110,80,.3);margin:16px 0}.word_entry~.word_entry{margin-top:1.5em}.part_main,.part_list{margin:.8em 0}</style>
        <script>/* A dictionary may name pictures it doesn't contain: leaves them out, with the box around them. */
        addEventListener("error", e => {
            if (e.target.tagName != "IMG") return
            let box = e.target.parentElement
            e.target.remove()
            while (box && box != document.body && !box.textContent.trim() && !box.querySelector("img")) { const outer = box.parentElement; box.remove(); box = outer }
        }, true)</script></head><body>\(body)</body></html>
        """
    }
}

#if !os(macOS)
/// The dictionaries that come with iOS, chosen in Settings > General > Dictionary.
struct SystemDictionaryView: UIViewControllerRepresentable {
    let word: String, background: Color
    func makeUIViewController(context: Context) -> Page { Page(word) }
    func updateUIViewController(_ page: Page, context: Context) { page.cover.backgroundColor = UIColor(background) }

    final class Page: UIViewController {
        /// Its title bar holds the way back from an entry to the list. Left out where the keyboard leaves little room.
        private let bar = 56.0
        private var showsBar: Bool { view.bounds.height > 190 }
        /// Over the close button in the bar, which does nothing here.
        let cover = UIView()
        private let dictionary: UIReferenceLibraryViewController

        init(_ word: String) {
            dictionary = UIReferenceLibraryViewController(term: word)
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.clipsToBounds = true
            addChild(dictionary); view.addSubview(dictionary.view); dictionary.didMove(toParent: self)
            view.addSubview(cover)
        }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            place()
        }
        override func viewSafeAreaInsetsDidChange() {
            super.viewSafeAreaInsetsDidChange()
            place()
        }
        /// The panel is already clear of the keyboard, so the dictionary shouldn't make room for it too.
        private func place() {
            dictionary.view.frame = CGRect(x: 0, y: showsBar ? 0 : -bar, width: view.bounds.width, height: view.bounds.height + (showsBar ? 0 : bar))
            cover.frame = CGRect(x: view.bounds.width - 64, y: showsBar ? 0 : -bar, width: 64, height: bar)
            let i = view.safeAreaInsets, none = UIEdgeInsets(top: -i.top, left: -i.left, bottom: -i.bottom, right: -i.right)
            if dictionary.additionalSafeAreaInsets != none { dictionary.additionalSafeAreaInsets = none }
        }
    }
}
#endif

/// A web page, for the online Harry Potter lexicon.
struct WebPage: View {
    let url: URL, lookup: Lookup
    @Environment(AppModel.self) private var model
    @Environment(\.theme) private var theme
    @State private var state = WebContent.Load.loading
    var body: some View {
        WebContent(url: url, state: $state).noting(model.store?.terms[lookup.key]?.translation ?? "") { model.toggle($0, for: lookup) }.opacity(state == .done ? 1 : 0)
            .overlay {
                switch state {
                case .loading: ProgressView().controlSize(.small)
                case .failed: Text("This page can’t be loaded. Check the internet connection.").foregroundStyle(theme.muted).padding(16)
                case .done: EmptyView()
                }
            }
    }
}

struct WebContent {
    enum Load { case loading, done, failed }
    var html: String?
    var url: URL?
    var dictionary: AppleDictionary?
    var open: (String) -> Void = { _ in }
    var state: Binding<Load> = .constant(.done)
    /// The translation written so far, and what puts a meaning into it or takes it out.
    var noted = "", note: (String) -> Void = { _ in }

    init(html: String, dictionary: AppleDictionary, open: @escaping (String) -> Void) { self.html = html; self.dictionary = dictionary; self.open = open }
    init(url: URL, state: Binding<Load>) { self.url = url; self.state = state }

    func noting(_ noted: String, _ note: @escaping (String) -> Void) -> Self { var c = self; c.noted = noted; c.note = note; return c }

    func makeCoordinator() -> Coordinator { Coordinator() }

    fileprivate func make(_ context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        if let dictionary { c.setURLSchemeHandler(DictionaryFiles(root: dictionary.resources), forURLScheme: "dict") }
        c.userContentController.addUserScript(WKUserScript(source: NotedText.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        c.userContentController.add(WeakHandler(context.coordinator), contentWorld: .defaultClient, name: "note")
        let view = WKWebView(frame: .zero, configuration: c)
        view.navigationDelegate = context.coordinator
        #if os(macOS)
        if html != nil { view.setValue(false, forKey: "drawsBackground") }
        #else
        view.isOpaque = html == nil
        #endif
        return view
    }

    fileprivate func update(_ view: WKWebView, _ context: Context) {
        context.coordinator.open = open
        context.coordinator.note = note
        if context.coordinator.noted != noted { context.coordinator.noted = noted; context.coordinator.mark(view) }
        let state = state
        context.coordinator.report = { state.wrappedValue = $0 }
        let content = html ?? url!.absoluteString
        guard context.coordinator.shown != content else { return }
        context.coordinator.shown = content
        if let html { view.loadHTMLString(html, baseURL: URL(string: "dict:///")) } else { view.load(URLRequest(url: url!)) }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var noted = "", note: (String) -> Void = { _ in }
        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let text = (message.body as? String).map(NotedText.clean), !text.isEmpty else { return }
            note(text)
        }
        func webView(_ view: WKWebView, didFinish _: WKNavigation!) { mark(view) }
        func mark(_ view: WKWebView) { view.callAsyncJavaScript("luthierNoted(text)", arguments: ["text": noted], in: nil, in: .defaultClient) }
        var shown = "", open: (String) -> Void = { _ in }, report: (Load) -> Void = { _ in }
        func webView(_: WKWebView, didStartProvisionalNavigation _: WKNavigation!) { report(.loading) }
        // Shown as soon as there is something to see; slow pictures and scripts can follow.
        func webView(_: WKWebView, didCommit _: WKNavigation!) { report(.done) }
        func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation!, withError error: Error) {
            if (error as? URLError)?.code != .cancelled { report(.failed) }
        }
        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url, url.scheme == "lookup" else { return decisionHandler(.allow) }
            decisionHandler(.cancel)
            let word = String(url.absoluteString.dropFirst("lookup:".count)).removingPercentEncoding ?? ""
            open(word.replacingOccurrences(of: "_", with: " "))
        }
    }
}

/// The web view keeps its handlers for as long as it lives, and must not keep its owner with them.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WebContent.Coordinator?
    init(_ target: WebContent.Coordinator) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { target?.userContentController(c, didReceive: message) }
}

/// Meanings taken from pages that weren't made for it.
enum NotedText {
    static func clean(_ s: String) -> String {
        String(s.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ;:,，；。：")).prefix(400))
    }

    /// Makes each translation in the page a button, as in the built-in dictionary, puts a plus behind explanations in English, and offers to add what is selected.
    static let script = #"const addName = "\#(String(localized: "Add to Translation"))";"# + #"""
    (() => {
        const style = document.createElement("style")
        style.textContent = `.lu-w{cursor:pointer;border-radius:5px;padding:1px 4px;margin:0 -1px;background:rgba(128,110,80,.13);-webkit-box-decoration-break:clone}
        .lu-w.on,.lu-b.on{background:light-dark(#3f3527,#d9cfbc)!important;color:light-dark(#fbf6ea,#1e1c19)!important}
        .lu-b{all:unset;cursor:pointer;display:inline-block;width:18px;height:18px;line-height:17px;margin-left:6px;text-align:center;border-radius:9px;font:500 14px/17px -apple-system;background:rgba(128,110,80,.16);-webkit-user-select:none;vertical-align:baseline}
        #lu-add{all:unset;cursor:pointer;position:fixed;right:14px;bottom:14px;z-index:2147483647;padding:9px 16px;border-radius:99px;font:600 14px -apple-system;background:light-dark(#3f3527,#d9cfbc);color:light-dark(#fbf6ea,#1e1c19);display:none;-webkit-user-select:none}`
        document.head.append(style)
        const clean = s => s.replace(/\s+/g, " ").replace(/^[ ;:,，；。：]+|[ ;:,，；。：]+$/g, "").slice(0, 400)
        const send = t => webkit.messageHandlers.note.postMessage(t)
        const cjk = /[一-鿿]/
        let marks = [], noted = ""
        const show = () => { const lines = noted.split("\n"); for (const m of marks) m.e.classList.toggle("on", lines.includes(m.t) || m.t.length <= 12 && lines.some(l => l.split(", ").includes(m.t))) }
        const button = (e, t) => { marks.push({e, t}); e.addEventListener("click", v => { v.preventDefault(); v.stopPropagation(); send(t) }) }
        window.luthierNoted = t => { noted = t; show() }
        // Translations: Collins, Oxford, Cambridge. Those of whole example sentences stay as they are.
        for (const e of document.querySelectorAll(".def_cn, .trg > .trans:not(.ty_pinyin), .trans.dtrans-se")) {
            if (e.closest(".exg, li") || !cjk.test(e.textContent)) continue
            const text = e.textContent; let part = "", depth = 0; e.textContent = ""
            const flush = () => { const t = clean(part); if (t) { const s = document.createElement("span"); s.className = "lu-w"; s.textContent = t; e.append(s); button(s, t) } else e.append(part); part = "" }
            for (const c of text) {
                if ("(（[〔".includes(c)) depth++; else if (")）]〕".includes(c)) depth--
                if (depth <= 0 && ";；,，".includes(c)) { flush(); e.append(c + " ") } else part += c
            }
            flush()
        }
        for (const e of document.querySelectorAll(".df, .def.ddef_d, .dtText")) {
            const t = clean(e.textContent); if (!t) continue
            const b = document.createElement("button"); b.className = "lu-b"; b.textContent = "+"; b.title = addName; e.append(b); button(b, t)
        }
        const add = document.createElement("button"); add.id = "lu-add"; add.textContent = addName; document.body.append(add)
        let chosen = ""
        document.addEventListener("selectionchange", () => { const t = clean(String(getSelection())); if (t) chosen = t; setTimeout(() => add.style.display = clean(String(getSelection())) ? "block" : "none", 150) })
        for (const kind of ["mousedown", "touchstart"]) add.addEventListener(kind, v => { v.preventDefault(); if (chosen) send(chosen); chosen = ""; getSelection().removeAllRanges(); add.style.display = "none" })
        show()
    })()
    """#
}

#if os(macOS)
extension WebContent: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context) }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context) }
}
#else
extension WebContent: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context) }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, context) }
}
#endif

/// Serves the dictionary's style sheet and pictures to its own pages, and nothing outside its folder.
private final class DictionaryFiles: NSObject, WKURLSchemeHandler {
    let root: URL
    init(root: URL) { self.root = root.standardizedFileURL }
    func webView(_: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let file = root.appending(path: url.path).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file) else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        let types = ["css": "text/css", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif"]
        task.didReceive(URLResponse(url: url, mimeType: types[file.pathExtension.lowercased()] ?? "application/octet-stream", expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_: WKWebView, stop _: WKURLSchemeTask) {}
}
