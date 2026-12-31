@preconcurrency import AVFoundation

/// 声の案内。iPhone の声をそのまま鳴らすと音楽に負けるので、いったん音にして、大きくしてから鳴らす。
@MainActor
final class Voice: NSObject {
    private let synth = AVSpeechSynthesizer()
    private let prefs: Prefs
    private var queue: [String] = []
    private var busy = false
    /// 今の1文の番号。止めた後に遅れて届いた物を捨てる
    private var turn = 0
    private var samples: [Float] = []
    private var rate = 22050.0
    private var direct = false
    private var player: AVAudioPlayer?

    init(_ p: Prefs) {
        prefs = p
        super.init()
        #if DEBUG
        for v in Self.list() { DebugLog.add("声 \(Self.name(v)) \(v.identifier)") }
        #endif
        synth.delegate = self
        // 電話などで止められたら、途中の声は捨てる（古い案内を後から言わない）
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue else { return }
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    /// 最初の声は準備に数秒かかる。行き先を見ている間に済ませておく（音は出さない）
    func warm() {
        guard prefs.voice, !busy, Date().timeIntervalSince(warmed) > 15 else { return }
        warmed = Date()
        synth.write(utterance("はい")) { _ in }
    }
    private var warmed = Date.distantPast

    func say(_ s: String) {
        guard prefs.voice else { return }
        #if DEBUG
        DebugLog.add(s)
        #endif
        queue.append(s)
        if !busy { next() }
    }

    func stop() {
        turn += 1
        queue = []
        busy = false
        direct = false
        player?.stop(); player = nil
        synth.stopSpeaking(at: .immediate)
        release()
    }

    /// スマホに入っている日本語の声。きれいな順（プレミアム → 拡張 → 初めから入っている軽い声）
    static func list() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "ja-JP" && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted { ($0.quality.rawValue, $1.name) > ($1.quality.rawValue, $0.name) }
    }
    /// O-ren は、聞き比べて一番自然だった声（2026-12-29、実際に使っている人の感想）
    static func liked(_ v: AVSpeechSynthesisVoice) -> Bool { (v.name + v.identifier).lowercased().replacingOccurrences(of: "-", with: "").contains("oren") }
    static func name(_ v: AVSpeechSynthesisVoice) -> String {
        let n = v.name.replacingOccurrences(of: "（.*?）|\\(.*?\\)", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return n + (v.quality == .premium ? "（プレミアム）" : v.quality == .enhanced ? "（拡張）" : "（標準）")
    }
    /// 選んだ声が消されていたら、O-ren、無ければ一番きれいな声。軽い声しか無い時は、iPhone の決まりの声
    private static func pick(_ id: String) -> AVSpeechSynthesisVoice? {
        let l = list()
        if let v = l.first(where: { $0.identifier == id }) { return v }
        if let v = l.first(where: liked) ?? l.first(where: { $0.quality != .default }) { return v }
        return AVSpeechSynthesisVoice(language: "ja-JP")
    }

    private func utterance(_ s: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: s)
        u.voice = Self.pick(prefs.voiceId)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * Float(prefs.voiceRate)
        u.volume = 1
        return u
    }

    private func next() {
        guard !queue.isEmpty else { busy = false; release(); return }
        let s = queue.removeFirst()
        busy = true
        turn += 1
        samples = []
        let t = turn
        synth.write(utterance(s)) { [weak self] b in
            guard let b = b as? AVAudioPCMBuffer else { return }
            let x = Voice.floats(b), r = b.format.sampleRate
            DispatchQueue.main.async {
                guard let self, self.turn == t, self.player == nil, !self.direct else { return }
                if x.isEmpty { self.play(s, t) } else { self.samples += x; self.rate = r }
            }
        }
        watch(s, t, 0, 4)
    }

    /// 終わりの知らせが来ない時や、音にできない時も、黙ったままにしない。まだ届いている途中なら待つ（文が途中で切れるので）
    private func watch(_ s: String, _ t: Int, _ had: Int, _ wait: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.turn == t, self.player == nil, !self.direct else { return }
            if self.samples.count > had { self.watch(s, t, self.samples.count, 0.7) } else { self.play(s, t) }
        }
    }

    private func play(_ s: String, _ t: Int) {
        // 音楽はそのまま、か、話している間だけ小さく
        let a = AVAudioSession.sharedInstance()
        try? a.setCategory(.playback, mode: .default, options: prefs.duck ? [.duckOthers] : [.mixWithOthers])
        try? a.setActive(true)
        if !samples.isEmpty {
            let loud = Loud.up(samples, rate: rate, boost: Float(prefs.voiceBoost))
            #if DEBUG
            DebugLog.add(String(format: "音 \(s.prefix(8)) %.1f秒 %.3f→%.3f", Double(samples.count) / rate, Loud.rms(samples), Loud.rms(loud)))
            #endif
            if let p = try? AVAudioPlayer(data: Loud.wav(loud, rate: rate)) {
                p.delegate = self
                p.volume = 1
                player = p
                if p.play() {
                    if prefs.plainVoice { prefs.plainVoice = false }
                    // 終わりの知らせが来なくても、次の案内を止めない
                    DispatchQueue.main.asyncAfter(deadline: .now() + p.duration + 2) { [weak self] in
                        if let self, self.turn == t, self.player === p { self.done() }
                    }
                    return
                }
                player = nil
            }
        }
        #if DEBUG
        DebugLog.add("音にできず、そのまま話す：\(s)")
        #endif
        direct = true
        prefs.plainVoice = true
        synth.stopSpeaking(at: .immediate)
        synth.speak(utterance(s))
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            if let self, self.turn == t, self.direct { self.done() }
        }
    }

    private func done() {
        turn += 1        // この文は終わり。遅れて届いた知らせで、同じ事をもう一度言わない
        samples = []
        player = nil
        direct = false
        next()
    }

    /// 音楽の大きさを元に戻す。鳴り終わった直後は断られる事があるので、少し待ってもう一度
    private func release(_ again: Int = 3) {
        guard !busy else { return }
        do { try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) } catch {
            guard again > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.release(again - 1) }
        }
    }

    nonisolated private static func floats(_ b: AVAudioPCMBuffer) -> [Float] {
        let n = Int(b.frameLength), step = b.stride
        if let p = b.floatChannelData { return (0..<n).map { p[0][$0 * step] } }
        if let p = b.int16ChannelData { return (0..<n).map { Float(p[0][$0 * step]) / 32768 } }
        if let p = b.int32ChannelData { return (0..<n).map { Float(p[0][$0 * step]) / 2_147_483_648 } }
        return []
    }
}

extension Voice: AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { if self.player === p { self.done() } }
    }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        DispatchQueue.main.async { if self.direct { self.done() } }
    }
}
