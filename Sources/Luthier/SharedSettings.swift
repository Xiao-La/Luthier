import Foundation
import LuthierCore

/// The settings that are the same on all devices that sync. What depends on the screen or on what is installed stays with each device: text size, margins, columns and voices.
@MainActor enum SharedSettings {
    private static let texts = ["lightTheme", "darkTheme", "font", "explainIn", "translator", Dictionaries.readerSetting, "bookOrder"]
    private static let switches = ["followSystem", "prefersDark", "justified", "highlights", "showCovers"]
    private static let numbers = ["lineSpacing", "speechRate"]
    private static let level = "level.", web = "web.", order = "order.", hidden = "hidden."

    static func contains(_ key: String) -> Bool { (texts + switches + numbers).contains(key) || [level, web, order, hidden].contains(where: key.hasPrefix) }

    static func read() -> SyncSettingsValues {
        let d = UserDefaults.standard
        var out: [String: String] = [:]
        for key in texts { if let v = d.object(forKey: key) as? String { out[key] = pack(v) } }
        for key in switches where d.object(forKey: key) != nil { out[key] = pack(d.bool(forKey: key)) }
        for key in numbers + d.dictionaryRepresentation().keys.filter({ $0.hasPrefix(level) }) { if let v = d.object(forKey: key) as? NSNumber { out[key] = pack(v.doubleValue) } }
        let chosen = Dictionaries.shared.choices
        for w in chosen.web { out[web + w.id] = pack(w) }
        for (language, ids) in chosen.order { out[order + language] = pack(ids) }
        for (language, ids) in chosen.hidden { out[hidden + language] = pack(ids.sorted()) }
        // Only once the list was saved does a website that isn't in it mean that it was removed.
        return SyncSettingsValues(out, complete: d.object(forKey: "webDictionaries") == nil ? nil : web)
    }

    /// Takes over what was changed on another device. Nil means removed.
    static func take(_ changes: [String: String?]) {
        let d = UserDefaults.standard
        var chosen = Dictionaries.shared.choices
        for (key, value) in changes.sorted(by: { $0.key < $1.key }) {
            if key.hasPrefix(web) {
                let id = String(key.dropFirst(web.count)), new = value.flatMap { unpack(WebDictionary.self, $0) }
                if let new, new.id == id { if let i = chosen.web.firstIndex(where: { $0.id == id }) { chosen.web[i] = new } else { chosen.web.append(new) } } else if value == nil { chosen.web.removeAll { $0.id == id } }
                continue
            }
            guard let value else { continue }
            if key.hasPrefix(order) { if let v = unpack([String].self, value) { chosen.order[String(key.dropFirst(order.count))] = v } }
            else if key.hasPrefix(hidden) { if let v = unpack([String].self, value) { chosen.hidden[String(key.dropFirst(hidden.count))] = Set(v) } }
            else if texts.contains(key) { if let v = unpack(String.self, value) { d.set(v, forKey: key) } }
            else if switches.contains(key) { if let v = unpack(Bool.self, value) { d.set(v, forKey: key) } }
            else if numbers.contains(key) || key.hasPrefix(level) { if let v = unpack(Double.self, value) { d.set(v, forKey: key) } }
        }
        Dictionaries.shared.choices = chosen
    }

    private static func pack(_ value: some Encodable) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    private static func unpack<T: Decodable>(_ type: T.Type, _ text: String) -> T? { try? JSONDecoder().decode(type, from: Data(text.utf8)) }
}
