import LuthierCore
import SwiftUI
import UniformTypeIdentifiers

/// Keeps the library the same on all devices, through a folder they can all open. It works without an account or a server of its own.
@MainActor @Observable final class LibrarySync {
    /// The chosen folder's name while sync is on.
    private(set) var folderName: String?
    private(set) var isRunning = false
    private(set) var last: Date?
    private(set) var problem: String?
    /// Books and pictures that are still on their way.
    private(set) var missing = 0
    /// While files are being fetched: how many are here, and how many there are.
    private(set) var fetching: (done: Int, total: Int)?
    /// By book, the newest place on another device.
    private(set) var places: [String: SyncPlace] = [:]
    var activity: String? { fetching.map { String(localized: "Fetching from your other devices: \($0.done) of \($0.total)") } }
    @ObservationIgnored var onRename: ([String: String]) -> Void = { _ in }

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var syncer: Syncer?
    @ObservationIgnored private var chosen: URL?
    @ObservationIgnored private var opened: URL?
    @ObservationIgnored private var loop: Task<Void, Never>?
    private static let key = "syncFolder"

    init(store: Store) {
        self.store = store
        if UserDefaults.standard.data(forKey: Self.key) != nil { open() }
    }

    /// iCloud Drive on this Mac, if it is turned on.
    static var iCloudDrive: URL? {
        #if os(macOS)
        let url = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
        #else
        return nil
        #endif
    }

    var isInCloud: Bool { chosen?.path.contains("com~apple~CloudDocs") == true }

    func choose(_ url: URL) {
        stop()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            UserDefaults.standard.set(try url.bookmarkData(), forKey: Self.key)
            open()
        } catch { problem = error.localizedDescription }
    }

    /// Leaves everything where it is, here and in the folder.
    func stop() {
        loop?.cancel(); loop = nil
        opened?.stopAccessingSecurityScopedResource(); opened = nil
        syncer = nil; chosen = nil; folderName = nil; problem = nil; last = nil; missing = 0; places = [:]
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    private func open() {
        guard let data = UserDefaults.standard.data(forKey: Self.key) else { return }
        do {
            var stale = false
            let chosen = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
            // A folder that was thrown away is still found, in the Trash.
            guard !chosen.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { throw CocoaError(.fileNoSuchFile) }
            if chosen.startAccessingSecurityScopedResource() { opened = chosen }
            if stale, let new = try? chosen.bookmarkData() { UserDefaults.standard.set(new, forKey: Self.key) }
            self.chosen = chosen
            folderName = "Luthier"
            problem = nil
        } catch {
            // Kept, as the disk or account it is on may come back.
            chosen = nil; syncer = nil
            folderName = folderName ?? "Luthier"
            problem = String(localized: "The sync folder can’t be opened. If it was moved or deleted, stop syncing and choose it again.")
        }
        if loop == nil { loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.syncIfActive()
                try? await Task.sleep(for: .seconds(30))
            }
        } }
    }

    private func syncIfActive() async {
        #if !os(macOS)
        guard UIApplication.shared.applicationState != .background else { return }
        #endif
        await sync()
    }

    func sync() async {
        guard !isRunning, folderName != nil else { return }
        if chosen == nil { open() }
        guard let chosen else { return }
        isRunning = true
        defer { isRunning = false; fetching = nil }
        do {
            // Off the main thread, as iCloud may take its time.
            let folder = try await Task.detached { try SyncFolder.inside(chosen) }.value
            guard self.chosen == chosen else { return }
            let syncer = self.syncer ?? Syncer(store: store, folder: folder, name: Device.name)
            syncer.onRename = { [weak self] in self?.onRename($0) }
            syncer.onProgress = { [weak self] in self?.fetching = ($0, $1) }
            syncer.settings = SharedSettings.read
            syncer.onSettings = SharedSettings.take
            syncer.sharesSetting = SharedSettings.contains
            self.syncer = syncer
            folderName = folder.url.lastPathComponent
            let r = try await syncer.sync()
            // Turned off meanwhile.
            guard self.syncer === syncer else { return }
            for (old, new) in r.renamed { if let p = places.removeValue(forKey: old) { places[new] = p } }
            places.merge(r.places) { $0.moved > $1.moved ? $0 : $1 }
            missing = r.missing; problem = r.problem; last = .now
        } catch { if self.chosen == chosen { problem = String(localized: "The sync folder can’t be reached. \(error.localizedDescription)") } }
    }

    /// As the app leaves the screen, so that the next device has the last page.
    func leave() {
        guard syncer != nil else { return }
        #if os(macOS)
        Task { await sync() }
        #else
        var id = UIBackgroundTaskIdentifier.invalid
        let done = { UIApplication.shared.endBackgroundTask(id); id = .invalid }
        id = UIApplication.shared.beginBackgroundTask { MainActor.assumeIsolated { done() } }
        Task {
            // One that is under way may have begun before the last change.
            while isRunning { try? await Task.sleep(for: .milliseconds(200)) }
            await sync()
            done()
        }
        #endif
    }

    func flush() { syncer?.flush() }
}

