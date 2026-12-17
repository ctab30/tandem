import AppKit
import AVFoundation
import SwiftUI

// MARK: - Palette

private enum TandemInk {
    static let obsidian = Color(red: 0.045, green: 0.055, blue: 0.075)
    static let card = Color.white.opacity(0.045)
    static let stroke = Color.white.opacity(0.08)
    static let cyan = Color(red: 0.133, green: 0.827, blue: 0.933)
    static let teal = Color(red: 0.078, green: 0.722, blue: 0.651)
    static let muted = Color.white.opacity(0.62)
    static let label = Color.white.opacity(0.92)
}

private struct TandemCard<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(TandemInk.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(TandemInk.stroke, lineWidth: 1)
        )
    }
}

private struct TandemSectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(TandemInk.muted)
            .textCase(.uppercase)
            .tracking(0.6)
    }
}

// MARK: - Menu

public struct MenuBarPanel: View {
    @ObservedObject var appState: AppState
    var onOpenCommandBar: (() -> Void)? = nil
    var onQuit: (() -> Void)? = nil

    @State private var commandText = ""
    @State private var keyDraft = ""
    @State private var keyNote = ""
    @State private var holdingTalk = false
    @State private var preset = "openai/gpt-5.6-luna"
    @State private var showActivity = false

    private static let presets = [
        "openai/gpt-5.6-luna",
        "openai/gpt-5.6-terra",
        "anthropic/claude-sonnet-5.5"
    ]

