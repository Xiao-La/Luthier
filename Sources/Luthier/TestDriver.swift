#if DRIVER && os(macOS)
import AppKit
import LuthierCore
import WebKit

/// Test builds only: carries out "click x y", "drag x y x y" and "key text" lines written to a file,
/// as real events inside the app, so a check doesn't take over the mouse. Positions count from the window's top left.
@MainActor enum TestDriver {
    static weak var model: AppModel?
    static func start(_ path: String) {
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let text = try? String(contentsOfFile: path, encoding: .utf8), !text.isEmpty else { return }
                try? "".write(toFile: path, atomically: true, encoding: .utf8)
                for line in text.split(separator: "\n") { run(line.split(separator: " ").map(String.init)) }
            }
        }
    }

    private static func run(_ words: [String]) {
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.title != "" && $0.frame.width > 600 }) else { return }
        let n = words.dropFirst().compactMap(Double.init)
        // Clicks and keys go to a sheet if one is open, with positions counted from its own top left.
        let front = window.attachedSheet ?? window
        func post(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: front.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: front.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
        }
        switch words.first {
        case "click": post(.leftMouseDown, n[0], n[1]); post(.leftMouseUp, n[0], n[1])
        case "drag":
            post(.leftMouseDown, n[0], n[1])
            for i in 1...8 { post(.leftMouseDragged, n[0] + (n[2] - n[0]) * Double(i) / 8, n[1] + (n[3] - n[1]) * Double(i) / 8) }
            post(.leftMouseUp, n[2], n[3])
        case "key":
            let named = ["right": "\u{F703}", "left": "\u{F702}", "esc": "\u{1B}", "tab": "\t", "space": " "]
            let c = named[words[1]] ?? words[1]
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: front.windowNumber,
                                                 context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!, atStart: false)
            }
        case "open": model?.reading = n.first.flatMap { i in model?.store?.books.sorted { $0.title < $1.title }.dropFirst(max(0, Int(i) - 1)).first?.id }
        case "level": if let l = model?.store?.languages.first { model?.setLevel(n[0], for: l); model?.settingUp = nil }
        case "mark":
            // mark <key> <status> <translation…>
            model?.perform { var t = $0.draft(words[1], text: Language.word(ofKey: words[1]), language: Language(ofKey: words[1])); t.status = Status(rawValue: Int(words[2])!)!; t.translation = words.dropFirst(3).joined(separator: " "); try $0.save(t) }
        case "words": model?.reading = nil; model?.wordsOf = model?.store?.books.sorted { $0.title < $1.title }.dropFirst(Int(n.first ?? 1) - 1).first?.id; model?.section = .words
        case "add": model?.add([URL(fileURLWithPath: words[1])])
        case "fetch": if let l = model?.settingUp ?? model?.language, let p = Dictionaries.shared.pack(for: l) { Dictionaries.shared.fetch(p); model?.setLevel(n.first ?? 1.7, for: l); model?.settingUp = nil }
        case "settings": NSApp.mainMenu?.items.first?.submenu.map { m in m.items.firstIndex { $0.keyEquivalent == "," }.map(m.performActionForItem) }
        case "tab": if let t = NSApp.windows.first(where: { $0.toolbar?.selectedItemIdentifier != nil && $0.isVisible })?.toolbar, let i = n.first, let a = t.items[Int(i)].action { NSApp.sendAction(a, to: t.items[Int(i)].target, from: t.items[Int(i)]) }
        case "export": if let model, let store = model.store { model.export(Array(store.terms.values.filter { !$0.translation.isEmpty || $0.status.rawValue < 6 }), anki: words[1] == "anki") }
        case "lute": model?.exportToLute()
        case "section": model?.reading = nil; model?.section = ["books": .books, "words": .words, "activity": .activity][words[1]]
        case "show": if words[1] == "paste" { model?.pastingText = true } else { model?.showingShortcuts = true }
        case "find":
            func page(_ v: NSView) -> PageView? { v as? PageView ?? v.subviews.lazy.compactMap(page).first }
            if let v = window.contentView.flatMap(page), let t = v.page.tokens.first(where: { $0.key == words[1] }) { v.page.onHit(v.page.hit(t.range), nil) }
        case "web", "press":
            // The web page beside a word: a picture of it, or a click on what a selector finds.
            func web(_ v: NSView) -> WKWebView? { v as? WKWebView ?? v.subviews.lazy.compactMap(web).first }
            guard let v = ([window] + window.sheets).lazy.compactMap({ $0.contentView.flatMap(web) }).last else { return }
            if words[0] == "press" { v.callAsyncJavaScript("document.querySelector(s).click()", arguments: ["s": words.dropFirst().joined(separator: " ")], in: nil, in: .defaultClient); return }
            v.takeSnapshot(with: nil) { image, _ in
                if let tiff = image?.tiffRepresentation { try? NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: words[1])) }
            }
        case "size": window.setContentSize(CGSize(width: n[0], height: n[1]))
        case "theme":
            let dark = ["night", "black"].contains(words[1])
            UserDefaults.standard.set(words[1], forKey: dark ? "darkTheme" : "lightTheme")
            UserDefaults.standard.set(false, forKey: "followSystem"); UserDefaults.standard.set(dark, forKey: "prefersDark")
        case "set": UserDefaults.standard.set(Double(words[2]) as Any? ?? words[2], forKey: words[1])
        case "hover":
            func page(_ v: NSView) -> PageView? { v as? PageView ?? v.subviews.lazy.compactMap(page).first }
            if let v = window.contentView.flatMap(page) { v.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: CGPoint(x: n[0], y: window.frame.height - n[1]), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!) }
        default: break
        }
    }
}
#endif

