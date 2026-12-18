import AppKit
import Carbon

/// Notch pull-down + permission-free hotkey for the Notch Command Bar.
///
/// The notch hotkey is also watched by the CGEvent tap in InputInjector, but a listen-only
/// keyboard tap only receives keys while macOS trusts Tandem for Accessibility / Input
/// Monitoring. RegisterEventHotKey needs no permission, so the hotkey keeps working even
/// while those permissions are missing. Both paths share one debounce so a single key
/// press never opens and then immediately closes the bar.
///
/// Pull-down: press at the very top center of the screen (the notch, or the top-center
/// menu bar strip on displays without a notch) and drag downward to drop the Notch
/// Command Bar open. Global mouse monitors are passive, so menu-bar clicks still reach
/// the menu bar.
@MainActor
public final class NotchPullDownController {
    public static let shared = NotchPullDownController()

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var registeredHotkey: NotchBarHotkey?
    private var monitors: [Any] = []
    private var lastToggleAt: CFAbsoluteTime = 0
    private var pullStart: NSPoint?
    private var pullTriggered = false

    /// Half-width of the pull-down strip around the horizontal center of the screen.
    static let pullZoneHalfWidth: CGFloat = 170
    /// Distance below the top edge of the screen where a pull may start.
    static let pullZoneDepth: CGFloat = 12
    /// Downward drag distance that opens the bar.
    static let pullDistance: CGFloat = 22

    private static let hotKeySignature: OSType = 0x544E_444D // 'TNDM'

    private init() {}

    public func start() {
        registerHotkey(AppState.shared.notchBarHotkey)
        installPullDownMonitors()
    }

    // MARK: - Debounced toggle shared by the event tap and the Carbon hotkey

    public func toggleFromHotkey() {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastToggleAt > 0.35 else { return }
        lastToggleAt = now
        NotchCommandBarController.shared.toggle()
    }

    // MARK: - Carbon hotkey (no Accessibility / Input Monitoring needed)

    public func registerHotkey(_ hotkey: NotchBarHotkey) {
        if registeredHotkey == hotkey, hotKeyRef != nil { return }
        unregisterHotkey()
        installHandlerIfNeeded()

        let keyCode: UInt32
        let modifiers: UInt32
        switch hotkey {
        case .optionSpace:
            keyCode = UInt32(kVK_Space); modifiers = UInt32(optionKey)
        case .cmdShiftSpace:
            keyCode = UInt32(kVK_Space); modifiers = UInt32(cmdKey | shiftKey)
        case .ctrlSpace:
            keyCode = UInt32(kVK_Space); modifiers = UInt32(controlKey)
        case .optionJ:
            keyCode = UInt32(kVK_ANSI_J); modifiers = UInt32(optionKey)
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.hotKeySignature, id: 1)
        let status = RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status == noErr {
            hotKeyRef = ref
            registeredHotkey = hotkey
        }
    }

    private func unregisterHotkey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        registeredHotkey = nil
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, _ -> OSStatus in
                var id = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &id
                )
                guard err == noErr, id.signature == NotchPullDownController.hotKeySignature else {
                    return OSStatus(eventNotHandledErr)
                }
                Task { @MainActor in
                    NotchPullDownController.shared.toggleFromHotkey()
                }
                return noErr
            },
            1,
            &spec,
            nil,
            &handlerRef
        )
    }

    // MARK: - Pull down from the notch

    private func installPullDownMonitors() {
        guard monitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            let loc = NSEvent.mouseLocation
            Task { @MainActor in self?.handleMouse(type: type, at: loc) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            let type = event.type
            let loc = NSEvent.mouseLocation
            Task { @MainActor in self?.handleMouse(type: type, at: loc) }
            return event
        }) {
            monitors.append(local)
        }
    }

    static func isInPullZone(_ point: NSPoint, screen: NSScreen) -> Bool {
        let frame = screen.frame
        return abs(point.x - frame.midX) <= pullZoneHalfWidth
            && point.y >= frame.maxY - pullZoneDepth
            && point.y <= frame.maxY + 1
    }

    private func handleMouse(type: NSEvent.EventType, at loc: NSPoint) {
        switch type {
        case .leftMouseDown:
            pullTriggered = false
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }),
               Self.isInPullZone(loc, screen: screen) {
                pullStart = loc
            } else {
                pullStart = nil
            }
        case .leftMouseDragged:
            guard let start = pullStart, !pullTriggered else { return }
            let dx = abs(loc.x - start.x)
            let dy = start.y - loc.y
            if dy >= Self.pullDistance && dy > dx {
                pullTriggered = true
                pullStart = nil
                if !NotchCommandBarController.shared.isVisible {
                    NotchCommandBarController.shared.show()
                }
            }
        case .leftMouseUp:
            pullStart = nil
            pullTriggered = false
        default:
            break
        }
    }
}