    public init(
        appState: AppState,
        onOpenCommandBar: (() -> Void)? = nil,
        onQuit: (() -> Void)? = nil
    ) {
        self.appState = appState
        self.onOpenCommandBar = onOpenCommandBar
        self.onQuit = onQuit
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                listeningCard
                commandCard
                modelCard
                voiceCard
                echoCard
                keyCard
                permissionsCard
                activityCard
                if Self.needsAttention(appState) {
                    Button("Finish setup") { SetupWindow.shared.show() }
                        .buttonStyle(.borderedProminent)
                        .tint(TandemInk.cyan)
                }
                Button("Quit Tandem") { onQuit?() }
                    .buttonStyle(.bordered)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
        .frame(width: 380)
        .background(TandemInk.obsidian)
        .onAppear {
            if Self.presets.contains(appState.modelID) {
                preset = appState.modelID
            } else {
                preset = "custom"
            }
            refreshPermissions()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(TandemInk.cyan.opacity(0.85), lineWidth: 1.6)
                    .frame(width: 18, height: 18)
                Circle()
                    .stroke(TandemInk.teal.opacity(0.9), lineWidth: 1.6)
                    .frame(width: 18, height: 18)
                    .offset(x: 5)
            }
            .frame(width: 26, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text("Tandem")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(TandemInk.label)
                Text(statusLine)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(TandemInk.cyan)
                    .lineLimit(1)
            }
            Spacer()
        }
    }

    private var statusLine: String {
        if !appState.liveStatusText.isEmpty { return appState.liveStatusText }
        switch appState.phase {
        case .sleeping: return appState.isWakeListeningEnabled ? "Listening for “\(appState.wakeWord)”" : "Paused"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .acting: return "Driving the screen"
        case .confirming: return "Waiting for confirmation"
        case .error: return "Needs attention"
        }
    }

    private var listeningCard: some View {
        TandemCard {
            Toggle(isOn: $appState.isWakeListeningEnabled) {
                Text("Listening")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(TandemInk.label)
            }
            .toggleStyle(.switch)
            .tint(TandemInk.teal)
            .onChange(of: appState.isWakeListeningEnabled) { _, on in
                if on {
                    WakeAndSTTManager.shared.startListening()
                } else {
                    WakeAndSTTManager.shared.stopListening()
                }
            }
            HStack(spacing: 8) {
                Button(holdingTalk ? "Release to send" : "Hold to talk") {}
                    .buttonStyle(.bordered)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !holdingTalk else { return }
                                holdingTalk = true
                                WakeAndSTTManager.shared.beginPushToTalkCapture()
                            }
                            .onEnded { _ in
                                holdingTalk = false
                                WakeAndSTTManager.shared.endPushToTalkCapture()
                            }
                    )
                Button("Command bar") { onOpenCommandBar?() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var commandCard: some View {
        TandemCard {
            TandemSectionTitle(text: "Manual command")
            HStack(spacing: 8) {
                TextField("Tell Tandem what to do", text: $commandText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13, design: .rounded))
                    .onSubmit(runCommand)
                Button("Run", action: runCommand)
                    .buttonStyle(.borderedProminent)
                    .tint(TandemInk.cyan)
                    .disabled(commandText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Button("Stop") {
                TandemOrchestrator.shared.emergencyStop(reason: "Stopped from the menu.")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var modelCard: some View {
        TandemCard {
            TandemSectionTitle(text: "OpenRouter")
            Picker("Model", selection: $preset) {
                Text("gpt-5.6-luna").tag("openai/gpt-5.6-luna")
                Text("gpt-5.6-terra").tag("openai/gpt-5.6-terra")
                Text("claude-sonnet-5.5").tag("anthropic/claude-sonnet-5.5")
                Text("Custom").tag("custom")
            }
            .pickerStyle(.menu)
            .font(.system(size: 12, design: .rounded))
            .onChange(of: preset) { _, value in
                if value != "custom" { appState.modelID = value }
            }
            TextField("OpenRouter model id", text: $appState.modelID)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
            Picker("Reasoning", selection: $appState.reasoningEffort) {
                ForEach(ReasoningEffortLevel.allCases) { level in
                    Text(level.rawValue).tag(level)
                }
            }
            .pickerStyle(.menu)
            .font(.system(size: 12, design: .rounded))
        }
    }

    private var voiceCard: some View {
        TandemCard {
            TandemSectionTitle(text: "Wake word")
            TextField("tandem", text: $appState.wakeWord)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13, design: .rounded))
            Text("Parakeet Ultra · Earlybird · Smart Turn on · spoken replies off")
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(TandemInk.muted)
        }
    }

    private var echoCard: some View {
        TandemCard {
            Toggle(isOn: $appState.useSpeechEnhancement) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Speaker echo cancellation")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(TandemInk.label)
                    Text(echoSubtitle)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(TandemInk.muted)
                }
            }
            .toggleStyle(.switch)
            .tint(TandemInk.teal)
            .onChange(of: appState.useSpeechEnhancement) { _, on in
                SpeechEnhancerController.shared.setEnabled(on)
                if on && !SpeechEnhancerController.isModelCachedOnDisk() {
                    Task { @MainActor in
                        appState.isEnhancerDownloading = true
                        _ = await SpeechEnhancerController.shared.downloadModelIfNeeded { note in
                            appState.enhancerStatusNote = note
                        }
                        appState.isEnhancerDownloading = SpeechEnhancerController.shared.isDownloading
                        appState.isEnhancerModelInstalled = SpeechEnhancerController.shared.isModelInstalled
                    }
                }
            }
        }
    }

    private var echoSubtitle: String {
        if !SystemAudioLoopback.isSupported { return "Requires macOS 14.2 or later" }
        if appState.isEnhancerDownloading { return appState.enhancerStatusNote.isEmpty ? "Downloading model…" : appState.enhancerStatusNote }
        if !appState.useSpeechEnhancement { return "Keeps TV and music from tripping the wake word" }
        if appState.isEnhancerModelInstalled { return "Local model ready" }
        return "Turns on with a one-time model download"
    }

    private var keyCard: some View {
        TandemCard {
            TandemSectionTitle(text: "API key")
            Text(keyStatus)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(appState.hasOpenRouterKey ? TandemInk.teal : TandemInk.cyan)
            SecureField("Paste an OpenRouter key", text: $keyDraft)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Save key") { saveKey() }
                    .buttonStyle(.borderedProminent)
                    .tint(TandemInk.teal)
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if KeychainStore.location() == .saved {
                    Button("Remove") {
                        _ = KeychainStore.deleteOpenRouterKey()
                        appState.refreshKeychainStatus()
                        keyNote = ""
                    }
                    .buttonStyle(.bordered)
                }
            }
            if !keyNote.isEmpty {
                Text(keyNote)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(TandemInk.muted)
            }
        }
    }

    private var keyStatus: String {
        switch KeychainStore.location() {
        case .saved: return "Saved in Keychain"
        case .systemKeychain: return "Using the OpenRouter key already in Keychain"
        case .missing: return "No key yet"
        }
    }

    private var permissionsCard: some View {
        TandemCard {
            TandemSectionTitle(text: "Permissions")
            permRow("Microphone", ok: appState.permissions.microphone) {
                Task {
                    _ = await WakeAndSTTManager.shared.requestPermissions(startIfReady: false)
                    refreshPermissions()
                    if !appState.permissions.microphone {
                        TandemPermissions.open(pane: "Privacy_Microphone")
                    }
                }
            }
            permRow("Accessibility", ok: appState.permissions.accessibility) {
                appState.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: true)
                TandemPermissions.open(pane: "Privacy_Accessibility")
            }
            permRow("Screen Recording", ok: appState.permissions.screenRecording) {
                _ = ScreenVisionEngine.shared.requestScreenRecordingPermission()
                TandemPermissions.open(pane: "Privacy_ScreenCapture")
                refreshPermissions()
            }
            permRow("Audio Capture", ok: appState.permissions.audioCapture) {
                SystemAudioLoopback.shared.requestAudioCaptureAccess()
                SystemAudioLoopback.openAudioCaptureSettings()
            }
        }
    }

    private func permRow(_ title: String, ok: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Circle()
                .fill(ok ? TandemInk.teal : Color.orange)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(TandemInk.label)
            Spacer()
            if ok {
                Text("On")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(TandemInk.teal)
            } else {
                Button("Allow", action: action)
                    .controlSize(.small)
            }
        }
    }

    private var activityCard: some View {
        DisclosureGroup(isExpanded: $showActivity) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    let lines = Array(appState.recentLog.suffix(40).reversed())
                    if lines.isEmpty {
                        Text("No activity yet")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(TandemInk.muted)
                    } else {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(TandemInk.label.opacity(0.86))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .frame(maxHeight: 140)
        } label: {
            TandemSectionTitle(text: "Activity")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(TandemInk.card)
        )
    }

    private func runCommand() {
        let cmd = commandText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        commandText = ""
        TandemOrchestrator.shared.handleUserCommand(cmd)
    }

    private func saveKey() {
        let status = KeychainStore.saveOpenRouterKey(keyDraft)
        keyDraft = ""
        appState.refreshKeychainStatus()
        keyNote = status == errSecSuccess ? "Saved" : KeychainStore.describeError(status)
    }

    private func refreshPermissions() {
        TandemPermissions.refresh(appState)
    }

    static func needsAttention(_ state: AppState) -> Bool {
        TandemAppDelegate.needsSetup(
            hasOpenRouterKey: state.hasOpenRouterKey,
            hasMicrophone: state.permissions.microphone,
            hasAccessibility: state.permissions.accessibility,
            hasScreenRecording: state.permissions.screenRecording,
            hasAudioCapture: state.permissions.audioCapture
        )
    }
}

