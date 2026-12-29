import Foundation
import Testing
@testable import LuthierCore

/// Forms of one word, such as a noun and its plural, are learned as one.
@MainActor private func library(_ forms: [String: String] = ["wands": "wand", "wanded": "wand", "glasses": "glass", "woods": "wood"]) throws -> Store {
    let s = try Store(folder: FileManager.default.temporaryDirectory.appending(path: "luthier-forms-\(UUID().uuidString)"))
    s.forms = forms
    return s
}

@MainActor @Test func formsShareTheirStatus() throws {
    let s = try library()
    try s.save(Term(text: "wands", status: .seen))
    // Met for the first time, the others are already known to be the same word.
    #expect(s.term(for: "wand")?.status == .seen && s.term(for: "wanded")?.status == .seen && s.terms.count == 1)
    #expect(s.otherForms(of: "wand") == ["wands"] && s.otherForms(of: "wanded") == ["wand", "wands"])
    var t = s.draft("wand", text: "wand", language: .english)
    #expect(t.status == .seen)
    t.translation = "魔杖"; t.status = .almost
    try s.save(t)
    #expect(s.terms["wands"]?.status == .almost && s.meaning(of: s.terms["wands"]!) == "魔杖")
    // Writing a note on one of them changes nothing for the others, now or after starting again.
    var n = s.terms["wands"]!
    n.tags = ["magic"]
    try s.save(n)
    #expect(s.terms["wand"]?.status == .almost)
    try s.load()
    #expect(s.terms["wand"]?.status == .almost && s.terms["wands"]?.status == .almost)
    // Forgetting the form marked last doesn't set the other one back.
    n.status = .learned
    try s.save(n); try s.delete(terms: ["wands"])
    #expect(s.terms["wand"]?.status == .learned)
    try s.load()
    #expect(s.terms["wand"]?.status == .learned && s.term(for: "wands")?.status == .learned)
}

@MainActor @Test func aBaseFormJoinsAWordToAnother() throws {
    let s = try library([:])
    try s.save([Term(text: "tug", status: .almost), Term(text: "tugged", status: .new)])
    #expect(s.terms["tug"]?.status == .almost)
    var t = s.terms["tugged"]!
    t.parent = "Tug"
    try s.save(t)
    #expect(s.terms["tugged"]?.status == .almost && s.terms["tug"]?.status == .almost)
    t = s.terms["tug"]!; t.status = .known
    try s.save(t)
    #expect(s.terms["tugged"]?.status == .known)
    // Two that name each other are still one word, not an endless search.
    t = s.terms["tug"]!; t.parent = "tugged"
    try s.save(t)
    #expect(s.otherForms(of: "tug") == ["tugged"] && s.otherForms(of: "tugged") == ["tug"])
}

@MainActor @Test func someFormsStandAlone() throws {
    let s = try library()
    // "Wood" the name says nothing about "woods".
    try s.save(Term(text: "wood", status: .ignored))
    #expect(s.term(for: "woods") == nil && s.otherForms(of: "woods").isEmpty)
    // Its own base form keeps a word apart.
    try s.save(Term(text: "glass", status: .known))
    var t = s.draft("glasses", text: "glasses", language: .english)
    #expect(t.status == .known)
    t.parent = "glasses"
    try s.save(t)
    t.status = .new
    try s.save(t)
    #expect(s.terms["glass"]?.status == .known && s.terms["glasses"]?.status == .new && s.otherForms(of: "glasses").isEmpty)
    // Ignoring one form leaves the others as they are.
    try s.save(Term(text: "wand", status: .seen)); try s.save(Term(text: "wands", status: .familiar)); try s.save(Term(text: "wands", status: .ignored))
    #expect(s.terms["wand"]?.status == .familiar && s.terms["wands"]?.status == .ignored)
    try s.load()
    #expect(s.terms["wand"]?.status == .familiar)
}

/// Every order of saving, removing and joining leaves the same picture as starting again.
@MainActor @Test func formsStayTheSameAfterStartingAgain() throws {
    let words = ["wand", "wands", "wanded", "glass", "glasses", "wood", "woods", "stick"]
    for seed in 1...30 {
        let s = try library()
        var n = UInt64(seed) &* 0x9E3779B97F4A7C15
        func random(_ limit: Int) -> Int { n ^= n << 13; n ^= n >> 7; n ^= n << 17; return Int(n % UInt64(limit)) }
        for step in 1...40 {
            let word = words[random(words.count)]
            switch random(5) {
            case 0: try s.delete(terms: [word])
            case 1: var t = s.draft(word, text: word, language: .english); t.parent = ["", "stick", "wand", word][random(4)]; try s.save(t)
            case 2: try s.addKnown([word])
            default: var t = s.draft(word, text: word, language: .english); t.status = Status.allCases[random(7)]; try s.save(t)
            }
            let before = s.terms.mapValues(\.status)
            try s.load()
            #expect(s.terms.mapValues(\.status) == before, "seed \(seed), step \(step)")
        }
    }
}
