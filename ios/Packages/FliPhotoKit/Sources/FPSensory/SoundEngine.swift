import AVFoundation
import Foundation

/// The book's sounds (Android `BookSoundEngine`), low latency through `AVAudioEngine`.
///
/// A page turn is two sounds so the landing can sit exactly on the frame the page lands:
/// ``playPageLift(flight:gain:)`` when the page leaves the stack and ``playPageLand(strength:)``
/// when it comes down. Each has three takes that alternate with a little pitch and level
/// variation (``SoundTakePicker``).
///
/// Six voices (player → varispeed → mixer), like Android's six streams; the oldest voice is
/// stolen when all are busy. Rate changes speed and pitch together, as `SoundPool` does.
///
/// Audio session: see ``SessionPolicy``. Never interrupts other apps' audio. Session
/// configuration and engine startup happen on a dedicated serial background queue so the main
/// thread never blocks on `AVAudioSession`.
@MainActor
public final class SoundEngine {

    /// The thud is this far into the close sample: start ``playBookClose()`` this much before the
    /// cover meets the block (Android `BookCloseLeadMs` = 35).
    public nonisolated static let bookCloseLead: TimeInterval = 0.035

    public enum SessionPolicy: Sendable {
        /// `.ambient`: mixes with other audio, follows the volume buttons, and is silenced by the
        /// Ring/Silent switch like every iOS UI sound. Default.
        case ambient
        /// `.playback` + `.mixWithOthers`: mixes with other audio and plays even with the switch on
        /// silent, like Android's media stream.
        case playbackMixing
    }

    public var isEnabled = true

    /// Every decision, before it is played (or dropped because sound is off). Debug / tests.
    public var onPlay: ((SoundPlay, _ played: Bool) -> Void)?

    public let sessionPolicy: SessionPolicy
    public nonisolated static let voiceCount = 6

    private var picker = SoundTakePicker()
    private var rng = SystemRandomNumberGenerator()
    private let backend: AudioBackend

    public init(sessionPolicy: SessionPolicy = .ambient, bundle: Bundle? = nil) {
        self.sessionPolicy = sessionPolicy
        self.backend = AudioBackend(sessionPolicy: sessionPolicy, bundle: bundle ?? .module)
    }

    // MARK: Public API

    /// Decodes the samples and starts the engine on a background queue. Cheap (≈ 150 KB of PCM);
    /// call at launch so the first page turn is not late. Safe to call again.
    public func preload() {
        backend.preload()
    }

    /// A page leaves the stack. Call when the turn is committed (released toward the other side,
    /// tap, programmatic turn), not while the page is merely held.
    /// - Parameters:
    ///   - flight: seconds the page will be in the air; the swish is stretched a little to fit.
    ///   - gain: 0...1. Pass ~0.55 for the pages of a riffle after the first.
    public func playPageLift(flight: TimeInterval = 0.300, gain: Double = 1) {
        play(picker.lift(flight: flight, gain: gain, using: &rng))
    }

    /// A page lands. Call on the frame the page comes to rest.
    /// - Parameter strength: 0...1 from the landing speed (FPPhysics `BookMotion.landStrength`).
    public func playPageLand(strength: Double = 0.7) {
        play(picker.land(strength: strength, now: ProcessInfo.processInfo.systemUptime, using: &rng))
    }

    /// Hardcover opening.
    public func playBookOpen() { play(SoundTakePicker.bookOpen(using: &rng)) }

    /// Hardcover closing. Call ``bookCloseLead`` before the cover lands.
    public func playBookClose() { play(SoundTakePicker.bookClose(using: &rng)) }

    /// A photo leaving for the bin.
    public func playDelete() { play(SoundTakePicker.trashWhoosh(using: &rng)) }

    /// Stops everything and releases the audio hardware (e.g. when the app goes to background).
    public func suspend() {
        backend.suspend()
    }

    // MARK: Playback

    private func play(_ decision: SoundPlay) {
        guard isEnabled else {
            onPlay?(decision, false)
            return
        }
        backend.play(decision)
        onPlay?(decision, true)
    }

