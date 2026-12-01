import AVFoundation
import XCTest
@testable import NTSWidgetHost

final class HardwareSoundEffectsTests: XCTestCase {
    func testAllSevenHostResourcesLoadAsAudioPlayers() throws {
        XCTAssertEqual(HardwareSoundCue.allCases.count, 7)
        for cue in HardwareSoundCue.allCases {
            let url = try XCTUnwrap(
                Bundle.main.url(forResource: cue.rawValue, withExtension: "caf", subdirectory: "SFX"),
                cue.rawValue
            )
            let player = try AVAudioPlayer(contentsOf: url)
            let duration = cue == .tunerLoop ? 2.2...2.6 : 0.04...0.6
            XCTAssertTrue(duration.contains(player.duration), cue.rawValue)
        }
    }

    @MainActor
    func testPreferenceDefaultsToOnAndSuppressesPlaybackWhenTurnedOff() async throws {
        let suite = "HardwareSoundEffectsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var voices: [String: [RecordingVoice]] = [:]
        let player = HardwareSoundEffects(defaults: defaults, suppressPlayback: false, makeVoice: { url in
            let voice = RecordingVoice()
            voices[url.deletingPathExtension().lastPathComponent, default: []].append(voice)
            return voice
        })

        XCTAssertTrue(player.isEnabled)
        for cue in HardwareSoundCue.allCases {
            let pool = try XCTUnwrap(voices[cue.rawValue])
            switch cue {
            case .tunerLoop: XCTAssertEqual(pool.count, 1)
            case .dialDetent: XCTAssertEqual(pool.count, 4)
            default: XCTAssertEqual(pool.count, 2)
            }
            for voice in pool {
                XCTAssertEqual(voice.prepareCalls, 1)
                XCTAssertEqual(voice.numberOfLoops, cue == .tunerLoop ? -1 : 0)
                switch cue {
                case .tunerLoop: XCTAssertEqual(voice.volume, 0)
                case .tunerLock: XCTAssertEqual(voice.volume, 0.55)
                default: XCTAssertEqual(voice.volume, 0.50)
                }
            }
        }

        let channelVoices = try XCTUnwrap(voices[HardwareSoundCue.channelPress.rawValue])
        let tuningVoice = try XCTUnwrap(voices[HardwareSoundCue.tunerLoop.rawValue]?.first)
        let lockVoices = try XCTUnwrap(voices[HardwareSoundCue.tunerLock.rawValue])
        defaults.set(false, forKey: AppConstants.sfxEnabledKey)
        player.play(.channelPress)
        player.startTuningLoop()
        player.stopTuningLoop(playLock: true)
        XCTAssertFalse(player.isEnabled)
        XCTAssertEqual(channelVoices.map(\.playedAtTimes), [[], []])
        XCTAssertTrue(tuningVoice.playedAtTimes.isEmpty)
        XCTAssertEqual(lockVoices.map(\.playedAtTimes), [[], []])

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
        let player = HardwareSoundEffects(makeVoice: { _ in
            createdVoiceCount += 1
            return RecordingVoice()
        })

        player.play(.tunerLock)
        player.startTuningLoop()
        player.stopTuningLoop(playLock: true)

        XCTAssertEqual(createdVoiceCount, 0)
    }

    @MainActor
    func testLockPlaysAtFadeOutAndLoopStopsAfterFade() async throws {
        let (player, loop, lock, sleeper) = try makeTuningPlayer()
        defer { sleeper.finish() }

        player.startTuningLoop()
        await sleeper.drain(until: { sleeper.waits.count == 1 })
        XCTAssertEqual(sleeper.waits, [15])
        XCTAssertEqual(loop.playedAtTimes, [0])
        XCTAssertEqual(loop.playedAtVolumes, [0])
        XCTAssertEqual(loop.fades, [.init(volume: 0.28, duration: 0.06)])

        player.stopTuningLoop(playLock: true)
        XCTAssertEqual(lock.playedAtTimes, [0])
        XCTAssertEqual(loop.fades.last, .init(volume: 0, duration: 0.14))
        XCTAssertTrue(loop.isPlaying)
        await sleeper.drain(until: { sleeper.waits.count == 2 })
        XCTAssertEqual(sleeper.waits, [15, 0.14])
        sleeper.wake(1)
        await sleeper.drain(until: { !loop.isPlaying })
        XCTAssertEqual(loop.stopCalls, 1)
    }

