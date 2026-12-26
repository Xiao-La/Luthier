import AVFoundation
import LuthierCore
import SwiftUI

/// Voices and speed for everything that is spoken.
enum Voice {
    static func available(for language: Language) -> [AVSpeechSynthesisVoice] {
        let code = language.code == "lzh" ? "zh" : language.code
        return AVSpeechSynthesisVoice.speechVoices().filter { $0.language.prefix { $0 != "-" } == code && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $1.language, $1.name) > ($1.quality.rawValue, $0.language, $0.name) }
    }
    /// Every language has a voice of its own.
    static func setting(for language: Language) -> String { language == .english ? "voice" : "voice." + language.code }
    private static func usual(for language: Language) -> AVSpeechSynthesisVoice? {
        let place = ["en": "en-GB", "zh-Hans": "zh-CN", "zh-Hant": "zh-TW", "lzh": "zh-CN", "pt": "pt-PT", "es": "es-ES", "fr": "fr-FR", "de": "de-DE", "nl": "nl-NL"][language.tag]
        let all = available(for: language), near = place.map { p in all.filter { $0.language == p } } ?? all
        return near.first { $0.quality != .default } ?? place.flatMap(AVSpeechSynthesisVoice.init(language:)) ?? all.first
    }
    /// Heard even when the phone is set to silent, and in the background.
    static func prepare() {
        #if !os(macOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }
    static func utterance(_ text: String, language: Language) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text), d = UserDefaults.standard
        u.voice = d.string(forKey: setting(for: language)).flatMap(AVSpeechSynthesisVoice.init(identifier:)) ?? usual(for: language)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * Float(d.object(forKey: "speechRate") as? Double ?? 0.9)
        return u
    }
}

/// Reads pages aloud and says which word it is at.
@MainActor @Observable
final class ReadAloud: NSObject, AVSpeechSynthesizerDelegate {
    private(set) var isOn = false
    /// The word being spoken, in the section.
    private(set) var range: NSRange?
    /// Goes up when a page has been read to its end.
    private(set) var finished = 0
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private var start = 0
    @ObservationIgnored private var current: AVSpeechUtterance?

    override init() { super.init(); synthesizer.delegate = self }

    func speak(_ text: String, from start: Int, language: Language) {
        Voice.prepare()
        // Same length, so positions still match: heading marks and pictures aren't read.
        let u = Voice.utterance(text.replacingOccurrences(of: "# ", with: "  ").replacingOccurrences(of: "\u{FFFC}", with: " "), language: language)
        current = u
        self.start = start
        isOn = true
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(u)
    }

    func stop() { current = nil; isOn = false; range = nil; synthesizer.stopSpeaking(at: .immediate) }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, willSpeakRangeOfSpeechString r: NSRange, utterance: AVSpeechUtterance) {
        MainActor.assumeIsolated { if utterance === current { range = NSRange(location: start + r.location, length: r.length) } }
    }
    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        MainActor.assumeIsolated { if utterance === current { range = nil; finished += 1 } }
    }
}

@MainActor final class Speaker {
    static let shared = Speaker()
    private let voice = AVSpeechSynthesizer()
    private var player: AVPlayer?
    func say(_ text: String, language: Language) { Voice.prepare(); voice.stopSpeaking(at: .immediate); voice.speak(Voice.utterance(text, language: language)) }
    func play(_ url: URL) { player = AVPlayer(url: url); player?.play() }
}