// MARK: - Setup

public struct SetupSheet: View {
    @ObservedObject var appState: AppState
    var onStart: () -> Void

    @State private var keyDraft = ""
    @State private var keyNote = ""

    public init(appState: AppState, onStart: @escaping () -> Void) {
        self.appState = appState
        self.onStart = onStart
    }

    private var ready: Bool {
        !MenuBarPanel.needsAttention(appState)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(TandemInk.cyan, lineWidth: 2).frame(width: 22, height: 22)
                    Circle().stroke(TandemInk.teal, lineWidth: 2).frame(width: 22, height: 22).offset(x: 6)
                }
                .frame(width: 32, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Set up Tandem")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(TandemInk.label)
                    Text("One screen. Then it listens for “\(appState.wakeWord)”.")
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(TandemInk.muted)
                }
            }

            TandemCard {
                checkRow("Microphone", ok: appState.permissions.microphone) {
                    Task {
                        _ = await WakeAndSTTManager.shared.requestPermissions(startIfReady: false)
                        TandemPermissions.refresh(appState)
                        if !appState.permissions.microphone {
                            TandemPermissions.open(pane: "Privacy_Microphone")
                        }
                    }
                }
                checkRow("Accessibility", ok: appState.permissions.accessibility) {
                    appState.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: true)
                    TandemPermissions.open(pane: "Privacy_Accessibility")
                }
                checkRow("Screen Recording", ok: appState.permissions.screenRecording) {
                    _ = ScreenVisionEngine.shared.requestScreenRecordingPermission()
                    TandemPermissions.open(pane: "Privacy_ScreenCapture")
                }
                checkRow("Audio Capture", ok: appState.permissions.audioCapture) {
                    SystemAudioLoopback.shared.requestAudioCaptureAccess()
                    SystemAudioLoopback.openAudioCaptureSettings()
                }
            }

            TandemCard {
                TandemSectionTitle(text: "OpenRouter key")
                Text(keyHeadline)
                    .font(.system(size: 12, design: .rounded))
                    .foregroundStyle(appState.hasOpenRouterKey ? TandemInk.teal : TandemInk.muted)
                if !appState.hasOpenRouterKey {
                    SecureField("sk-or-…", text: $keyDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("Save key") {
                        let status = KeychainStore.saveOpenRouterKey(keyDraft)
                        keyDraft = ""
                        appState.refreshKeychainStatus()
                        keyNote = status == errSecSuccess ? "Saved" : KeychainStore.describeError(status)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(TandemInk.teal)
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !keyNote.isEmpty {
                    Text(keyNote)
                        .font(.system(size: 11, design: .rounded))
                        .foregroundStyle(TandemInk.muted)
                }
            }

            TandemCard {
                TandemSectionTitle(text: "On-device models")
                modelRow("Parakeet Ultra", ready: appState.isParakeetInstalled, busy: appState.isParakeetDownloading, note: appState.parakeetStatusNote)
                modelRow("Smart Turn", ready: appState.isSmartTurnInstalled, busy: appState.isSmartTurnDownloading, note: appState.smartTurnStatusNote)
                modelRow("Echo cancellation", ready: appState.isEnhancerModelInstalled, busy: appState.isEnhancerDownloading, note: appState.enhancerStatusNote)
                Text("Downloads continue in the background. Listening can start as soon as the checks above are green.")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(TandemInk.muted)
            }

            Button(ready ? "Start Listening" : "Waiting for the checks above") {
                begin()
            }
            .buttonStyle(.borderedProminent)
            .tint(TandemInk.cyan)
            .disabled(!ready)
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(20)
        .frame(width: 440)
        .background(TandemInk.obsidian)
        .onAppear { kickoffDownloads() }
        .onReceive(Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()) { _ in
            TandemPermissions.refresh(appState)
            appState.refreshKeychainStatus()
        }
    }

    private var keyHeadline: String {
        switch KeychainStore.location() {
        case .saved: return "Saved in Keychain"
        case .systemKeychain: return "Found the OpenRouter key already in Keychain"
        case .missing: return "Paste a key, or add one to the openrouter-api-key item"
        }
    }

    private func checkRow(_ title: String, ok: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ok ? TandemInk.teal : TandemInk.muted)
            Text(title)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(TandemInk.label)
            Spacer()
            if !ok {
                Button("Allow", action: action)
                    .controlSize(.small)
            }
        }
    }

    private func modelRow(_ title: String, ready: Bool, busy: Bool, note: String) -> some View {
        HStack {
            Circle()
                .fill(ready ? TandemInk.teal : (busy ? TandemInk.cyan : Color.white.opacity(0.25)))
                .frame(width: 7, height: 7)
            Text(title)
                .font(.system(size: 12, design: .rounded))
                .foregroundStyle(TandemInk.label)
            Spacer()
            Text(ready ? "Ready" : (busy ? (note.isEmpty ? "Downloading" : note) : "Queued"))
                .font(.system(size: 11, design: .rounded))
                .foregroundStyle(TandemInk.muted)
                .lineLimit(1)
        }
    }

    private func kickoffDownloads() {
        if !ParakeetLocalSTT.isModelDownloaded() {
            ParakeetLocalSTT.shared.downloadModel()
        }
        if appState.useSmartTurn && !SmartTurnController.isModelCachedOnDisk() {
            SmartTurnController.shared.downloadAndLoad()
        }
        if appState.useSpeechEnhancement && !SpeechEnhancerController.isModelCachedOnDisk() {
            Task { @MainActor in
                appState.isEnhancerDownloading = true
                _ = await SpeechEnhancerController.shared.downloadModelIfNeeded { note in
                    appState.enhancerStatusNote = note
                }
                appState.isEnhancerDownloading = SpeechEnhancerController.shared.isDownloading
                appState.isEnhancerModelInstalled = SpeechEnhancerController.shared.isModelInstalled
                if appState.useSpeechEnhancement {
                    SpeechEnhancerController.shared.setEnabled(true)
                }
            }
        }
    }

    private func begin() {
        appState.isWakeListeningEnabled = true
        appState.useSmartTurn = true
        SmartTurnController.shared.setEnabled(true)
        if appState.useSpeechEnhancement {
            SpeechEnhancerController.shared.setEnabled(true)
        }
        WakeAndSTTManager.shared.startListening()
        onStart()
    }
}

