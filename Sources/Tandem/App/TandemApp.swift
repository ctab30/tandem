import AppKit
import AVFoundation
import Combine
import SwiftUI

public extension Notification.Name {
    static let tandemSettingsPopoverClosed = Notification.Name("com.ctab.tandem.settingsPopoverClosed")
    static let tandemOpenSettingsPopover = Notification.Name("com.ctab.tandem.openSettingsPopover")
}

@MainActor
public final class TandemAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables: Set<AnyCancellable> = []
    private var memTimer: Task<Void, Never>?
    private var appBeforePopover: NSRunningApplication?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let state = AppState.shared

        setupMenuBarAndPopover()
        HUDOverlayController.shared.start(appState: state)
        HUDOverlayController.shared.onReplyHoverChanged = { paused in
            AppState.shared.setReplyHoverPaused(paused)
        }
        StatusPillController.shared.start(appState: state)

        WakeAndSTTManager.shared.onCommandReady = { command, fromOpenSession in
            TandemOrchestrator.shared.handleUserCommand(command, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSteeringNote = { note, fromOpenSession in
            TandemOrchestrator.shared.injectSteeringNote(note, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSpeculativeTarget = { target in
            TandemOrchestrator.shared.handleSpeculativeTarget(target)
        }
        WakeAndSTTManager.shared.onSpeculativeDraftReady = { draft, fromOpenSession in
            TandemOrchestrator.shared.startSpeculativeDraft(draft, fromOpenSession: fromOpenSession)
        }
        WakeAndSTTManager.shared.onSpeculativeDraftCancelled = {
            TandemOrchestrator.shared.cancelSpeculativeDraft()
        }
        WakeAndSTTManager.shared.onSpeechOnset = {
            TandemOrchestrator.shared.prewarmActiveProvider()
        }
        WakeAndSTTManager.shared.onPerceptionWarmup = { partialCommand in
            TandemOrchestrator.shared.warmTurn1Perception(partialCommand: partialCommand)
        }
        WakeAndSTTManager.shared.onLiveDictationStart = { targetBox in
            TandemOrchestrator.shared.startLiveDictation(targetBox: targetBox)
        }
        WakeAndSTTManager.shared.onLiveDictationDelta = { delta in
            TandemOrchestrator.shared.appendLiveDictationDelta(delta)
        }
        WakeAndSTTManager.shared.onLiveDictationEnd = {
            TandemOrchestrator.shared.finishLiveDictation()
        }
        WakeAndSTTManager.shared.onLiveScroll = { step in
            TandemOrchestrator.shared.performLiveScroll(step)
        }
        WakeAndSTTManager.shared.onEmergencyStop = {
            TandemOrchestrator.shared.emergencyStop(reason: "Voice STOP received.")
        }
        WakeAndSTTManager.shared.onSleepListening = {
            TandemOrchestrator.shared.sleepListening()
        }
        WakeAndSTTManager.shared.onConfirmationDecision = { approved in
            SafetyGate.shared.resolveConfirmation(approved: approved)
        }
        WakeAndSTTManager.shared.onSmartDictationReady = { cleaned in
            TandemOrchestrator.shared.handleSmartDictation(cleaned)
        }
        WakeAndSTTManager.shared.onListeningVoiceLevel = { level in
            VoiceMeterState.shared.update(level)
        }

        Self.wireHardwareCallbacks()
        InputInjector.shared.updateHotkeys(
            notch: state.notchBarHotkey,
            abort: state.abortHotkey,
            pushToTalk: state.pushToTalkTrigger
        )
        InputInjector.shared.startHardwareMonitor()
        // Permission-free notch hotkey + pull-down from the top-center notch strip.
        NotchPullDownController.shared.start()
        SileroVADController.shared.setEnabled(state.useSileroVAD)
        SmartTurnController.shared.setEnabled(state.useSmartTurn)

        SpeakerVerifierController.shared.onStateChanged = {
            let verifier = SpeakerVerifierController.shared
            let appState = AppState.shared
            appState.isSpeakerModelInstalled = verifier.isModelInstalled
            appState.isSpeakerEnrolled = verifier.isEnrolled
            appState.isSpeakerDownloading = verifier.isDownloading
            appState.speakerStatusNote = verifier.statusNote
        }
        SpeakerVerifierController.shared.setEnabled(state.useSpeakerVerification)

        SpeechEnhancerController.shared.onStateChanged = {
            let enhancer = SpeechEnhancerController.shared
            let appState = AppState.shared
            appState.isEnhancerModelInstalled = enhancer.isModelInstalled
            appState.isEnhancerDownloading = enhancer.isDownloading
            appState.enhancerStatusNote = enhancer.statusNote
        }
        SpeechEnhancerController.shared.setEnabled(state.useSpeechEnhancement)


        Task {
            // Skips Speech Recognition prompt when Earlybird is on disk (.earlybird/.parakeet)
            // and starts listening once required audio permissions are granted.
            _ = await WakeAndSTTManager.shared.requestPermissions(startIfReady: false)
            state.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: false)
            state.permissions.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
            state.refreshMemoryUsage()

            // First-run polish: open the menu-bar popover automatically only if setup/permissions still need attention.
            state.permissions.microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            let audioAuth = SystemAudioLoopback.audioCaptureAuthorization()
            state.permissions.audioCapture = audioAuth == .granted || audioAuth == .unknown
            let needsSetup = Self.needsSetup(
                hasOpenRouterKey: state.hasOpenRouterKey,
                hasMicrophone: state.permissions.microphone,
                hasAccessibility: state.permissions.accessibility,
                hasScreenRecording: state.permissions.screenRecording,
                hasAudioCapture: state.permissions.audioCapture
            )
            if state.useSpeechEnhancement && !SpeechEnhancerController.isModelCachedOnDisk() {
                Task { @MainActor in
                    AppState.shared.isEnhancerDownloading = true
                    _ = await SpeechEnhancerController.shared.downloadModelIfNeeded { note in
                        AppState.shared.enhancerStatusNote = note
                    }
                    AppState.shared.isEnhancerDownloading = SpeechEnhancerController.shared.isDownloading
                    AppState.shared.isEnhancerModelInstalled = SpeechEnhancerController.shared.isModelInstalled
                    if AppState.shared.useSpeechEnhancement {
                        SpeechEnhancerController.shared.setEnabled(true)
                    }
                }
            }
            if state.useSmartTurn && !SmartTurnController.isModelCachedOnDisk() {
                SmartTurnController.shared.downloadAndLoad()
            }
            if !ParakeetLocalSTT.isModelDownloaded() {
                ParakeetLocalSTT.shared.downloadModel()
            }
            if needsSetup {
                try? await Task.sleep(nanoseconds: 250_000_000)
                SetupWindow.shared.show()
            } else if state.isWakeListeningEnabled {
                WakeAndSTTManager.shared.startListening()
            }
        }

        state.$phase
            .combineLatest(state.$isWakeListeningEnabled, state.$isSessionAwake, state.$activeWatcherSummary)
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.refreshMenuBarAppearance()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .tandemOpenSettingsPopover)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.openSettingsFromExternal()
            }
            .store(in: &cancellables)

        // Run lightweight 2 FPS SCStream ring buffer while awake, dynamically boosting to 12 FPS strictly during `.acting` / settle,
        // plus opt-in C9 RAM-only System Audio Ear (purged immediately on sleep or toggle-off!).
        state.$isSessionAwake
            .combineLatest(state.$enablePrivacyShield, state.$excludedPrivacyApps)
            .combineLatest(state.$enableSystemAudioEar, state.$systemAudioBufferSeconds)
            .receive(on: RunLoop.main)
            .sink { combined, audioEar, audioSecs in
                let (isAwake, privacyOn, _) = combined
                if !audioEar {
                    ScreenVisionEngine.shared.purgeSystemAudioBuffer()
                }
                if isAwake {
                    let excluded = privacyOn ? AppState.shared.excludedAppNameSet() : Set<String>()
                    ScreenVisionEngine.shared.startLiveBuffer(
                        privacyShieldEnabled: privacyOn,
                        excludedAppNames: excluded,
                        captureSystemAudio: audioEar,
                        audioBufferSeconds: audioSecs
                    )
                } else {
                    ScreenVisionEngine.shared.stopLiveBuffer()
                }
            }
            .store(in: &cancellables)

        // C1: Live CoreML Silero VAD enable/disable toggle (graceful automatic fallback to local RMS VAD)
        state.$useSileroVAD
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SileroVADController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML Smart Turn v3.2 prosodic end-of-turn detector (off by default)
        state.$useSmartTurn
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SmartTurnController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML wespeaker_v2 speaker verification (macOS 15+, off by default)
        state.$useSpeakerVerification
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SpeakerVerifierController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // Opt-in CoreML LocalVQE acoustic echo cancellation (macOS 14.2+, off by default)
        state.$useSpeechEnhancement
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { enabled in
                SpeechEnhancerController.shared.setEnabled(enabled)
            }
            .store(in: &cancellables)

        // C8 + C17b: Live configurable hotkeys        // C8 + C17b: Live configurable hotkeys & Push-to-Talk trigger
        state.$notchBarHotkey
            .combineLatest(state.$abortHotkey, state.$pushToTalkTrigger)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { notch, abort, ptt in
                InputInjector.shared.updateHotkeys(notch: notch, abort: abort, pushToTalk: ptt)
                NotchPullDownController.shared.registerHotkey(notch)
            }
            .store(in: &cancellables)

        state.$phase
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { phase in
                ScreenVisionEngine.shared.setActingHighFPS(phase == .acting)
                let isListening = (phase == .listening)
                WakeAndSTTManager.shared.setListeningMeterActive(isListening)
                if !isListening {
                    VoiceMeterState.shared.update(0)
                }
            }
            .store(in: &cancellables)

        // Auto-load local Parakeet Ultra onto Apple Neural Engine on wake (for Parakeet & Hybrid Earlybird modes)
        // and unload completely on 60s sleep (~45 MB idle RAM).
        state.$isSessionAwake
            .combineLatest(state.$sttMode)
            .receive(on: RunLoop.main)
            .sink { isAwake, mode in
                if isAwake && (mode == .parakeet || mode == .earlybird) {
                    ParakeetLocalSTT.shared.warmLoadIfInstalled()
                } else {
                    ParakeetLocalSTT.shared.unloadFromMemory()
                }
            }
            .store(in: &cancellables)

        // Live-switch Earlybird-29M streaming engine when user changes Transcription mode in Settings.
        state.$sttMode
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { mode in
                if !mode.usesEarlybirdTriggerWhenAvailable {
                    EarlybirdLocalSTT.shared.unloadFromMemory()
                }
                WakeAndSTTManager.shared.syncSTTMode()
            }
            .store(in: &cancellables)
    }

    private func currentPopoverCGFrame() -> CGRect? {
        guard let win = popover?.contentViewController?.view.window,
              let primaryH = NSScreen.screens.first?.frame.height else {
            return nil
        }
        let f = win.frame
        return CGRect(x: f.origin.x, y: primaryH - f.origin.y - f.height, width: f.width, height: f.height)
    }

    public func popoverWillShow(_ notification: Notification) {
        PopoverMetricsState.shared.setPopoverVisible(true, cgFrame: currentPopoverCGFrame())
        AppState.shared.refreshMemoryUsage()
        memTimer?.cancel()
        memTimer = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { break }
                AppState.shared.refreshMemoryUsage()
            }
        }
    }

    public func popoverDidShow(_ notification: Notification) {
        PopoverMetricsState.shared.setPopoverVisible(true, cgFrame: currentPopoverCGFrame())
    }

    /// True when the first-run sheet should open: any required permission or the OpenRouter key is missing.
    public nonisolated static func needsSetup(
        hasOpenRouterKey: Bool,
        hasMicrophone: Bool,
        hasAccessibility: Bool,
        hasScreenRecording: Bool,
        hasAudioCapture: Bool
    ) -> Bool {
        // Audio Capture only gates optional speaker echo cancellation, so it never blocks setup.
        _ = hasAudioCapture
        return !hasOpenRouterKey || !hasMicrophone || !hasAccessibility || !hasScreenRecording
    }


    public func popoverDidClose(_ notification: Notification) {
        memTimer?.cancel()
        memTimer = nil
        PopoverMetricsState.shared.setPopoverVisible(false, cgFrame: nil)
        NotificationCenter.default.post(name: .tandemSettingsPopoverClosed, object: nil)
    }

    private nonisolated static func wireHardwareCallbacks() {
        InputInjector.shared.onDoubleEscapeAbort = {
            Task { @MainActor in
                NotchCommandBarController.shared.hide(restoreFocus: false)
                TandemOrchestrator.shared.emergencyStop(reason: "Stopped via keyboard.")
            }
        }
        InputInjector.shared.onManualWakeHotkey = {
            Task { @MainActor in
                NotchPullDownController.shared.toggleFromHotkey()
            }
        }
        InputInjector.shared.onHumanMouseOverride = {
            Task { @MainActor in
                TandemOrchestrator.shared.emergencyStop(reason: "Paused — you moved the mouse.")
            }
        }
        InputInjector.shared.onCursorGlideFrame = { pt in
            Task { @MainActor in
                AppState.shared.moveAgentCursor(to: pt, clicked: false, autoHideAfter: 0.7)
            }
        }
        InputInjector.shared.onPushToTalkDown = {
            Task { @MainActor in
                WakeAndSTTManager.shared.beginPushToTalkCapture()
            }
        }
        InputInjector.shared.onPushToTalkUp = {
            Task { @MainActor in
                WakeAndSTTManager.shared.endPushToTalkCapture()
            }
        }
        InputInjector.shared.onUserClickObserved = { pt in
            Task { @MainActor in
                GuideModeController.shared.handleUserClick(at: pt)
            }
        }
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPopover()
        return true
    }

    // MARK: - Direct Menu-Bar Popover (No Intermediate Gray Menu)

    private func setupMenuBarAndPopover() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        let rootView = MenuBarPanel(
            appState: AppState.shared,
            onOpenCommandBar: { [weak self] in
                let prior = self?.appBeforePopover
                self?.closePopover()
                NotchCommandBarController.shared.show(preferredPreviousApp: prior)
            },
            onQuit: { [weak self] in
                self?.quitApp()
            }
        )
        let host = NSHostingController(rootView: rootView)
        pop.contentViewController = host
        pop.contentSize = NSSize(width: 380, height: 640)
        self.popover = pop
        PopoverMetricsState.shared.onRequestCloseSettingsPopover = { [weak self] in
            self?.closePopoverAndYieldFocus()
        }
        PopoverMetricsState.shared.onRequestOpenSettingsPopover = { [weak self] in
            self?.openSettingsFromExternal()
        }

        refreshMenuBarAppearance()
    }

    private func refreshMenuBarAppearance() {
        guard let button = statusItem?.button else { return }
        let state = AppState.shared
        let symbolName: String
        switch state.phase {
        case .sleeping:
            if state.activeWatcherSummary != nil {
                symbolName = "eye.circle.fill"
            } else if !state.isWakeListeningEnabled {
                symbolName = "waveform.slash"
            } else {
                symbolName = state.isSessionAwake ? "waveform.circle.fill" : "waveform.circle"
            }
        case .listening: symbolName = "mic.circle.fill"
        case .thinking: symbolName = "sparkles"
        case .acting: symbolName = "cursorarrow.click.2"
        case .confirming: symbolName = "exclamationmark.triangle.fill"
        case .error: symbolName = "xmark.circle.fill"
        }
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Tandem") {
            img.isTemplate = true
            button.image = img
            button.imagePosition = .imageLeading
        }
        button.title = " Tandem"
        button.toolTip = state.activeWatcherSummary
    }

    @objc private func handleStatusBarClick(_ sender: AnyObject?) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            showQuickContextMenu()
            return
        }
        togglePopover()
    }

    private func togglePopover() {
        if let popover, popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    /// Opens the menu-bar Settings popover programmatically (e.g. from a reply-card "Add Key" button).
    public func openSettingsFromExternal() {
        showPopover()
    }

    private func showPopover() {
        guard let button = statusItem?.button, let popover else { return }
        if !popover.isShown {
            let front = NSWorkspace.shared.frontmostApplication
            if front?.bundleIdentifier != Bundle.main.bundleIdentifier {
                appBeforePopover = front
            }
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if let win = popover.contentViewController?.view.window {
                win.makeKey()
                win.makeFirstResponder(nil)
            }
            // AppKit's popover key-view loop can auto-focus the first TextField on the next runloop tick;
            // clear it so no input box is pre-selected when opening the menu.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000)
                self?.popover?.contentViewController?.view.window?.makeFirstResponder(nil)
            }
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
    }

    private func closePopoverAndYieldFocus() {
        popover?.performClose(nil)
        PopoverMetricsState.shared.setPopoverVisible(false, cgFrame: nil)
        NSApp.deactivate()
    }

    private func showQuickContextMenu() {
        guard let button = statusItem?.button else { return }
        closePopover()
        let menu = NSMenu()

        let barItem = NSMenuItem(title: "Notch Command Bar (Option + Space)", action: #selector(menuNotchBar), keyEquivalent: "")
        barItem.target = self
        menu.addItem(barItem)

        let stopItem = NSMenuItem(title: "Stop (Option + Esc / Esc×2)", action: #selector(menuEmergencyStop), keyEquivalent: "")
        stopItem.target = self
        menu.addItem(stopItem)

        let newSessItem = NSMenuItem(title: "New Session", action: #selector(menuNewSession), keyEquivalent: "")
        newSessItem.target = self
        menu.addItem(newSessItem)

        if AppState.shared.activeWatcherSummary != nil {
            let cancelWatcherItem = NSMenuItem(title: "Cancel Watcher", action: #selector(menuCancelWatcher), keyEquivalent: "")
            cancelWatcherItem.target = self
            menu.addItem(cancelWatcherItem)
        }

        if AppState.shared.lastReplyText != nil {
            menu.addItem(.separator())
            let showLastItem = NSMenuItem(title: "Show Last Reply", action: #selector(menuShowLastReply), keyEquivalent: "")
            showLastItem.target = self
            menu.addItem(showLastItem)

            let copyLastItem = NSMenuItem(title: "Copy Last Reply", action: #selector(menuCopyLastReply), keyEquivalent: "")
            copyLastItem.target = self
            menu.addItem(copyLastItem)
        }

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Tandem", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    @objc private func menuNotchBar() {
        NotchCommandBarController.shared.show()
    }

    @objc private func menuEmergencyStop() {
        TandemOrchestrator.shared.emergencyStop()
    }

    @objc private func menuNewSession() {
        TandemOrchestrator.shared.clearSession(showConfirmation: true)
    }

    @objc private func menuCancelWatcher() {
        LocalWatcherManager.shared.cancelAll()
    }

    @objc private func menuShowLastReply() {
        AppState.shared.recallLastReply()
    }

    @objc private func menuCopyLastReply() {
        guard let text = AppState.shared.lastReplyText, !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        _ = NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func menuQuit() {
        quitApp()
    }

    private func quitApp() {
        memTimer?.cancel()
        memTimer = nil
                LocalWatcherManager.shared.cancelAll(silent: true)
        GuideModeController.shared.stop(completed: false)
        SileroVADController.shared.unload()
        SmartTurnController.shared.setEnabled(false)
        SpeakerVerifierController.shared.setEnabled(false)
        SpeechEnhancerController.shared.setEnabled(false)
                EarlybirdLocalSTT.shared.unloadFromMemory()
        ParakeetLocalSTT.shared.unloadFromMemory()
        WakeAndSTTManager.shared.setListeningMeterActive(false)
        VoiceMeterState.shared.update(0)
        WakeAndSTTManager.shared.stopListening()
        ScreenVisionEngine.shared.purgeSystemAudioBuffer()
        ScreenVisionEngine.shared.stopLiveBuffer()
        NotchCommandBarController.shared.hide(restoreFocus: false)
        StatusPillController.shared.hide()
        AppState.shared.flushLogsNow()
        if ScreenRecorderEngine.shared.isRecordingOrCountingDown {
            Task { @MainActor in
                await ScreenRecorderEngine.shared.stopRecording(silent: true)
                NSApplication.shared.terminate(nil)
            }
        } else {
            NSApplication.shared.terminate(nil)
        }
    }
}

public struct TandemApp: App {
    @NSApplicationDelegateAdaptor(TandemAppDelegate.self) private var delegate

    public init() {}

    public var body: some Scene {
        Settings {
            MenuBarPanel(appState: AppState.shared)
        }
    }
}
