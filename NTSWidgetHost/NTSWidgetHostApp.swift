import SwiftUI
import os
#if canImport(AppKit)
import AppKit
#endif
#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(AVKit)
import AVKit
#endif
#if canImport(MediaPlayer)
import Combine
import MediaPlayer
#endif

enum FirstLaunchSetupPolicy {
    static func shouldPresentOnLaunch(isTest: Bool, skipEnv: Bool, receivedURL: Bool, hasShownBefore: Bool) -> Bool {
        shouldPresentOnReopen(isTest: isTest, skipEnv: skipEnv) && !receivedURL && !hasShownBefore
    }

    static func shouldPresentOnReopen(isTest: Bool, skipEnv: Bool) -> Bool {
        !isTest && !skipEnv
    }
}

@MainActor
@main
struct NTSWidgetHostApp: App {
    #if canImport(AppKit)
    // Receives the ntsradio:// URLs the widget's controls open. An
    // NSApplicationDelegate is used rather than SwiftUI's `onOpenURL` because
    // this app's only scene is `Settings`, which is not instantiated while the
    // app runs headless, so a scene-attached handler would never fire.
    @NSApplicationDelegateAdaptor(WidgetActionURLHandler.self) private var urlHandler
    #endif

    private let mediaControls: HostMediaControls?

    init() {
        let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "NTSWidgetHostApp")
        logger.log("host app init pid=\(ProcessInfo.processInfo.processIdentifier, privacy: .public)")

        // Hosted unit tests exercise injected services without touching the desktop widget.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            mediaControls = nil
            logger.log("host services skipped for XCTest")
            return
        }

        #if canImport(AppKit)
        // LSUIElement hides the app from the Dock/Cmd-Tab; .accessory keeps it
        // eligible to handle WidgetKit App Intents while running in the background.
        NSApplication.shared.setActivationPolicy(.accessory)
        #endif

        // A staged release shares the installed app's bundle ID. Keep its launch
        // check out of the widget's state file and the system Now Playing session.
        if ProcessInfo.processInfo.environment["NTS_RELEASE_SMOKE_TEST"] == "1" {
            mediaControls = nil
            logger.log("host services skipped for release launch check")
            return
        }

        let service = RadioPlayerService.shared
        PlaybackControllerLocator.controller = service
        #if canImport(MediaPlayer)
        mediaControls = HostMediaControls(service: service)
        #else
        mediaControls = nil
        #endif

        logger.log("host app ready controller=RadioPlayerService")
    }

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