@MainActor
public final class SetupWindow {
    public static let shared = SetupWindow()
    private var panel: NSPanel?

    public func show() {
        if panel == nil {
            let view = SetupSheet(appState: AppState.shared) { [weak self] in
                self?.close()
            }
            let host = NSHostingController(rootView: view)
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 680),
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.title = "Tandem"
            panel.titlebarAppearsTransparent = true
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.isReleasedWhenClosed = false
            panel.backgroundColor = NSColor(calibratedRed: 0.045, green: 0.055, blue: 0.075, alpha: 1)
            panel.contentViewController = host
            panel.center()
            self.panel = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }

    public func close() {
        panel?.orderOut(nil)
    }
}

@MainActor
enum TandemPermissions {
    static func refresh(_ state: AppState) {
        state.permissions.accessibility = AccessibilityEngine.shared.isTrusted(prompt: false)
        state.permissions.screenRecording = ScreenVisionEngine.shared.hasScreenRecordingPermission()
        state.permissions.microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        switch SystemAudioLoopback.audioCaptureAuthorization() {
        case .granted:
            state.permissions.audioCapture = true
        case .unknown:
            state.permissions.audioCapture = true
        case .denied, .notDetermined:
            state.permissions.audioCapture = false
        }
    }

    static func open(pane: String) {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(pane)",
            "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        ]
        for raw in candidates {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) { return }
        }
    }
}
