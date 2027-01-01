import Foundation
import Testing
@testable import LuthierCore

/// Two or three devices with a folder between them.
@MainActor private final class Devices {
    let root = FileManager.default.temporaryDirectory.appending(path: "luthier-sync-\(UUID().uuidString)")
    let folder: SyncFolder
    init() throws { folder = SyncFolder(root.appending(path: "shared")); try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: root) }
    func device(_ name: String) throws -> (Store, Syncer) {
        let s = try Store(folder: root.appending(path: name))
        return (s, Syncer(store: s, folder: folder, name: name))
    }
    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.url.path)) ?? []).sorted() }
}

private func book(_ title: String = "Alice", id: String? = nil) -> ImportedBook {
    var b = Book(title: title)
    if let id { b.id = id }
    b.author = "Carroll"
    return ImportedBook(book: b, pages: ["# One\nAlice saw a *rabbit* run.", "The rabbit had a watch.", "Alice fell down a well."], images: ["p.png": Data([1, 2, 3])], cover: Data([9]))
}

@MainActor @Test func everythingReachesTheOtherDevice() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (pad, padSync) = try d.device("iPad")
    try mac.add(book())
    var b = mac.books[0]; b.page = 2; b.offset = 4; b.lastRead = .now
    try mac.update(b)
    var t = Term(text: "rabbit", status: .seen); t.translation = "兔子"; t.tags = ["animal"]
    try mac.save(t)
    try mac.setPicture(Data([7, 7]), for: t)
    try mac.save(Mark(book: b.id, page: 2, offset: 0, length: 5, text: "The r"))
    try mac.addReading(book: b.id, seconds: 100, words: 50)
    _ = try await macSync.sync()
    let r = try await padSync.sync()
    #expect(r.missing == 0 && r.problem == nil)
    try mac.load()
    #expect(pad.books == mac.books)
    #expect(pad.books[0].page == 2 && pad.books[0].offset == 4)
    #expect(pad.text(of: b.id, page: 1) == mac.text(of: b.id, page: 1))
    #expect(pad.section(of: pad.books[0], page: 1) == mac.section(of: mac.books[0], page: 1))
    #expect(pad.chapters(of: b.id) == mac.chapters(of: b.id) && pad.cover(of: b.id) == Data([9]) && pad.image("p.png", in: b.id) == Data([1, 2, 3]))
    #expect(pad.coverage(of: b.id) == mac.coverage(of: b.id))
    #expect(pad.terms == mac.terms && pad.terms["rabbit"]?.translation == "兔子" && pad.picture(for: "rabbit") == Data([7, 7]))
    #expect(pad.marks(in: b.id) == mac.marks(in: b.id))
    #expect(pad.readingDays() == mac.readingDays())

    // Both read, and neither time is counted twice.
    try pad.addReading(book: b.id, seconds: 30, words: 10)
    try mac.addReading(book: b.id, seconds: 5, words: 1)
    for _ in 1...2 { _ = try await padSync.sync(); _ = try await macSync.sync() }
    _ = try await padSync.sync()
    #expect(mac.readingDays().map(\.seconds) == [135] && pad.readingDays().map(\.seconds) == [135])

    // Removing travels too, and what was removed stays away.
    try pad.delete(terms: ["rabbit"])
    try pad.delete(mark: pad.marks(in: b.id)[0].id)
    try pad.setPicture(nil, for: t)
    _ = try await padSync.sync(); _ = try await macSync.sync()
    #expect(mac.terms.isEmpty && mac.marks(in: b.id).isEmpty && mac.pictured.isEmpty)
    try mac.delete(book: b.id)
    _ = try await macSync.sync(); _ = try await padSync.sync(); _ = try await macSync.sync()
    #expect(pad.books.isEmpty && mac.books.isEmpty)
    #expect(!d.files.contains { $0.hasPrefix("book-") })
}

@MainActor @Test func openingAnOldPlaceLosesNothing() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (phone, phoneSync) = try d.device("iPhone")
    try mac.add(book())
    _ = try await macSync.sync(); _ = try await phoneSync.sync()
    var b = mac.books[0]; b.page = 3
    try mac.update(b)
    // The phone hasn't heard of it, and only opens the book. A new title there counts all the same.
    var p = phone.books[0]; p.lastRead = .now
    try phone.update(p)
    p.title = "Wonderland"
    try phone.update(p)
    _ = try await phoneSync.sync(); _ = try await macSync.sync(); _ = try await phoneSync.sync()
    for s in [mac, phone] { #expect(s.books[0].page == 3 && s.books[0].title == "Wonderland") }
    // Turning pages quickly saves the same place twice, from a copy of the book that is older.
    let copy = mac.books[0]
    for _ in 1...2 { var c = copy; c.page = 1; try mac.update(c) }
    #expect(mac.books[0].moved > copy.moved)
    // Read on both without a connection: the later one counts, and the other place is still told.
    b = mac.books[0]; b.page = 2; try mac.update(b)
    p = phone.books[0]; p.page = 1; try phone.update(p)
    _ = try await macSync.sync()
    let r = try await phoneSync.sync()
    #expect(phone.books[0].page == 1)
    #expect(r.places[b.id]?.page == 2 && r.places[b.id]?.device == "Mac")
}