/// Follows the app coming to the front and leaving it.
struct SyncWithApp: ViewModifier {
    let sync: LibrarySync
    @Environment(\.scenePhase) private var phase
    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await sync.sync() } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in sync.leave() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in sync.flush() }
        #else
        content.onChange(of: phase) { old, new in
            if new == .active { Task { await sync.sync() } } else if new == .background { sync.leave() }
        }
        #endif
    }
}

/// Lets a folder be chosen, and starts syncing through it.
struct ChooseSyncFolder: View {
    let title: LocalizedStringKey
    @Environment(AppModel.self) private var model
    @State private var choosing = false
    init(_ title: LocalizedStringKey = "Choose Folder…") { self.title = title }
    var body: some View {
        Button(title) { choosing = true }
            .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { if case .success(let url) = $0 { model.sync?.choose(url) } }
            .fileDialogDefaultDirectory(LibrarySync.iCloudDrive)
    }
}

struct SyncSettings: View {
    @Environment(AppModel.self) private var model
    @State private var stopping = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Sync").font(.headline)
            if let sync = model.sync {
                if let folder = sync.folderName {
                    Text(sync.problem ?? status(sync, folder)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if Device.isTouch == false, sync.problem == nil { text(sync.isInCloud ? "On your iPad or iPhone, open Settings in Luthier, then Library, and choose the same folder, “\(folder)” in iCloud Drive." : "On your iPad or iPhone, open Settings in Luthier, then Library, and choose the same folder.") }
                    HStack(spacing: 10) {
                        Button("Sync Now") { Task { await sync.sync() } }.pillOnTouch().disabled(sync.isRunning)
                        Button("Stop Syncing…") { stopping = true }.pillOnTouch()
                    }
                } else {
                    text("Keeps your books, your place in them, your words and your settings the same on your Mac, iPad and iPhone, through a folder in iCloud Drive.")
                    if Device.isTouch { text("Tap Choose Folder, go to Browse, then iCloud Drive, and open the “Luthier” folder there. If no other device has made one yet, open iCloud Drive itself.") }
                    if let problem = sync.problem { Text(problem).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    HStack(spacing: 10) {
                        if let drive = LibrarySync.iCloudDrive {
                            Button("Use iCloud Drive") { sync.choose(drive) }
                            ChooseSyncFolder("Other Folder…")
                        } else { ChooseSyncFolder().pillOnTouch() }
                    }
                }
            }
        }
        .alert("Stop syncing on this \(Device.name)?", isPresented: $stopping) {
            Button("Stop Syncing") { model.sync?.stop() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your books and words stay on this \(Device.name) and in the folder.") }
    }

    private func status(_ sync: LibrarySync, _ folder: String) -> String {
        if let f = sync.fetching { return String(localized: "Fetching \(f.done) of \(f.total) files from the “\(folder)” folder…") }
        if sync.missing > 0 { return String(localized: "Waiting for \(sync.missing) files to arrive in the “\(folder)” folder.") }
        guard let last = sync.last else { return String(localized: "Syncing through the “\(folder)” folder…") }
        return last.timeIntervalSinceNow > -60 ? String(localized: "On, through the “\(folder)” folder. Last synced just now.") : String(localized: "On, through the “\(folder)” folder. Last synced at \(last.formatted(date: .omitted, time: .shortened)).")
    }
    private func text(_ s: LocalizedStringKey) -> some View { Text(s).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}
