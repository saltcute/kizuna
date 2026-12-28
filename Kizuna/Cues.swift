import AVFAudio
import UIKit

/// Spoken prompts and beeps. While calibrating the user looks at the monitor, or has their eyes
/// closed, so the screen alone can't guide them.
@MainActor
final class Cues {
    private let speech = AVSpeechSynthesizer()
    private let captured = Cues.tone(hertz: 880, seconds: 0.18)
    private let haptics = UINotificationFeedbackGenerator()

    func begin() {
        // Playback, so the prompts are heard with the ring switch on silent.
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, options: [.mixWithOthers, .duckOthers])
        try? audio.setActive(true)
        haptics.prepare()
    }

    func end() {
        speech.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func say(_ text: String) {
        // A new prompt makes the old one wrong.
        speech.stopSpeaking(at: .immediate)
        speech.speak(AVSpeechUtterance(string: text))
    }

    func beep() {
        captured?.currentTime = 0
        captured?.play()
        haptics.notificationOccurred(.success)
    }

    func fail() { haptics.notificationOccurred(.error) }

    /// A sine tone as an in-memory WAV file.
    private static func tone(hertz: Double, seconds: Double) -> AVAudioPlayer? {
        let rate = 44100.0
        let count = Int(rate * seconds)
        var wav = Data()
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(Data("RIFF".utf8))
        put(UInt32(36 + count * 2))
        wav.append(Data("WAVEfmt ".utf8))
        put(UInt32(16))
        put(UInt16(1))  // PCM
        put(UInt16(1))  // mono
        put(UInt32(rate))
        put(UInt32(rate) * 2)
        put(UInt16(2))
        put(UInt16(16))
        wav.append(Data("data".utf8))
        put(UInt32(count * 2))
        for i in 0..<count {
            // Fade both ends, or the tone clicks.
            let fade = min(1, Double(min(i, count - i)) / (rate * 0.01))
            put(Int16(sin(2 * .pi * hertz * Double(i) / rate) * fade * 0.5 * Double(Int16.max)))
        }
        return try? AVAudioPlayer(data: wav)
    }
}