@MainActor @Test func theSameBookAddedTwiceBecomesOne() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (pad, padSync) = try d.device("iPad"), (phone, phoneSync) = try d.device("iPhone")
    try mac.add(book(id: "BBB")); try pad.add(book(id: "AAA")); try phone.add(book(id: "CCC"))
    var b = mac.books[0]; b.page = 3; try mac.update(b)
    try mac.save(Mark(book: "BBB", page: 1, offset: 0, length: 3, text: "Ali"))
    try mac.addReading(book: "BBB", seconds: 60, words: 10)
    try pad.add(book("Other", id: "OTHER"))
    var renamed: [String: String] = [:]
    for _ in 1...3 { for s in [macSync, padSync, phoneSync] { renamed.merge(try await s.sync().renamed) { $1 } } }
    #expect(renamed == ["BBB": "AAA", "CCC": "AAA"])
    for s in [mac, pad, phone] {
        #expect(Set(s.books.map(\.id)) == ["AAA", "OTHER"])
        #expect(s.books.first { $0.id == "AAA" }?.page == 3)
        #expect(s.marks(in: "AAA").count == 1)
        #expect(s.text(of: "AAA", page: 2) == "The rabbit had a watch.")
        #expect(s.readingDays().map(\.seconds) == [60])
    }
    #expect(d.files.filter { $0.hasPrefix("book-") } == ["book-AAA.luthier", "book-OTHER.luthier"])
    // All three now hold exactly the same.
    let all = try [mac, pad, phone].map { try $0.snapshot(name: "") }
    for s in all { #expect(s.books == all[0].books && s.marks == all[0].marks && s.terms == all[0].terms) }
}