    @MainActor
    func testRapidTuningKeepsItsPlaceAndResetsWatchdogAndPendingStop() async throws {
        let (player, loop, lock, sleeper) = try makeTuningPlayer()
        defer { sleeper.finish() }

        player.startTuningLoop()
        await sleeper.drain(until: { sleeper.waits.count == 1 })
        player.stopTuningLoop(playLock: false)
        await sleeper.drain(until: { sleeper.waits.count == 2 })
        XCTAssertEqual(sleeper.waits, [15, 0.08])
        XCTAssertEqual(loop.fades.last, .init(volume: 0, duration: 0.08))
        XCTAssertTrue(loop.isPlaying)

        loop.currentTime = 0.7
        player.startTuningLoop()
        await sleeper.drain(until: { sleeper.waits.count == 3 })
        player.startTuningLoop()
        await sleeper.drain(until: { sleeper.waits.count == 4 })
        XCTAssertEqual(loop.playedAtTimes, [0])
        XCTAssertEqual(loop.currentTime, 0.7)
        XCTAssertEqual(loop.fades.suffix(2), ArraySlice(repeating: .init(volume: 0.28, duration: 0.04), count: 2))

        sleeper.wake(0)
        sleeper.wake(1)
        sleeper.wake(2)
        await sleeper.drain(until: { sleeper.wokenCount == 3 })
        XCTAssertEqual(loop.stopCalls, 0)
        XCTAssertEqual(sleeper.waits, [15, 0.08, 15, 15])

        sleeper.wake(3)
        await sleeper.drain(until: { sleeper.waits.count == 5 })
        XCTAssertEqual(sleeper.waits, [15, 0.08, 15, 15, 0.08])
        XCTAssertEqual(loop.fades.last, .init(volume: 0, duration: 0.08))
        XCTAssertTrue(loop.isPlaying)
        sleeper.wake(4)
        await sleeper.drain(until: { !loop.isPlaying })
        XCTAssertEqual(loop.stopCalls, 1)
        XCTAssertTrue(lock.playedAtTimes.isEmpty)
    }

    @MainActor
    func testDialTurnWaitsForDefaultLeadBeforePlayingEveryDetent() async throws {
        let (player, voices, sleeper) = try makeDialPlayer()
        defer { sleeper.finish() }
        let offsets = DialMotion.clickOffsets(forSteps: 8)
        let waits = [0.20] + zip(offsets, offsets.dropFirst()).map { $1 - $0 }

        player.playDialTurn(steps: 8)
        await sleeper.drain { sleeper.waits.count == 1 }
        XCTAssertEqual(sleeper.waits, [0.20])
        XCTAssertEqual(voices.map(\.playedAtTimes), [[], [], [], []])

        for index in waits.indices {
            await sleeper.drain { sleeper.waits.count > index }
            XCTAssertEqual(sleeper.waits.last, waits[index])
            sleeper.wake(index)
        }
        await sleeper.drain { voices.last?.playedAtTimes.count == 2 }
        XCTAssertEqual(voices.map(\.playedAtTimes), [[0, 0], [0, 0], [0, 0], [0, 0]])
        XCTAssertEqual(sleeper.waits, waits)
    }

    @MainActor
    func testDialTurnPlaysFirstClickImmediatelyAndSchedulesEveryRemainingDetent() async throws {
        let (player, voices, sleeper) = try makeDialPlayer(leadDelay: 0)
        defer { sleeper.finish() }
        let offsets = DialMotion.clickOffsets(forSteps: 8)
        let waits = zip(offsets, offsets.dropFirst()).map { $1 - $0 }

        player.playDialTurn(steps: 0)
        XCTAssertEqual(voices.map(\.playedAtTimes), [[], [], [], []])
        player.playDialTurn(steps: 8)
        XCTAssertEqual(voices.map(\.playedAtTimes), [[0], [], [], []])
        XCTAssertTrue(sleeper.waits.isEmpty)
        for index in waits.indices {
            await sleeper.drain { sleeper.waits.count > index }
            XCTAssertEqual(sleeper.waits.last, waits[index])
            sleeper.wake(index)
        }
        await sleeper.drain { voices.last?.playedAtTimes.count == 2 }
        XCTAssertEqual(voices.map(\.playedAtTimes), [[0, 0], [0, 0], [0, 0], [0, 0]])
        XCTAssertEqual(sleeper.waits, waits)
    }

    @MainActor
    func testStoppingDuringLeadDropsEveryClickEvenWhenSleepReturns() async throws {
        let (player, voices, sleeper) = try makeDialPlayer()
        defer { sleeper.finish() }

        player.playDialTurn(steps: 8)
        await sleeper.drain { sleeper.waits.count == 1 }
        XCTAssertEqual(sleeper.waits, [0.20])
        player.stopDialTurn()
        sleeper.wake(0)
        await sleeper.drain { sleeper.wokenCount == 1 }
        XCTAssertEqual(sleeper.wokenCount, 1)
        XCTAssertEqual(voices.map(\.playedAtTimes), [[], [], [], []])
        XCTAssertEqual(sleeper.waits, [0.20])
    }