#if canImport(AppKit)
/// Turns the widget's `ntsradio://` links into playback on the host-owned
/// player. See `WidgetAction` for why the widget uses links and not App Intents.
@MainActor
final class WidgetActionURLHandler: NSObject, NSApplicationDelegate {
    private static let didShowSetupKey = "didShowFirstLaunchSetup"

    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "WidgetActionURLHandler")
    private let controller: @MainActor () -> PlaybackControlling
    private let presentAirPlay: @MainActor () -> Void
    private let soundEffects: SoundEffectPlaying
    private let currentState: @MainActor () -> SharedPlayerState
    private let isTest = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    private let skipSetupPrompt = ProcessInfo.processInfo.environment["NTS_SKIP_SETUP_PROMPT"] == "1"
    private var receivedURLOnLaunch = false
    private var isPresentingSetupAlert = false

    /// Used by `NSApplicationDelegateAdaptor`: drives the host-owned player.
    override init() {
        controller = { RadioPlayerService.shared }
        soundEffects = HardwareSoundEffects.shared
        currentState = { RadioPlayerService.shared.state }
        #if canImport(AVKit)
        let presenter = AirPlayRoutePickerPresenter.shared
        presentAirPlay = {
            guard let player = RadioPlayerService.shared.routingPlayer else {
                return
            }
            presenter.present(for: player)
        }
        #else
        presentAirPlay = {}
        #endif
        super.init()
    }

    init(
        controller: @escaping @MainActor () -> PlaybackControlling,
        presentAirPlay: @escaping @MainActor () -> Void = {},
        soundEffects: SoundEffectPlaying = NoopSoundEffects(),
        currentState: @escaping @MainActor () -> SharedPlayerState = { .idle() }
    ) {
        self.controller = controller
        self.presentAirPlay = presentAirPlay
        self.soundEffects = soundEffects
        self.currentState = currentState
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, FirstLaunchSetupPolicy.shouldPresentOnLaunch(
                isTest: self.isTest,
                skipEnv: self.skipSetupPrompt,
                receivedURL: self.receivedURLOnLaunch,
                hasShownBefore: UserDefaults.standard.bool(forKey: Self.didShowSetupKey)
            ) else { return }

            self.presentSetupAlert()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !isPresentingSetupAlert,
              FirstLaunchSetupPolicy.shouldPresentOnReopen(isTest: isTest, skipEnv: skipSetupPrompt) else {
            return false
        }
        DispatchQueue.main.async { [weak self] in self?.presentSetupAlert() }
        return false
    }

    private func presentSetupAlert() {
        guard !isPresentingSetupAlert else { return }
        isPresentingSetupAlert = true
        defer { isPresentingSetupAlert = false }
        UserDefaults.standard.set(true, forKey: Self.didShowSetupKey)

        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "NTS Radio is ready"
        alert.informativeText = """
            1. Right-click anywhere on your Desktop.
            2. Choose “Edit Widgets…”
            3. Search for “NTS” and add Medium or Large.

            NTS Radio stays running quietly in the background with no Dock icon.
            """
        alert.addButton(withTitle: "Done")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        receivedURLOnLaunch = true
        for url in urls {
            guard let action = WidgetAction(url: url) else {
                logger.error("ignoring unrecognized url=\(url.absoluteString, privacy: .public)")
                continue
            }

            perform(action)
        }
    }

    /// Returns the task doing the work so tests can await it.
    @discardableResult
    func perform(_ action: WidgetAction) -> Task<Void, Never> {
        let controller = controller()

        switch action {
        case .play(let station):
            if station.isLive { soundEffects.play(.channelPress) }
            logger.log("widget link play station=\(station.rawValue, privacy: .public)")
            return Task { @MainActor in
                do {
                    _ = try await controller.play(station: station)
                } catch {
                    logger.error("play failed error=\(error.localizedDescription, privacy: .public)")
                }
            }
        case .toggle:
            let isPlaying = currentState().isPlaying
            soundEffects.play(isPlaying ? .capPause : .capPlay)
            logger.log("widget link toggle")
            return Task { @MainActor in
                do {
                    _ = try await controller.togglePlayback()
                } catch {
                    logger.error("toggle failed error=\(error.localizedDescription, privacy: .public)")
                }
            }
        case .toggleMixtape:
            let current = currentState()
            let mixtape = current.dialedMixtape.isLive ? .poolside : current.dialedMixtape
            let isMixtapePlaying = current.isPlaying && current.currentStation == mixtape
            soundEffects.play(isMixtapePlaying ? .capPause : .capPlay)
            logger.log("widget link toggleMixtape station=\(mixtape.rawValue, privacy: .public)")
            return Task { @MainActor in
                do {
                    _ = try await controller.play(station: mixtape)
                } catch {
                    logger.error("toggleMixtape failed error=\(error.localizedDescription, privacy: .public)")
                }
            }
        case .airplay:
            soundEffects.play(.airplayClick)
            logger.log("widget link airplay")
            return Task { @MainActor in
                self.presentAirPlay()
            }
        case .adjustVolume(let direction):
            soundEffects.play(.dialDetent)
            logger.log("widget link volume delta=\(direction.rawValue, privacy: .public)")
            return Task { @MainActor in
                _ = await controller.adjustVolume(delta: direction.delta)
            }
        }
    }
}