/// Three devices change things at random, sometimes without a connection, and must all end up with the same.
@MainActor @Test(arguments: 1...20) func devicesAlwaysAgree(seed: Int) async throws {
    var state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
    func random(_ n: Int) -> Int { state = state &* 6364136223846793005 &+ 1442695040888963407; return Int((state >> 33) % UInt64(n)) }
    let d = try Devices(), devices = try ["Mac", "iPad", "iPhone"].map { try d.device($0) }, words = ["rabbit", "watch", "well", "fell down", "saw"]
    for _ in 1...120 {
        let (s, sync) = devices[random(3)], b = s.books.isEmpty ? nil : s.books[random(s.books.count)]
        switch random(12) {
        case 0: if s.books.count < 3 { let i = book("Book \(random(3))", id: "ID\(random(1_000_000))"); if !s.books.contains(where: { $0.title == i.book.title }) { try s.add(i) } }
        case 1, 2: if var b { b.page = 1 + random(3); try s.update(b) }
        case 3: if var b { b.archived.toggle(); try s.update(b) }
        case 4: if let b, random(3) == 0 { try s.delete(book: b.id) }
        case 5: if let b { try s.save(Mark(book: b.id, page: 1 + random(3), offset: random(5), length: 2, text: "x")) }
        case 6: if let b, let m = s.marks(in: b.id).first { try s.delete(mark: m.id) }
        case 7: var t = Term(text: words[random(5)], status: .seen); t.translation = "\(random(100))"; try s.save(t)
        case 8: try s.delete(terms: [words[random(5)]])
        case 9: let t = Term(text: words[random(5)], status: .new); try s.setPicture(random(3) == 0 ? nil : Data([UInt8(random(250))]), for: t)
        default: #expect(try await sync.sync().problem == nil)
        }
    }
    for _ in 1...3 { for (_, sync) in devices { #expect(try await sync.sync().problem == nil) } }
    let all = try devices.map { try $0.0.snapshot(name: "") }
    for (n, s) in all.enumerated() {
        let live = { (x: SyncSnapshot) in x.books.filter { !$0.deleted } }, ids = Set(live(s).map(\.id))
        #expect(live(s) == live(all[0]))
        #expect(s.terms == all[0].terms)
        #expect(s.pictures == all[0].pictures)
        #expect(s.marks.filter { !$0.deleted && ids.contains($0.book) } == all[0].marks.filter { !$0.deleted && ids.contains($0.book) })
        #expect(devices[n].0.readingDays() == devices[0].0.readingDays())
        for b in devices[n].0.books { #expect(devices[n].0.text(of: b.id, page: 2) == "The rabbit had a watch.") }
    }
    let before = try d.folder.list().devices
    for (_, sync) in devices { _ = try await sync.sync() }
    #expect(try d.folder.list().devices == before)
}

/// A file that iCloud never delivers must not keep everything after it from syncing.
@MainActor @Test func aStuckFileIsGivenUp() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), phone = try Store(folder: d.root.appending(path: "iPhone"))
    try mac.add(book("One")); try mac.add(book("Two")); try mac.save(Term(text: "rabbit", status: .seen))
    _ = try await macSync.sync()
    var folder = d.folder; folder.patience = 1
    let phoneSync = Syncer(store: phone, folder: folder, name: "iPhone"), stuck = d.folder.url.appending(path: "book-\(mac.books[0].id).luthier")
    var progress: [Int] = []
    phoneSync.onProgress = { done, _ in progress.append(done) }
    let held = DispatchSemaphore(value: 0), ready = AsyncStream<Void>.makeStream()
    Thread.detachNewThread { NSFileCoordinator().coordinate(writingItemAt: stuck, options: .forReplacing, error: nil) { _ in ready.continuation.yield(); held.wait() } }
    for await _ in ready.stream { break }
    let r = try await phoneSync.sync()
    #expect(r.missing == 1 && phone.books.count == 1 && phone.terms["rabbit"] != nil)
    held.signal()
    #expect(try await phoneSync.sync().missing == 0 && phone.books.count == 2)
    #expect(progress.first == 0)
}

@MainActor @Test func aDeletedBookLeavesNoFile() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (phone, phoneSync) = try d.device("iPhone")
    try mac.add(book())
    _ = try await macSync.sync(); _ = try await phoneSync.sync()
    let file = "book-\(mac.books[0].id).luthier", content = try Data(contentsOf: d.folder.url.appending(path: file))
    try phone.delete(book: phone.books[0].id)
    _ = try await phoneSync.sync()
    #expect(!d.files.contains(file))
    // The Mac wrote it again before it heard of the deletion.
    try content.write(to: d.folder.url.appending(path: file))
    _ = try await macSync.sync()
    #expect(mac.books.isEmpty && !d.files.contains(file))
}

@MainActor @Test func aGuessNeverReplacesNotes() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (phone, phoneSync) = try d.device("iPhone")
    var t = Term(text: "rabbit", status: .new); t.translation = "兔子"
    try mac.save(t)
    try mac.save(Term(text: "well", status: .known)); try mac.delete(terms: ["well"])
    _ = try await macSync.sync()
    // Someone picks a level on the phone before setting up sync.
    try phone.addKnown(["rabbit", "well", "run"])
    _ = try await phoneSync.sync(); _ = try await macSync.sync()
    for s in [mac, phone] { #expect(s.terms["rabbit"]?.translation == "兔子" && s.terms["rabbit"]?.status == .new && s.terms["well"] == nil && s.terms["run"]?.status == .known) }
    // Asked for again, it does count.
    try mac.addKnown(["well"])
    _ = try await macSync.sync(); _ = try await phoneSync.sync()
    #expect(phone.terms["well"]?.status == .known)
}

@MainActor @Test func filesMayArriveLate() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (pad, padSync) = try d.device("iPad")
    try mac.add(book(id: "A"))
    let t = Term(text: "rabbit", status: .seen)
    try mac.setPicture(Data([5]), for: t)
    _ = try await macSync.sync()
    let away = d.root.appending(path: "away"), late = d.files.filter { !$0.hasPrefix("device-") }
    try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
    #expect(late.count == 2)
    for f in late { try FileManager.default.moveItem(at: d.folder.url.appending(path: f), to: away.appending(path: f)) }
    #expect(try await padSync.sync().missing == 2)
    #expect(pad.books.isEmpty && pad.terms["rabbit"] != nil)
    for f in late { try FileManager.default.moveItem(at: away.appending(path: f), to: d.folder.url.appending(path: f)) }
    #expect(try await padSync.sync().missing == 0)
    #expect(pad.books.count == 1 && pad.picture(for: "rabbit") == Data([5]))
    // A damaged file is reported and holds nothing else up.
    try Data([1, 2, 3]).write(to: d.folder.url.appending(path: "device-BROKEN.luthier"))
    try mac.save(Term(text: "watch", status: .seen))
    _ = try await macSync.sync()
    #expect(try await padSync.sync().problem != nil)
    #expect(pad.terms["watch"] != nil)
}