    @MainActor
    func testReplacingAndStoppingTurnDropsClicksEvenWhenOldSleepReturns() async throws {
        let (player, voices, sleeper) = try makeDialPlayer()
        defer { sleeper.finish() }

        player.playDialTurn(steps: 8)
        await sleeper.drain { sleeper.waits.count == 1 }
        player.playDialTurn(steps: 3)
        await sleeper.drain { sleeper.waits.count == 2 }
        XCTAssertEqual(sleeper.waits, [0.20, 0.20])
        sleeper.wake(0)
        await sleeper.drain { sleeper.wokenCount == 1 }
        XCTAssertEqual(sleeper.wokenCount, 1)
        XCTAssertEqual(voices.map(\.playedAtTimes), [[], [], [], []])

        sleeper.wake(1)
        await sleeper.drain { sleeper.waits.count == 3 }
        XCTAssertEqual(voices.map(\.playedAtTimes), [[0], [], [], []])
        let offsets = DialMotion.clickOffsets(forSteps: 3)
        let delta = try XCTUnwrap(offsets.dropFirst().first)
        XCTAssertEqual(sleeper.waits, [0.20, 0.20, delta])
        player.stopDialTurn()
        sleeper.wake(2)
        await sleeper.drain { sleeper.wokenCount == 3 }
        XCTAssertEqual(sleeper.wokenCount, 3)
        XCTAssertEqual(voices.map(\.playedAtTimes), [[0], [], [], []])
        XCTAssertEqual(voices.map(\.stopCalls), [0, 0, 0, 0])
    }

    @MainActor
    private func makeDialPlayer(leadDelay: TimeInterval? = nil) throws -> (HardwareSoundEffects, [RecordingVoice], SoundSleeper) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HardwareSoundEffectsTests.\(UUID())"))
        let sleeper = SoundSleeper()
        var voices: [RecordingVoice] = []
        func makeVoice(_ url: URL) -> RecordingVoice {
            let voice = RecordingVoice()
            if url.lastPathComponent == "dial_detent.caf" {
                voices.append(voice)
            }
            return voice
        }
        let player: HardwareSoundEffects
        if let leadDelay {
            player = HardwareSoundEffects(
                defaults: defaults, suppressPlayback: false, dialTurnLeadDelay: leadDelay,
                sleep: sleeper.sleep, makeVoice: makeVoice
            )
        } else {
            player = HardwareSoundEffects(defaults: defaults, suppressPlayback: false, sleep: sleeper.sleep, makeVoice: makeVoice)
        }
        return (player, voices, sleeper)
    }

    @MainActor
    private func makeTuningPlayer() throws -> (HardwareSoundEffects, RecordingVoice, RecordingVoice, SoundSleeper) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HardwareSoundEffectsTests.\(UUID())"))
        let loop = RecordingVoice()
        let lock = RecordingVoice()
        let sleeper = SoundSleeper()
        let player = HardwareSoundEffects(defaults: defaults, suppressPlayback: false, sleep: sleeper.sleep) { url in
            switch url.lastPathComponent {
            case "tuner_loop.caf": return loop
            case "tuner_lock.caf": return lock
            default: return RecordingVoice()
            }
        }
        return (player, loop, lock, sleeper)
    }
}

@MainActor
final class WidgetActionSoundEffectsTests: XCTestCase {
    func testWidgetHandlerPlaysItsOwnMechanicalCuesBeforePlayback() async {
        let cases: [(String, WidgetAction, Station?, Bool, HardwareSoundCue?)] = [
            ("live start", .play(.nts1), nil, false, .channelPress),
            ("live stop", .play(.nts1), .nts1, true, .channelPress),
            ("live switch", .play(.nts2), .nts1, true, .channelPress),
            ("live resume", .play(.nts2), .nts2, false, .channelPress),
            ("mixtape start", .play(.poolside), nil, false, nil),
            ("mixtape stop", .play(.poolside), .poolside, true, nil),
            ("toggle play", .toggle, .nts1, false, .capPlay),
            ("toggle pause", .toggle, .nts1, true, .capPause),
            ("AirPlay", .airplay, nil, false, .airplayClick),
            ("volume up", .adjustVolume(.up), nil, false, .dialDetent),
            ("volume down", .adjustVolume(.down), nil, false, .dialDetent),
        ]

        for (name, action, station, isPlaying, click) in cases {
            var state = SharedPlayerState.idle()
            state.currentStation = station
            state.isPlaying = isPlaying
            let controller = MockPlaybackController(initialState: state)
            let sounds = RecordingSounds()
            var airPlayCalls = 0
            let handler = WidgetActionURLHandler(
                controller: { controller },
                presentAirPlay: { airPlayCalls += 1 },
                soundEffects: sounds,
                currentState: { controller.currentState() }
            )

            let playback = handler.perform(action)
            let expected: [RecordingSounds.Event] = click.map { [.play($0)] } ?? []
            XCTAssertEqual(sounds.events, expected, name)
            XCTAssertTrue(controller.playedStations.isEmpty, name)
            XCTAssertEqual(controller.toggleCallCount, 0, name)
            XCTAssertTrue(controller.volumeDeltas.isEmpty, name)
            XCTAssertEqual(airPlayCalls, 0, name)

            await playback.value
            XCTAssertEqual(sounds.events, expected, name)
        }
    }

