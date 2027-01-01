@preconcurrency import AVFoundation

/// 声の案内。iPhone の声をそのまま鳴らすと音楽に負けるので、いったん音にして、大きくしてから鳴らす。
@MainActor
final class Voice: NSObject {
    private let synth = AVSpeechSynthesizer()
    private let prefs: Prefs
    private var queue: [(text: String, cue: [Cue], corner: Double?)] = []
    private var playingCorner: Double?
    private var directUtterance: AVSpeechUtterance?

    /// 次の角の案内に替わったら前の角の録音を取り消す。警報は残す。
    func synchronize(_ update: GuidanceTracker.Update?) {
        func expired(_ corner: Double?) -> Bool {
            update?.invalidatesVoice(at: corner) ?? (corner != nil)
        }
        queue.removeAll { expired($0.corner) }
        if expired(playingCorner) {
            let retained = queue
            stop()
            queue = retained
            next()
        }
    }
    private var pack: VoicePack?
    private(set) var busy = false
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
        #if DEBUG
        if ProcessInfo.processInfo.environment["DEMO_PACK"] != nil { demoPack() }
        #endif
        openPack()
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

    #if DEBUG
    /// 画面の試験用。本物の録音は公開の置き場所に入れないので、ピーという音で同じ形のファイルを作って読み込む
    private func demoPack() {
        let t = ["左", "右", "斜左", "斜右", "U", "直進"]
        let keys = ["300", "500", "1000", "先", "直", "次"].flatMap { a in t.map { a + $0 } } + ["寄左", "寄右", "始", "引", "オ", "近", "着", VoicePack.chat, VoicePack.chat, VoicePack.chat]
        let n = 24000
        var d = Loud.wav((0..<n * keys.count).map { 0.3 * sin(Float($0 % n) * 0.15) }, rate: 24000)
        guard var j = try? JSONEncoder().encode(VoicePack.Index(name: "試しの声", clips: keys.enumerated().map { .init(key: $1, from: $0 * n, count: n) })) else { return }
        if j.count % 2 == 1 { j.append(32) }
        d.append(contentsOf: Array("koe ".utf8)); withUnsafeBytes(of: UInt32(j.count).littleEndian) { d.append(contentsOf: $0) }; d.append(j)
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("demo.wav")
        try? d.write(to: u)
        DebugLog.add("読み込み \(load(u) ?? "失敗")")
    }
    #endif

    // MARK: 録音の声

    private static var packFile: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("koe.wav")
    }
    /// 読み込んだ声。無ければ、配る時に手で入れた声（かつに直接渡す IPA だけ。公開の置き場所の物には入っていない）
    private func openPack() {
        let own = (try? Data(contentsOf: Self.packFile)).flatMap { VoicePack($0) }
        pack = own ?? Bundle.main.url(forResource: "koe", withExtension: "wav").flatMap { try? Data(contentsOf: $0) }.flatMap { VoicePack($0) }
        prefs.packOwn = own != nil
        prefs.packName = pack?.name ?? ""
        prefs.packChat = pack?.has(VoicePack.chat) ?? false
        // 初めから入っている声は、初めの1回だけ自動で選ぶ
        if own == nil, pack != nil, !prefs.packMet { prefs.packMet = true; prefs.usePack = true }
        if pack == nil { prefs.usePack = false }
        #if DEBUG
        DebugLog.add("使える録音 \(prefs.packName) 読み込み\(prefs.packOwn) 使う\(prefs.usePack)")
        #endif
    }
    func load(_ u: URL) -> String? {
        let open = u.startAccessingSecurityScopedResource()
        defer { if open { u.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: u), let v = VoicePack(d), (try? d.write(to: Self.packFile, options: .atomic)) != nil else { return nil }
        openPack()
        prefs.usePack = true
        return v.name
    }
    func drop() {
        try? FileManager.default.removeItem(at: Self.packFile)
        openPack()
    }

    /// 案内の合間のひとりごと。案内が来たら、途中でもやめる
    func chatter(_ n: Int, within: Double = .infinity) {
        guard prefs.voice, prefs.usePack, !busy, let p = pack, let x = p.chatter(n, within: within) else { return }
        #if DEBUG
        DebugLog.add("ひとりごと \(x.count / Int(p.rate))秒")
        #endif
        busy = true
        chatting = true
        turn += 1
        samples = x
        taped = true
        rate = p.rate
        play("", turn)
    }
    private var chatting = false
    /// 今の音が録音の声か（大きくするやり方が違う）
    private var taped = false

    func say(_ s: String, _ cue: [Cue] = [], corner: Double? = nil) {
        guard prefs.voice else { return }
        if chatting { stop() }
        #if DEBUG
        DebugLog.add(s)
        #endif
        queue.append((s, cue, corner))
        if !busy { next() }
    }

    func stop() {
        turn += 1
        playingCorner = nil
        queue = []
        busy = false
        direct = false
        chatting = false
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
        playingCorner = nil
        guard !queue.isEmpty else { busy = false; release(); return }
        let (s, cue, corner) = queue.removeFirst()
        playingCorner = corner
        busy = true
        turn += 1
        samples = []
        taped = false
        let t = turn
        if prefs.usePack, let p = pack, let x = p.samples(cue) {
            #if DEBUG
            DebugLog.add("録音の声 \(cue.flatMap(\.keys).first ?? "")")
            #endif
            samples = x
            taped = true
            rate = p.rate
            play(s, t)
            return
        }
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
            let b = Float(prefs.voiceBoost), loud = taped ? Loud.clean(samples, rate: rate, boost: b) : Loud.up(samples, rate: rate, boost: b)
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
        if chatting { done(); return }
        direct = true
        prefs.plainVoice = true
        synth.stopSpeaking(at: .immediate)
        let utterance = self.utterance(s)
        directUtterance = utterance
        synth.speak(utterance)
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            if let self, self.turn == t, self.direct { self.done() }
        }
    }

    private func done() {
        turn += 1        // この文は終わり。遅れて届いた知らせで、同じ事をもう一度言わない
        samples = []
        player = nil
        direct = false
        chatting = false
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
        DispatchQueue.main.async { if self.direct, self.directUtterance === u { self.done() } }
    }
}