#if canImport(AVKit)
/// Borderless `NSPanel` subclass that can become key so `AVRoutePickerView`'s
/// native AirPlay popover stays open and accepts clicks.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Presents macOS's native AirPlay route picker at the cursor, routing the
/// host's `AVPlayer` independently of the system audio output.
@MainActor
final class AirPlayRoutePickerPresenter: NSObject, NSWindowDelegate {
    static let shared = AirPlayRoutePickerPresenter()

    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "AirPlayRoutePicker")
    private var panel: NSPanel?
    private var pickerView: AVRoutePickerView?
    private var isPresentingRoutes = false
    private var triggerWorkItem: DispatchWorkItem?

    func present(for player: AVPlayer) {
        logger.log("presenting AirPlay route picker")
        triggerWorkItem?.cancel()
        isPresentingRoutes = false

        let panel = ensurePanel(for: player)
        let cursor = NSEvent.mouseLocation
        panel.setFrameOrigin(NSPoint(x: cursor.x - panel.frame.width / 2, y: cursor.y - panel.frame.height / 2))

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        // Wait briefly for the accessory app activation and key-window
        // transition to settle before clicking AVRoutePickerView's button;
        // triggering on the same tick can dismiss the popover immediately.
        let trigger = DispatchWorkItem { [weak self] in
            self?.triggerPickerButton()
        }
        triggerWorkItem = trigger
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: trigger)
    }

    /// Prepares the anchor without ordering it onscreen or opening the picker.
    func ensurePanel(for player: AVPlayer) -> NSPanel {
        if let panel, let pickerView {
            pickerView.player = player
            return panel
        }

        let side = FaceplateLayout.airplayButtonSide
        let size = NSSize(width: side, height: side)
        let panel = KeyablePanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.alphaValue = 1
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        let container = NSView(frame: NSRect(origin: .zero, size: size))

        let picker = AVRoutePickerView(frame: NSRect(origin: .zero, size: size))
        picker.player = player
        picker.delegate = self
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.clear, for: .normal)
        picker.setRoutePickerButtonColor(.clear, for: .normalHighlighted)
        picker.setRoutePickerButtonColor(.clear, for: .active)
        picker.setRoutePickerButtonColor(.clear, for: .activeHighlighted)
        // Keep the button clickable and leave the window alpha at 1 for the native popover.
        picker.alphaValue = 0.001

        container.addSubview(picker)
        panel.contentView = container

        self.panel = panel
        self.pickerView = picker
        return panel
    }

    private func triggerPickerButton() {
        guard let pickerView, let button = findButton(in: pickerView) else {
            logger.error("could not locate AVRoutePickerView internal button")
            return
        }
        logger.log("triggering AVRoutePickerView button active=\(NSApp.isActive, privacy: .public) key=\(self.panel?.isKeyWindow ?? false, privacy: .public)")
        button.performClick(nil)
    }

    private func findButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton {
            return button
        }
        for subview in view.subviews {
            if let found = findButton(in: subview) {
                return found
            }
        }
        return nil
    }

    fileprivate func handlePopoverWillBegin() {
        logger.log("AirPlay popover opened")
        isPresentingRoutes = true
    }

    fileprivate func handlePopoverDidEnd() {
        logger.log("AirPlay popover closed")
        isPresentingRoutes = false
        triggerWorkItem?.cancel()
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        if !isPresentingRoutes {
            triggerWorkItem?.cancel()
            panel?.orderOut(nil)
        }
    }
}

extension AirPlayRoutePickerPresenter: @preconcurrency AVRoutePickerViewDelegate {
    func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        handlePopoverWillBegin()
    }

    func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        handlePopoverDidEnd()
    }
}
#endif
#endif

