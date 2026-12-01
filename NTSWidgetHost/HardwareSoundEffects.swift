import AVFoundation
import os

enum HardwareSoundCue: String, CaseIterable, Sendable {
    case channelPress = "channel_press"
    case dialDetent = "dial_detent"
    case capPlay = "cap_play"
    case capPause = "cap_pause"
    case airplayClick = "airplay_click"
    case tunerLock = "tuner_lock"
    case tunerLoop = "tuner_loop"
}

@MainActor
protocol SoundEffectPlaying {
    func play(_ cue: HardwareSoundCue)
    func playDialTurn(steps: Int)
    func stopDialTurn()
    func startTuningLoop()
    func stopTuningLoop(playLock: Bool)
}

struct NoopSoundEffects: SoundEffectPlaying {
    nonisolated init() {}

    func play(_ cue: HardwareSoundCue) {}
    func playDialTurn(steps: Int) {}
    func stopDialTurn() {}
    func startTuningLoop() {}
    func stopTuningLoop(playLock: Bool) {}
}

@MainActor
protocol SoundEffectVoice: AnyObject {
    var currentTime: TimeInterval { get set }
    var volume: Float { get set }
    var numberOfLoops: Int { get set }
    var isPlaying: Bool { get }
    func prepareToPlay() -> Bool
    func play() -> Bool
    func stop()
    func setVolume(_ volume: Float, fadeDuration duration: TimeInterval)
}

extension AVAudioPlayer: SoundEffectVoice {}

@MainActor
final class HardwareSoundEffects: SoundEffectPlaying {
    static let shared = HardwareSoundEffects()

    private struct VoicePool {
        let voices: [any SoundEffectVoice]
        var nextVoice = 0

        @MainActor
        mutating func play() -> Bool {
            let voice = voices[nextVoice]
            nextVoice = (nextVoice + 1) % voices.count
            voice.currentTime = 0
            return voice.play()
        }
    }

    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "HardwareSoundEffects")
    private let defaults: UserDefaults
    private let suppressPlayback: Bool
    private let sleep: @MainActor (TimeInterval) async throws -> Void
    private let dialTurnLeadDelay: TimeInterval
    private var voicePools: [HardwareSoundCue: VoicePool] = [:]
    private var tuningVoice: (any SoundEffectVoice)?
    private let tuningVolume: Float = 0.28
    nonisolated(unsafe) private var dialTurnTask: Task<Void, Never>?
    nonisolated(unsafe) private var watchdogTask: Task<Void, Never>?
    nonisolated(unsafe) private var fadeStopTask: Task<Void, Never>?

    var isEnabled: Bool {
        defaults.object(forKey: AppConstants.sfxEnabledKey) == nil
            || defaults.bool(forKey: AppConstants.sfxEnabledKey)
    }

    init(
        defaults: UserDefaults = .standard,
        suppressPlayback: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
        // Allow WidgetKit time to paint the new dial position before the first click.
        dialTurnLeadDelay: TimeInterval = 0.20,
        sleep: @escaping @MainActor (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
        makeVoice: (URL) throws -> any SoundEffectVoice = { try AVAudioPlayer(contentsOf: $0) }
    ) {
        self.defaults = defaults
        self.suppressPlayback = suppressPlayback
        self.dialTurnLeadDelay = dialTurnLeadDelay
        self.sleep = sleep
        guard !suppressPlayback else { return }

        for cue in HardwareSoundCue.allCases {
            guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "caf", subdirectory: "SFX") else {
                logger.error("missing cue=\(cue.rawValue, privacy: .public)")
                continue
            }

            var voices: [any SoundEffectVoice] = []
            let voiceCount: Int
            switch cue {
            case .tunerLoop: voiceCount = 1
            case .dialDetent: voiceCount = 4
            default: voiceCount = 2
            }
            for _ in 0..<voiceCount {
                do {
                    let voice = try makeVoice(url)
                    if cue == .tunerLoop {
                        voice.numberOfLoops = -1
                        voice.volume = 0
                    } else {
                        voice.volume = cue == .tunerLock ? 0.55 : 0.50
                    }
                    if !voice.prepareToPlay() {
                        logger.warning("could not prepare cue=\(cue.rawValue, privacy: .public)")
                    }
                    voices.append(voice)
                } catch {
                    logger.error("could not load cue=\(cue.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
            if cue == .tunerLoop {
                tuningVoice = voices.first
            } else if !voices.isEmpty {
                voicePools[cue] = VoicePool(voices: voices)
            }
        }
    }

    deinit {
        dialTurnTask?.cancel()
        watchdogTask?.cancel()
        fadeStopTask?.cancel()
    }

    func play(_ cue: HardwareSoundCue) {
        guard !suppressPlayback, isEnabled else { return }
        if voicePools[cue]?.play() == false {
            logger.error("could not play cue=\(cue.rawValue, privacy: .public)")
        }
    }

    func playDialTurn(steps: Int) {
        stopDialTurn()
        guard !suppressPlayback, isEnabled, steps > 0 else { return }

        let offsets = DialMotion.clickOffsets(forSteps: steps)
        if dialTurnLeadDelay <= 0 {
            play(.dialDetent)
            guard offsets.count > 1 else { return }
        }
        dialTurnTask = Task { [weak self, dialTurnLeadDelay, sleep] in
            do {
                try Task.checkCancellation()
                if dialTurnLeadDelay > 0 {
                    try await sleep(dialTurnLeadDelay)
                    try Task.checkCancellation()
                    self?.play(.dialDetent)
                }
                for (previous, next) in zip(offsets, offsets.dropFirst()) {
                    try await sleep(next - previous)
                    try Task.checkCancellation()
                    self?.play(.dialDetent)
                }
                self?.dialTurnTask = nil
            } catch {
                return
            }
        }
    }

    func stopDialTurn() {
        dialTurnTask?.cancel()
        dialTurnTask = nil
    }

    func startTuningLoop() {
        guard !suppressPlayback, isEnabled, let tuningVoice else { return }
        fadeStopTask?.cancel()
        fadeStopTask = nil
        watchdogTask?.cancel()

        if tuningVoice.isPlaying {
            tuningVoice.setVolume(tuningVolume, fadeDuration: 0.04)
        } else {
            tuningVoice.currentTime = 0
            tuningVoice.volume = 0
            guard tuningVoice.play() else {
                logger.error("could not play cue=tuner_loop")
                return
            }
            tuningVoice.setVolume(tuningVolume, fadeDuration: 0.06)
        }

        watchdogTask = Task { [weak self, sleep] in
            do {
                try await sleep(15)
                try Task.checkCancellation()
            } catch {
                return
            }
            self?.stopTuningLoop(playLock: false)
        }
    }

    func stopTuningLoop(playLock: Bool) {
        watchdogTask?.cancel()
        watchdogTask = nil
        fadeStopTask?.cancel()
        fadeStopTask = nil

        if let tuningVoice, tuningVoice.isPlaying {
            let duration = playLock ? 0.14 : 0.08
            tuningVoice.setVolume(0, fadeDuration: duration)
            fadeStopTask = Task { [weak self, sleep] in
                do {
                    try await sleep(duration)
                    try Task.checkCancellation()
                } catch {
                    return
                }
                self?.tuningVoice?.stop()
                self?.fadeStopTask = nil
            }
        }
        if playLock {
            play(.tunerLock)
        }
    }
}
