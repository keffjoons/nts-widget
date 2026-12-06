import XCTest
@testable import NTSWidgetHost

final class SharedPlayerStateFileStoreTests: XCTestCase {
    private var fileURL: URL!

    override func setUpWithError() throws {
        fileURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
            .appendingPathComponent("sharedPlayerState.json", isDirectory: false)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: fileURL.deletingLastPathComponent())
    }

    func testMissingFileLoadsIdle() {
        let store = SharedPlayerStateFileStore(fileURL: fileURL)

        let state = store.load()

        XCTAssertNil(state.currentStation)
        XCTAssertFalse(state.isPlaying)
    }

    func testSaveCreatesIntermediateDirectories() {
        let store = SharedPlayerStateFileStore(fileURL: fileURL)

        store.save(.idle())

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    /// The host writes and the widget extension reads from a *separate
    /// process*, so a saved state must be readable by an independent store
    /// instance holding no in-memory cache.
    func testStateRoundTripsThroughAFreshStoreInstance() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let written = SharedPlayerState(
            currentStation: .nts2,
            isPlaying: true,
            statusText: "Playing NTS 2",
            lastError: nil,
            updatedAt: .now,
            nts1NowTitle: "Show One",
            nts2NowTitle: "Show Two",
            nts1Tracks: [RebroadcastTrack(artist: "First artist", title: "Opening", start: start, end: nil)],
            nts2Tracks: [RebroadcastTrack(artist: "Second artist", title: "Finale", start: start, end: start + 60)],
            metadataUpdatedAt: .now
        )

        SharedPlayerStateFileStore(fileURL: fileURL).save(written)
        let read = SharedPlayerStateFileStore(fileURL: fileURL).load()

        XCTAssertEqual(read.currentStation, .nts2)
        XCTAssertTrue(read.isPlaying)
        XCTAssertEqual(read.statusText, "Playing NTS 2")
        XCTAssertEqual(read.nts1NowTitle, "Show One")
        XCTAssertEqual(read.nts2NowTitle, "Show Two")
        XCTAssertEqual(read.tracks(for: .nts1), written.nts1Tracks)
        XCTAssertEqual(read.tracks(for: .nts2), written.nts2Tracks)
        XCTAssertTrue(read.tracks(for: .poolside).isEmpty)
        XCTAssertEqual(read.activeTrack(for: .nts2, at: start), written.nts2Tracks.first)
        XCTAssertEqual(read.activeTrack(for: .nts2, at: start + 239), written.nts2Tracks.first)
        XCTAssertNil(read.activeTrack(for: .nts2, at: start + 240))
    }

    func testCorruptFileLoadsIdleRatherThanCrashing() throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data("not json".utf8).write(to: fileURL)

        let state = SharedPlayerStateFileStore(fileURL: fileURL).load()

        XCTAssertFalse(state.isPlaying)
        XCTAssertNil(state.currentStation)
    }

    /// Both processes must resolve the same absolute path: the sandboxed widget
    /// extension can only reach its own container, so that container is where
    /// the shared file lives. The path must be built from the real home rather
    /// than `NSHomeDirectory()`, which is already container-relative inside the
    /// extension and would otherwise nest a second container path.
    func testDefaultLocationIsInsideTheWidgetExtensionContainer() {
        let path = SharedPlayerStateFileStore.defaultFileURL().path

        XCTAssertTrue(path.hasSuffix(
            "Library/Containers/com.calebsmiler.NTSWidget.NTSWidgetExtension"
            + "/Data/Library/Application Support/NTSWidgetHost/sharedPlayerState.json"
        ), path)
        // A doubled container segment would mean the home was resolved from a
        // sandbox-redirected API.
        XCTAssertEqual(path.components(separatedBy: "/Library/Containers/").count, 2, path)
        XCTAssertFalse(path.contains("/Group Containers/"), path)
    }

    /// A state file written before volume, the dial, or marquee deferral must still
    /// load rather than failing to decode and resetting the widget to idle.
    func testLegacyFileDecodesWithDefaults() throws {
        try writeJSON("""
        {"currentStation":"nts2","isPlaying":false,"statusText":"Paused","updatedAt":0,"nts1NowTitle":"Show One"}
        """)

        let state = SharedPlayerStateFileStore(fileURL: fileURL).load()

        XCTAssertEqual(state.currentStation, .nts2)
        XCTAssertEqual(state.statusText, "Paused")
        XCTAssertEqual(state.nts1NowTitle, "Show One")
        XCTAssertEqual(state.volume, SharedPlayerState.defaultVolume, accuracy: 0.0001)
        XCTAssertEqual(state.dialedMixtape, .poolside)
        XCTAssertEqual(state.dialStepOffset, 0)
        XCTAssertEqual(state.lastDialTurnSteps, 0)
        XCTAssertFalse(state.deferMarquee)
        XCTAssertTrue(state.nts1Tracks.isEmpty)
        XCTAssertTrue(state.nts2Tracks.isEmpty)
    }

    func testOutOfRangeVolumeIsClampedOnDecode() throws {
        try writeJSON("""
        {"isPlaying":false,"statusText":"Paused","updatedAt":0,"volume":3.5,"dialedMixtape":"sweat"}
        """)
        let legacy = SharedPlayerStateFileStore(fileURL: fileURL).load()
        XCTAssertEqual(legacy.volume, 1.0, accuracy: 0.0001)
        XCTAssertEqual(legacy.dialedMixtape, .sweat)
        XCTAssertEqual(legacy.dialStepOffset, 11)
        XCTAssertEqual(legacy.lastDialTurnSteps, 0)

        try writeJSON("""
        {"isPlaying":false,"statusText":"Paused","updatedAt":0,"volume":-2}
        """)
        XCTAssertEqual(SharedPlayerStateFileStore(fileURL: fileURL).load().volume, 0.0, accuracy: 0.0001)
    }

    func testVolumeDialAndMarqueeDeferralRoundTripThroughAFreshStoreInstance() {
        var written = SharedPlayerState.idle()
        written.volume = 0.3
        written.deferMarquee = true
        written.dialedMixtape = .fieldRecordings
        written.dialStepOffset = -1
        written.lastDialTurnSteps = 3

        SharedPlayerStateFileStore(fileURL: fileURL).save(written)

        let loaded = SharedPlayerStateFileStore(fileURL: fileURL).load()
        XCTAssertEqual(loaded.volume, 0.3, accuracy: 0.0001)
        XCTAssertTrue(loaded.deferMarquee)
        XCTAssertEqual(loaded.dialedMixtape, .fieldRecordings)
        XCTAssertEqual(loaded.dialStepOffset, -1)
        XCTAssertEqual(loaded.lastDialTurnSteps, 3)
    }

    func testClampedVolume() {
        XCTAssertEqual(SharedPlayerState.clampedVolume(0.42), 0.42, accuracy: 0.0001)
        XCTAssertEqual(SharedPlayerState.clampedVolume(-0.1), 0.0)
        XCTAssertEqual(SharedPlayerState.clampedVolume(1.7), 1.0)
        XCTAssertEqual(SharedPlayerState.clampedVolume(.nan), SharedPlayerState.defaultVolume, accuracy: 0.0001)
        XCTAssertEqual(SharedPlayerState.idle().volume, SharedPlayerState.defaultVolume, accuracy: 0.0001)
    }

    private func writeJSON(_ json: String) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try Data(json.utf8).write(to: fileURL)
    }
}