@MainActor @Test func nothingNewWritesNothing() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (_, padSync) = try d.device("iPad")
    try mac.add(book())
    for _ in 1...2 { _ = try await macSync.sync(); _ = try await padSync.sync() }
    let before = try d.folder.list().devices
    #expect(before.count == 2)
    for _ in 1...2 { _ = try await macSync.sync(); _ = try await padSync.sync() }
    // Started again.
    let (_, again) = try d.device("iPad")
    _ = try await again.sync()
    #expect(try d.folder.list().devices == before)
    #expect(!macSync.hasChanges)
    // Closing the app writes the last page.
    var b = mac.books[0]; b.page = 2; try mac.update(b)
    #expect(macSync.hasChanges)
    macSync.flush()
    let (phone, phoneSync) = try d.device("iPhone")
    _ = try await phoneSync.sync()
    #expect(phone.books[0].page == 2)
}

@MainActor @Test func languageTravels() async throws {
    let d = try Devices(), (mac, macSync) = try d.device("Mac"), (pad, padSync) = try d.device("iPad")
    try mac.add(book(id: "A"))
    _ = try await macSync.sync(); _ = try await padSync.sync()
    try mac.setLanguage(Language("fr"), of: mac.books[0])
    _ = try await macSync.sync(); _ = try await padSync.sync()
    #expect(pad.books[0].language.code == "fr" && pad.coverage(of: "A") == mac.coverage(of: "A"))
    let (phone, phoneSync) = try d.device("iPhone")
    _ = try await phoneSync.sync()
    #expect(phone.books[0].language.code == "fr" && phone.names(in: "A") == mac.names(in: "A"))
}

/// The settings of one device, in place of the system's.
@MainActor private final class Settings {
    var now: [String: String], complete: String?
    init(_ syncer: Syncer, _ values: [String: String] = [:], complete: String? = "web.") {
        now = values; self.complete = complete
        syncer.settings = { SyncSettingsValues(self.now, complete: self.complete) }
        syncer.onSettings = { for (k, v) in $0 { self.now[k] = v } }
        syncer.sharesSetting = { !$0.hasPrefix("future") }
    }
}

@MainActor @Test func settingsReachTheOtherDevices() async throws {
    let d = try Devices(), (_, macSync) = try d.device("Mac"), (_, padSync) = try d.device("iPad")
    let mac = Settings(macSync, ["theme": "sepia", "web.a": "A"]), pad = Settings(padSync, ["theme": "paper", "font": "Charter", "web.b": "B"])
    _ = try await macSync.sync()
    // One that joins takes over what is there, and adds what only it has.
    _ = try await padSync.sync(); _ = try await macSync.sync()
    let all = ["theme": "sepia", "font": "Charter", "web.a": "A", "web.b": "B"]
    #expect(pad.now == all && mac.now == all)
    // Later changes go both ways, and so does removing.
    pad.now["theme"] = "night"; pad.now["web.a"] = nil
    mac.now["font"] = "Georgia"
    _ = try await padSync.sync(); _ = try await macSync.sync(); _ = try await padSync.sync()
    let later = ["theme": "night", "font": "Georgia", "web.b": "B"]
    #expect(pad.now == later && mac.now == later)
    // Then there is nothing left to write.
    _ = try await macSync.sync()
    #expect(!macSync.hasChanges && !padSync.hasChanges)
    // A setting that is merely not there, as after the settings were lost, isn't taken for a change.
    mac.now = [:]; mac.complete = nil
    _ = try await macSync.sync(); _ = try await padSync.sync()
    #expect(pad.now == later)
}

@MainActor @Test func settingsWorkWithOtherVersions() async throws {
    let d = try Devices(), (_, macSync) = try d.device("Mac"), (pad, padSync) = try d.device("iPad")
    let phone = Settings(macSync, ["theme": "night"])
    // An older version writes and reads files without settings.
    try pad.add(book())
    _ = try await padSync.sync(); _ = try await macSync.sync()
    let r = try await padSync.sync()
    #expect(r.problem == nil && phone.now == ["theme": "night"])
    // What only a newer one knows is left for later.
    let known = Settings(padSync)
    phone.now["future.x"] = "1"
    _ = try await macSync.sync(); _ = try await padSync.sync()
    #expect(known.now == ["theme": "night"])
    var n = 0
    try pad.db.run("SELECT count(*) FROM shared_setting") { n = $0.int(0) }
    #expect(n == 1)
}
