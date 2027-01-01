import LuthierCore
import SwiftUI

/// Says when there is a newer Luthier. It installs nothing itself, and asks GitHub at most once a day.
@MainActor @Observable final class Updates {
    static let shared = Updates()
    static let setting = "looksForUpdates"
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    /// The newest version, if it isn't this one.
    private(set) var newer: String?

    private init() { show() }

    private func show() {
        let found = UserDefaults.standard.string(forKey: "newestVersion")
        newer = found.flatMap { Release.isNewer($0, than: Self.version) ? $0 : nil }
    }

    func check() async {
        let d = UserDefaults.standard, last = d.object(forKey: "updatesChecked") as? Date ?? .distantPast
        guard d.object(forKey: Self.setting) as? Bool ?? true, abs(last.timeIntervalSinceNow) > 86400 else { return }
        var request = URLRequest(url: Release.list, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        // Without a connection it is tried again later, and nobody needs to know.
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200, let version = Release.version(in: data) else { return }
        d.set(Date.now, forKey: "updatesChecked")
        d.set(version, forKey: "newestVersion")
        show()
    }

    /// For as long as the app is open.
    func watch() async { while !Task.isCancelled { await check(); try? await Task.sleep(for: .seconds(3600)) } }
}

/// The version, and where to get a newer one.
struct UpdateSettings: View {
    @AppStorage(Updates.setting) private var looks = true
    @Environment(\.theme) private var theme
    private var updates: Updates { .shared }

    #if os(macOS)
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            if updates.newer != nil {
                Text(advice).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Link("Download", destination: Release.page).buttonStyle(.bordered)
            }
            Toggle("Look for new versions once a day", isOn: $looks)
        }
    }
    #else
    var body: some View {
        Section {
            if updates.newer != nil { Link(destination: Release.page) { HStack { Text(title); Spacer(); Image(systemName: "arrow.up.right").font(.system(size: 13)) } } } else { Text(title) }
            Toggle("Look for new versions once a day", isOn: $looks)
        } footer: { if updates.newer != nil { Text(advice).foregroundStyle(theme.muted) } }.listRowBackground(theme.surface)
    }
    #endif

    private var title: String { updates.newer.map { String(localized: "Luthier \($0) is available") } ?? String(localized: "Version \(Updates.version)") }
    private var advice: LocalizedStringKey {
        Device.isTouch ? "Install it over this one, the same way as before. If you delete this one first, anything that hasn’t been synced is lost." : "Replace Luthier in Applications with the new one. Your library stays."
    }
}