#if DRIVER && !os(macOS)
import UIKit
import LuthierCore

/// The same for the touch interface when it runs as a Mac app: sets the window to a device's size and acts on the page.
@MainActor enum TestDriver {
    static weak var model: AppModel?
    static func start(_ path: String) {
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let text = try? String(contentsOfFile: path, encoding: .utf8), !text.isEmpty else { return }
                try? "".write(toFile: path, atomically: true, encoding: .utf8)
                for line in text.split(separator: "\n") { run(line.split(separator: " ").map(String.init)) }
            }
        }
    }

    private static func run(_ words: [String]) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first, let window = scene.keyWindow ?? scene.windows.first else { return }
        let n = words.dropFirst().compactMap(Double.init)
        switch words[0] {
        case "size":
            let size = CGSize(width: n[0], height: n[1])
            scene.sizeRestrictions?.minimumSize = CGSize(width: 200, height: 200)
            window.traitOverrides.horizontalSizeClass = n[0] < 600 ? .compact : .regular
            window.traitOverrides.verticalSizeClass = n[1] < 480 ? .compact : .regular
            #if targetEnvironment(macCatalyst)
            scene.requestGeometryUpdate(.Mac(systemFrame: CGRect(origin: CGPoint(x: 60, y: 60), size: CGSize(width: n[0] * 0.77, height: n[1] * 0.77))))
            #endif
        case "open": model?.reading = n.first.flatMap { i in model?.store?.books.sorted { $0.title < $1.title }.dropFirst(max(0, Int(i) - 1)).first?.id }
        case "theme": UserDefaults.standard.set(false, forKey: "followSystem"); UserDefaults.standard.set(words[1] == "night" || words[1] == "black", forKey: "prefersDark"); UserDefaults.standard.set(words[1], forKey: words[1] == "night" || words[1] == "black" ? "darkTheme" : "lightTheme")
        case "find": if let p = page(in: window), let t = p.page.tokens.first(where: { $0.key == words[1] }) { p.page.onHit(p.page.hit(t.range), nil) }
        case "shot":
            // Works while the screen is locked, unlike a picture taken by the system.
            // A sheet has a view of its own.
            var top = window.rootViewController
            while let next = top?.presentedViewController { top = next }
            guard let view = top?.presentingViewController == nil ? window : top?.view else { return }
            let image = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in view.drawHierarchy(in: view.bounds, afterScreenUpdates: true) }
            try? image.pngData()?.write(to: URL(fileURLWithPath: words[1]))
        case "level": if let l = model?.store?.languages.first { model?.setLevel(n[0], for: l); model?.settingUp = nil }
        case "mark":
            // mark <key> <status> <translation…>
            model?.perform { var t = $0.draft(words[1], text: Language.word(ofKey: words[1]), language: Language(ofKey: words[1])); t.status = Status(rawValue: Int(words[2])!)!; t.translation = words.dropFirst(3).joined(separator: " "); try $0.save(t) }
        case "words": model?.reading = nil; model?.wordsOf = model?.store?.books.sorted { $0.title < $1.title }.dropFirst(Int(n.first ?? 1) - 1).first?.id; model?.section = .words
        case "add": model?.add([URL(fileURLWithPath: words[1])])
        case "sample": model?.addSample()
        case "fetch": if let l = model?.settingUp ?? model?.language, let p = Dictionaries.shared.pack(for: l) { Dictionaries.shared.fetch(p); model?.setLevel(n.first ?? 1.7, for: l); model?.settingUp = nil }
        case "home": model?.reading = nil
        case "skip": model?.settingUp = nil
        case "section": model?.section = ["books": .books, "words": .words, "activity": .activity, "settings": .settings][words[1]]
        case "show": if words[1] == "paste" { model?.pastingText = true } else { model?.showingShortcuts = true }
        case "row":
            // Opens a row of the list on screen, such as a page of the settings.
            func list(_ v: UIView) -> UICollectionView? { v as? UICollectionView ?? v.subviews.lazy.compactMap(list).first }
            if let v = list(window) { v.delegate?.collectionView?(v, didSelectItemAt: IndexPath(item: Int(n[1]), section: Int(n[0]))) }
        case "set": UserDefaults.standard.set(words.dropFirst(2).joined(separator: " "), forKey: words[1])
        default: page(in: window)?.test(words[0], n)
        }
    }

    private static func page(in view: UIView) -> PageView? { view as? PageView ?? view.subviews.lazy.compactMap(page(in:)).first }
}

extension PageView {
    /// Finds the word by its place in the visible text: "word 12", or "words 12 16".
    func test(_ name: String, _ n: [Double]) {
        switch name {
        case "word": page.onHit(page.hit(page.tokens[Int(n[0])].range), nil)
        case "words": page.onHit(page.words(from: page.tokens[Int(n[0])].range.location, to: page.tokens[Int(n[1])].range.location).map(page.hit), nil)
        case "next": page.onKey(.next)
        case "back": page.onKey(.previous)
        case "close": page.onKey(.escape)
        default: break
        }
    }
}
#endif
