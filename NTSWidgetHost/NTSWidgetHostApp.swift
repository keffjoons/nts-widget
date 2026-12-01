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

        let service = RadioPlayerService.shared
        PlaybackControllerLocator.controller = service
        #if canImport(MediaPlayer)
        mediaControls = HostMediaControls(service: service)
        #else
        mediaControls = nil
        #endif
        #if canImport(AppKit)
        // LSUIElement hides the app from the Dock/Cmd-Tab; .accessory keeps it
        // eligible to handle WidgetKit App Intents without presenting UI.
        NSApplication.shared.setActivationPolicy(.accessory)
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
    private let logger = Logger(subsystem: "com.calebsmiler.NTSWidget", category: "WidgetActionURLHandler")
    private let controller: @MainActor () -> PlaybackControlling
    private let presentAirPlay: @MainActor () -> Void
    private let soundEffects: SoundEffectPlaying
    private let currentState: @MainActor () -> SharedPlayerState
    private let scheduleTunerLock: @MainActor (DispatchWorkItem) -> Void
    private var pendingTunerLock: DispatchWorkItem?

    /// Used by `NSApplicationDelegateAdaptor`: drives the host-owned player.
    override init() {
        controller = { RadioPlayerService.shared }
        soundEffects = HardwareSoundEffects.shared
        currentState = { RadioPlayerService.shared.state }
        scheduleTunerLock = Self.enqueueTunerLock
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
        currentState: @escaping @MainActor () -> SharedPlayerState = { .idle() },
        scheduleTunerLock: @escaping @MainActor (DispatchWorkItem) -> Void = WidgetActionURLHandler.enqueueTunerLock
    ) {
        self.controller = controller
        self.presentAirPlay = presentAirPlay
        self.soundEffects = soundEffects
        self.currentState = currentState
        self.scheduleTunerLock = scheduleTunerLock
        super.init()
    }

    private nonisolated static func enqueueTunerLock(_ work: DispatchWorkItem) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(35), execute: work)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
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
            let current = currentState()
            soundEffects.play(station.isLive ? .channelPress : .dialDetent)
            pendingTunerLock?.cancel()
            if current.currentStation == station && current.isPlaying {
                pendingTunerLock = nil
            } else {
                let lock = DispatchWorkItem { [soundEffects] in soundEffects.play(.tunerLock) }
                pendingTunerLock = lock
                scheduleTunerLock(lock)
            }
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
            if isPlaying {
                pendingTunerLock?.cancel()
                pendingTunerLock = nil
            }
            logger.log("widget link toggle")
            return Task { @MainActor in
                do {
                    _ = try await controller.togglePlayback()
                } catch {
                    logger.error("toggle failed error=\(error.localizedDescription, privacy: .public)")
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
/// Presents macOS's native per-player AirPlay route picker popover anchored at
/// the cursor when the user taps the widget's AirPlay icon. Binding the
/// `AVRoutePickerView` directly to the host's `AVPlayer` routes only NTS Radio
/// audio to the selected AirPlay speaker without switching system-wide macOS audio.
/// Borderless `NSPanel` subclass that can become key so `AVRoutePickerView`'s
/// native AirPlay popover stays open and accepts clicks.
private final class KeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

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
        position(panel, near: NSEvent.mouseLocation)

        panel.alphaValue = 1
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

    private func ensurePanel(for player: AVPlayer) -> NSPanel {
        if let panel, let pickerView {
            pickerView.player = player
            return panel
        }

        let size = NSSize(width: 40, height: 40)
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
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        let container = NSView(frame: NSRect(origin: .zero, size: size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor(calibratedWhite: 0.12, alpha: 0.96).cgColor
        container.layer?.cornerRadius = 10
        container.layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        container.layer?.borderWidth = 0.75

        let picker = AVRoutePickerView(frame: NSRect(x: 6, y: 6, width: 28, height: 28))
        picker.player = player
        picker.delegate = self
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.white, for: .normal)
        picker.setRoutePickerButtonColor(.white, for: .normalHighlighted)
        picker.setRoutePickerButtonColor(.systemBlue, for: .active)
        picker.setRoutePickerButtonColor(.systemBlue, for: .activeHighlighted)

        container.addSubview(picker)
        panel.contentView = container

        self.panel = panel
        self.pickerView = picker
        return panel
    }

    private func position(_ panel: NSPanel, near point: NSPoint) {
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = min(max(point.x - size.width / 2, bounds.minX + 8), bounds.maxX - size.width - 8)
        let y = min(max(point.y - size.height / 2, bounds.minY + 8), bounds.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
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
