import AVFoundation

/// 声の案内。音楽は止めずに、話している間だけ小さくする。
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private let prefs: Prefs

    init(_ p: Prefs) {
        prefs = p
        super.init()
        synth.delegate = self
    }

    func say(_ s: String) {
        guard prefs.voice else { return }
        let a = AVAudioSession.sharedInstance()
        try? a.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? a.setActive(true)
        let u = AVSpeechUtterance(string: s)
        u.voice = AVSpeechSynthesisVoice(language: "ja-JP")
        u.rate = AVSpeechUtteranceDefaultSpeechRate * Float(prefs.voiceRate)
        synth.speak(u)
        #if DEBUG
        DebugLog.add(s)
        #endif
    }

    func stop() { synth.stopSpeaking(at: .immediate) }

    private func finish() {
        guard !synth.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        DispatchQueue.main.async { self.finish() }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        DispatchQueue.main.async { self.finish() }
    }
}
