import AVFoundation
import os

enum HardwareSoundCue: String, CaseIterable, Sendable {
    case channelPress = "channel_press"
    case dialDetent = "dial_detent"
    case capPlay = "cap_play"
    case capPause = "cap_pause"
    case airplayClick = "airplay_click"
    case tunerLock = "tuner_lock"
}

@MainActor
protocol SoundEffectPlaying {
    func play(_ cue: HardwareSoundCue)
}

struct NoopSoundEffects: SoundEffectPlaying {
    nonisolated init() {}

    func play(_ cue: HardwareSoundCue) {}
}

@MainActor
protocol SoundEffectVoice: AnyObject {
    var currentTime: TimeInterval { get set }
    var volume: Float { get set }
    func prepareToPlay() -> Bool
    func play() -> Bool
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
    private var voicePools: [HardwareSoundCue: VoicePool] = [:]

    var isEnabled: Bool {
        defaults.object(forKey: AppConstants.sfxEnabledKey) == nil
            || defaults.bool(forKey: AppConstants.sfxEnabledKey)
    }

    init(
        defaults: UserDefaults = .standard,
        suppressPlayback: Bool = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil,
        makeVoice: (URL) throws -> any SoundEffectVoice = { try AVAudioPlayer(contentsOf: $0) }
    ) {
        self.defaults = defaults
        self.suppressPlayback = suppressPlayback
        guard !suppressPlayback else { return }

        for cue in HardwareSoundCue.allCases {
            guard let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "caf", subdirectory: "SFX") else {
                logger.error("missing cue=\(cue.rawValue, privacy: .public)")
                continue
            }

            var voices: [any SoundEffectVoice] = []
            for _ in 0..<2 {
                do {
                    let voice = try makeVoice(url)
                    voice.volume = cue == .tunerLock ? 0.26 : 0.50
                    if !voice.prepareToPlay() {
                        logger.warning("could not prepare cue=\(cue.rawValue, privacy: .public)")
                    }
                    voices.append(voice)
                } catch {
                    logger.error("could not load cue=\(cue.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
            if !voices.isEmpty {
                voicePools[cue] = VoicePool(voices: voices)
            }
        }
    }

    func play(_ cue: HardwareSoundCue) {
        guard !suppressPlayback, isEnabled else { return }
        if voicePools[cue]?.play() == false {
            logger.error("could not play cue=\(cue.rawValue, privacy: .public)")
        }
    }
}
