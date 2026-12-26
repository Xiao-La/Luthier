#if DRIVER && os(macOS)
import AppKit

/// Test builds only: carries out "click x y", "drag x y x y" and "key text" lines written to a file,
/// as real events inside the app, so a check doesn't take over the mouse. Positions count from the window's top left.
@MainActor enum TestDriver {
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
        func post(_ type: NSEvent.EventType, _ x: Double, _ y: Double) {
            NSApp.postEvent(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: window.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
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
                NSApp.postEvent(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                 context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: 0)!, atStart: false)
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