#if canImport(MediaPlayer)
@MainActor
private final class HostMediaControls {
    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "HostMediaControls")
    private weak var service: RadioPlayerService?
    private let commandCenter = MPRemoteCommandCenter.shared()

    private var toggleTarget: Any?
    private var playTarget: Any?
    private var pauseTarget: Any?
    private var nextTrackTarget: Any?
    private var previousTrackTarget: Any?
    private var stateObservation: AnyCancellable?

    init(service: RadioPlayerService) {
        self.service = service
        configureCommands()
        observeServiceState(service)
        updateNowPlayingInfo(with: service.currentState())
    }

    deinit {
        if let toggleTarget {
            commandCenter.togglePlayPauseCommand.removeTarget(toggleTarget)
        }

        if let playTarget {
            commandCenter.playCommand.removeTarget(playTarget)
        }

        if let pauseTarget {
            commandCenter.pauseCommand.removeTarget(pauseTarget)
        }

        if let nextTrackTarget {
            commandCenter.nextTrackCommand.removeTarget(nextTrackTarget)
        }

        if let previousTrackTarget {
            commandCenter.previousTrackCommand.removeTarget(previousTrackTarget)
        }
    }

    private func configureCommands() {
        commandCenter.togglePlayPauseCommand.isEnabled = true
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.nextTrackCommand.isEnabled = true
        commandCenter.previousTrackCommand.isEnabled = true

        toggleTarget = commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.handleToggle() ?? .commandFailed
        }
        playTarget = commandCenter.playCommand.addTarget { [weak self] _ in
            self?.handlePlay() ?? .commandFailed
        }
        pauseTarget = commandCenter.pauseCommand.addTarget { [weak self] _ in
            self?.handlePause() ?? .commandFailed
        }
        nextTrackTarget = commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            self?.handleNextTrack() ?? .commandFailed
        }
        previousTrackTarget = commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            self?.handlePreviousTrack() ?? .commandFailed
        }
    }

    private func observeServiceState(_ service: RadioPlayerService) {
        stateObservation = service.$state.sink { [weak self] state in
            self?.updateNowPlayingInfo(with: state)
        }
    }

    private func handleToggle() -> MPRemoteCommandHandlerStatus {
        guard let service else {
            return .noActionableNowPlayingItem
        }

        logger.log("received togglePlayPause command")
        Task { @MainActor in
            _ = try? await service.togglePlayback()
        }
        return .success
    }

    private func handlePlay() -> MPRemoteCommandHandlerStatus {
        guard let service else {
            return .noActionableNowPlayingItem
        }

        if service.currentState().isPlaying {
            return .success
        }

        logger.log("received play command")
        Task { @MainActor in
            _ = try? await service.togglePlayback()
        }
        return .success
    }

    private func handlePause() -> MPRemoteCommandHandlerStatus {
        guard let service else {
            return .noActionableNowPlayingItem
        }

        if !service.currentState().isPlaying {
            return .success
        }

        logger.log("received pause command")
        Task { @MainActor in
            _ = try? await service.togglePlayback()
        }
        return .success
    }

    private func handleNextTrack() -> MPRemoteCommandHandlerStatus {
        guard let service else {
            return .noActionableNowPlayingItem
        }

        logger.log("received nextTrack command")
        let targetStation = cycledStation(from: service.currentState().currentStation, direction: 1)
        Task { @MainActor in
            _ = try? await service.play(station: targetStation)
        }
        return .success
    }

    private func handlePreviousTrack() -> MPRemoteCommandHandlerStatus {
        guard let service else {
            return .noActionableNowPlayingItem
        }

        logger.log("received previousTrack command")
        let targetStation = cycledStation(from: service.currentState().currentStation, direction: -1)
        Task { @MainActor in
            _ = try? await service.play(station: targetStation)
        }
        return .success
    }

    private func cycledStation(from current: Station?, direction: Int) -> Station {
        let stations: [Station] = Station.allCases
        let currentIndex = stations.firstIndex(of: current ?? .nts1) ?? 0
        let shiftedIndex = (currentIndex + direction + stations.count) % stations.count
        return stations[shiftedIndex]
    }

    private func updateNowPlayingInfo(with state: SharedPlayerState) {
        let currentTitle = state.currentStation.flatMap(state.nowTitle(for:)) ?? ""

        var nowPlayingInfo: [String: Any] = [
            MPMediaItemPropertyArtist: "NTS Radio",
            MPMediaItemPropertyTitle: currentTitle.isEmpty ? "Live Radio" : currentTitle
        ]

        if let station = state.currentStation {
            nowPlayingInfo[MPMediaItemPropertyAlbumTitle] = station.displayName
        } else {
            nowPlayingInfo[MPMediaItemPropertyAlbumTitle] = "NTS"
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
        MPNowPlayingInfoCenter.default().playbackState = state.isPlaying ? .playing : .paused
    }
}
#endif