    func testWidgetMixtapeJumpAndLiveSwitchShareThePlayerSoundState() async {
        let sounds = RecordingSounds()
        let player = RadioPlayerService(
            engine: MockRadioPlaybackEngine(),
            stateStore: InMemorySharedPlayerStateStore(),
            widgetReloader: MockWidgetReloader(),
            metadataService: StubMetadataService(results: [.failure(URLError(.notConnectedToInternet))]),
            soundEffects: sounds
        )
        let handler = WidgetActionURLHandler(
            controller: { player },
            soundEffects: sounds,
            currentState: { player.currentState() }
        )

        await handler.perform(.play(.islandTime)).value
        XCTAssertEqual(sounds.events, [.turn(5), .start])
        await handler.perform(.play(.nts1)).value
        XCTAssertEqual(sounds.events.suffix(4), [.play(.channelPress), .stop(playLock: false), .stopDial, .start])
        await handler.perform(.toggle).value
        XCTAssertEqual(sounds.events.suffix(3), [.play(.capPause), .stopDial, .stop(playLock: false)])
    }
}

@MainActor
final class RecordingSounds: SoundEffectPlaying {
    enum Event: Equatable {
        case play(HardwareSoundCue)
        case turn(Int)
        case stopDial
        case start
        case stop(playLock: Bool)
    }

    private(set) var events: [Event] = []

    func play(_ cue: HardwareSoundCue) {
        events.append(.play(cue))
    }

    func playDialTurn(steps: Int) {
        events.append(.turn(steps))
    }

    func stopDialTurn() {
        events.append(.stopDial)
    }

    func startTuningLoop() {
        events.append(.start)
    }

    func stopTuningLoop(playLock: Bool) {
        events.append(.stop(playLock: playLock))
    }
}

@MainActor
private final class RecordingVoice: SoundEffectVoice {
    struct Fade: Equatable {
        let volume: Float
        let duration: TimeInterval
    }

    var currentTime: TimeInterval = 1
    var volume: Float = 1
    var numberOfLoops = 0
    private(set) var isPlaying = false
    private(set) var prepareCalls = 0
    private(set) var playedAtTimes: [TimeInterval] = []
    private(set) var playedAtVolumes: [Float] = []
    private(set) var fades: [Fade] = []
    private(set) var stopCalls = 0

    func prepareToPlay() -> Bool {
        prepareCalls += 1
        return true
    }

    func play() -> Bool {
        playedAtTimes.append(currentTime)
        playedAtVolumes.append(volume)
        isPlaying = true
        return true
    }

    func stop() {
        stopCalls += 1
        isPlaying = false
    }

    func setVolume(_ volume: Float, fadeDuration duration: TimeInterval) {
        self.volume = volume
        fades.append(.init(volume: volume, duration: duration))
    }
}

@MainActor
private final class SoundSleeper {
    private(set) var waits: [TimeInterval] = []
    private(set) var wokenCount = 0
    private var pending: [Int: CheckedContinuation<Void, Never>] = [:]
    private var finished = false

    // Ignore cancellation until woken to verify that a stale timer cannot
    // play a click or stop the new loop, even when its sleep has already returned.
    func sleep(_ duration: TimeInterval) async {
        guard !finished else { return }
        let index = waits.count
        waits.append(duration)
        await withCheckedContinuation { pending[index] = $0 }
        wokenCount += 1
    }

    func wake(_ index: Int) {
        pending.removeValue(forKey: index)?.resume()
    }

    func finish() {
        finished = true
        for continuation in pending.values {
            continuation.resume()
        }
        pending.removeAll()
    }

    func drain(until condition: () -> Bool) async {
        for _ in 0..<1_000 where !condition() {
            await Task.yield()
        }
    }
}
