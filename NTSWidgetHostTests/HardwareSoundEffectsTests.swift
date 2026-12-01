import AVFoundation
import XCTest
@testable import NTSWidgetHost

final class HardwareSoundEffectsTests: XCTestCase {
    func testAllSixHostResourcesLoadAsAudioPlayers() throws {
        XCTAssertEqual(HardwareSoundCue.allCases.count, 6)
        for cue in HardwareSoundCue.allCases {
            let url = try XCTUnwrap(
                Bundle.main.url(forResource: cue.rawValue, withExtension: "caf", subdirectory: "SFX"),
                cue.rawValue
            )
            let player = try AVAudioPlayer(contentsOf: url)
            XCTAssertGreaterThan(player.duration, 0.04, cue.rawValue)
            XCTAssertLessThan(player.duration, 0.6, cue.rawValue)
        }
    }

    @MainActor
    func testPreferenceDefaultsToOnAndSuppressesPlaybackWhenTurnedOff() async throws {
        let suite = "HardwareSoundEffectsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var voices: [String: [RecordingVoice]] = [:]
        let player = HardwareSoundEffects(defaults: defaults, suppressPlayback: false) { url in
            let voice = RecordingVoice()
            voices[url.deletingPathExtension().lastPathComponent, default: []].append(voice)
            return voice
        }

        XCTAssertTrue(player.isEnabled)
        for cue in HardwareSoundCue.allCases {
            let pool = try XCTUnwrap(voices[cue.rawValue])
            XCTAssertEqual(pool.count, 2)
            for voice in pool {
                XCTAssertEqual(voice.prepareCalls, 1)
                XCTAssertEqual(voice.volume, cue == .tunerLock ? 0.26 : 0.50)
            }
        }

        let channelVoices = try XCTUnwrap(voices[HardwareSoundCue.channelPress.rawValue])
        defaults.set(false, forKey: AppConstants.sfxEnabledKey)
        player.play(.channelPress)
        XCTAssertFalse(player.isEnabled)
        XCTAssertEqual(channelVoices.map(\.playedAtTimes), [[], []])

        defaults.set(true, forKey: AppConstants.sfxEnabledKey)
        player.play(.channelPress)
        player.play(.channelPress)
        player.play(.channelPress)
        XCTAssertEqual(channelVoices.map(\.playedAtTimes), [[0, 0], [0]])
    }

    @MainActor
    func testHostedXCTestSuppressesVoicePreparationAndPlayback() async {
        XCTAssertNotNil(ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"])
        var createdVoiceCount = 0
        let player = HardwareSoundEffects { _ in
            createdVoiceCount += 1
            return RecordingVoice()
        }

        player.play(.tunerLock)

        XCTAssertEqual(createdVoiceCount, 0)
    }
}

@MainActor
final class WidgetActionSoundEffectsTests: XCTestCase {
    func testEveryWidgetActionPlaysItsMechanicalCueBeforePlayback() async {
        let cases: [(String, WidgetAction, Station?, Bool, HardwareSoundCue, Bool)] = [
            ("live start", .play(.nts1), nil, false, .channelPress, true),
            ("live stop", .play(.nts1), .nts1, true, .channelPress, false),
            ("live switch", .play(.nts2), .nts1, true, .channelPress, true),
            ("live resume", .play(.nts2), .nts2, false, .channelPress, true),
            ("mixtape start", .play(.poolside), nil, false, .dialDetent, true),
            ("mixtape stop", .play(.poolside), .poolside, true, .dialDetent, false),
            ("toggle play", .toggle, .nts1, false, .capPlay, false),
            ("toggle pause", .toggle, .nts1, true, .capPause, false),
            ("AirPlay", .airplay, nil, false, .airplayClick, false),
            ("volume up", .adjustVolume(.up), nil, false, .dialDetent, false),
            ("volume down", .adjustVolume(.down), nil, false, .dialDetent, false),
        ]

        for (name, action, station, isPlaying, click, expectsLock) in cases {
            var state = SharedPlayerState.idle()
            state.currentStation = station
            state.isPlaying = isPlaying
            let controller = MockPlaybackController(initialState: state)
            let sounds = RecordingSounds()
            var scheduled: [DispatchWorkItem] = []
            var airPlayCalls = 0
            let handler = WidgetActionURLHandler(
                controller: { controller },
                presentAirPlay: { airPlayCalls += 1 },
                soundEffects: sounds,
                currentState: { controller.currentState() },
                scheduleTunerLock: { scheduled.append($0) }
            )

            let playback = handler.perform(action)
            XCTAssertEqual(sounds.cues, [click], name)
            XCTAssertEqual(scheduled.count, expectsLock ? 1 : 0, name)
            XCTAssertTrue(controller.playedStations.isEmpty, name)
            XCTAssertEqual(controller.toggleCallCount, 0, name)
            XCTAssertTrue(controller.volumeDeltas.isEmpty, name)
            XCTAssertEqual(airPlayCalls, 0, name)

            await playback.value
            for work in scheduled { work.perform() }
            XCTAssertEqual(sounds.cues, expectsLock ? [click, .tunerLock] : [click], name)
        }
    }

    func testRapidSwitchAndPauseCancelStaleTunerLocks() async {
        let controller = MockPlaybackController()
        let sounds = RecordingSounds()
        var scheduled: [DispatchWorkItem] = []
        let handler = WidgetActionURLHandler(
            controller: { controller },
            soundEffects: sounds,
            currentState: { controller.currentState() },
            scheduleTunerLock: { scheduled.append($0) }
        )

        await handler.perform(.play(.nts1)).value
        await handler.perform(.play(.poolside)).value
        XCTAssertEqual(scheduled.map(\.isCancelled), [true, false])

        await handler.perform(.toggle).value
        XCTAssertEqual(scheduled.map(\.isCancelled), [true, true])
        for work in scheduled { work.perform() }
        XCTAssertEqual(sounds.cues, [.channelPress, .dialDetent, .capPause])
    }
}

@MainActor
private final class RecordingSounds: SoundEffectPlaying {
    private(set) var cues: [HardwareSoundCue] = []

    func play(_ cue: HardwareSoundCue) {
        cues.append(cue)
    }
}

@MainActor
private final class RecordingVoice: SoundEffectVoice {
    var currentTime: TimeInterval = 1
    var volume: Float = 1
    private(set) var prepareCalls = 0
    private(set) var playedAtTimes: [TimeInterval] = []

    func prepareToPlay() -> Bool {
        prepareCalls += 1
        return true
    }

    func play() -> Bool {
        playedAtTimes.append(currentTime)
        currentTime = 1
        return true
    }
}