    /// FPSensory's resource bundle (the samples).
    nonisolated static var resourceBundle: Bundle { .module }

    /// Decodes one sample to PCM (nil if missing). Internal for tests.
    nonisolated static func decode(_ effect: SoundEffect, bundle: Bundle) -> AVAudioPCMBuffer? {
        guard let url = bundle.url(forResource: effect.resourceName, withExtension: "wav"),
              let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { return nil }
        do { try file.read(into: buffer) } catch { return nil }
        return buffer
    }
}

/// Owns `AVAudioSession`, `AVAudioEngine`, decoded buffers and voice nodes exclusively on a serial
/// background queue so audio hardware work never stalls the main thread.
private final class AudioBackend: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.fliphoto.sound", qos: .userInitiated)
    private let sessionPolicy: SoundEngine.SessionPolicy
    private let bundle: Bundle
    private var buffers: [SoundEffect: AVAudioPCMBuffer] = [:]
    private var loaded = false
    private let engine = AVAudioEngine()
    private var voices: [Voice] = []
    private var nextVoice = 0
    private var wired = false
    private var observers: [NSObjectProtocol] = []

    private struct Voice {
        let player = AVAudioPlayerNode()
        let varispeed = AVAudioUnitVarispeed()
    }

    init(sessionPolicy: SoundEngine.SessionPolicy, bundle: Bundle) {
        self.sessionPolicy = sessionPolicy
        self.bundle = bundle
    }

    deinit {
        let center = NotificationCenter.default
        for observer in observers { center.removeObserver(observer) }
    }

    func preload() {
        queue.async { [weak self] in
            guard let self else { return }
            self.loadBuffers()
            _ = self.startIfNeeded()
        }
    }

    func play(_ decision: SoundPlay) {
        queue.async { [weak self] in
            guard let self else { return }
            self.loadBuffers()
            guard let buffer = self.buffers[decision.effect], self.startIfNeeded() else { return }
            let voice = self.voices[self.nextVoice]
            self.nextVoice = (self.nextVoice + 1) % self.voices.count
            voice.player.stop() // steal the oldest
            voice.varispeed.rate = Float(decision.rate)
            voice.player.volume = Float(decision.volume)
            voice.player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            voice.player.play()
        }
    }

    func suspend() {
        queue.async { [weak self] in
            guard let self else { return }
            self.voices.forEach { $0.player.stop() }
            self.engine.stop()
        }
    }

    private func loadBuffers() {
        guard !loaded else { return }
        loaded = true
        for effect in SoundEffect.allCases {
            if let buffer = SoundEngine.decode(effect, bundle: bundle) { buffers[effect] = buffer }
        }
    }

    private func startIfNeeded() -> Bool {
        if !wired {
            wired = true
            configureSession()
            let format = buffers.values.first?.format
            for _ in 0..<SoundEngine.voiceCount {
                let v = Voice()
                engine.attach(v.player)
                engine.attach(v.varispeed)
                engine.connect(v.player, to: v.varispeed, format: format)
                engine.connect(v.varispeed, to: engine.mainMixerNode, format: format)
                voices.append(v)
            }
            observe()
        }
        if engine.isRunning { return true }
        engine.prepare()
        do {
            try engine.start()
            return true
        } catch {
            return false
        }
    }

    private func configureSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        switch sessionPolicy {
        case .ambient:
            try? session.setCategory(.ambient, mode: .default, options: [])
        case .playbackMixing:
            try? session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        }
        try? session.setActive(true)
        #endif
    }

    private func observe() {
        let center = NotificationCenter.default
        // Output route / sample rate changed: the engine stops itself; restart on next play.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async { [weak self] in
                self?.voices.forEach { $0.player.stop() }
            }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            guard ended, let self else { return }
            self.queue.async { [weak self] in
                guard let self else { return }
                try? AVAudioSession.sharedInstance().setActive(true)
                _ = self.startIfNeeded()
            }
        })
        #endif
    }
}
