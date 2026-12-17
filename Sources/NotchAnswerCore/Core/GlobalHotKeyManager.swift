import Carbon.HIToolbox
import Foundation

/// A Carbon hot-key combination.
public struct HotKeyCombo: Sendable, Equatable, Hashable {
    public let keyCode: UInt32
    public let modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// Selectable shortcuts. None collide with system-reserved ⌘⇧3/4/5.
public enum HotKeyPreset: String, CaseIterable, Identifiable, Sendable {
    case optionShiftS
    case controlOptionSpace
    case optionShiftA

    public var id: String { rawValue }

    public var combo: HotKeyCombo {
        switch self {
        case .optionShiftS:
            HotKeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey | shiftKey))
        case .controlOptionSpace:
            HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
        case .optionShiftA:
            HotKeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(optionKey | shiftKey))
        }
    }

    public var displayName: String {
        switch self {
        case .optionShiftS: "⌥⇧S"
        case .controlOptionSpace: "⌃⌥Space"
        case .optionShiftA: "⌥⇧A"
        }
    }
}

/// Global hot key via Carbon `RegisterEventHotKey`.
///
/// Needs no Accessibility / Input Monitoring permission (unlike `CGEventTap`)
/// and the shortcut is consumed so the frontmost app never sees it.
@MainActor
public final class GlobalHotKeyManager {
    public enum HotKeyError: Error, Equatable {
        case handlerInstallFailed(OSStatus)
        case registrationFailed(OSStatus)
    }

    nonisolated static let signature: OSType = 0x4E54_4348 // 'NTCH'
    nonisolated static let hotKeyID: UInt32 = 1

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let onPress: @MainActor () -> Void

    public private(set) var isEnabled = false

    public init(onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
    }

    public func enable(_ combo: HotKeyCombo) throws(HotKeyError) {
        disable()
        try installHandlerIfNeeded()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: Self.hotKeyID)
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { throw .registrationFailed(status) }
        hotKeyRef = ref
        isEnabled = true
    }

    public func disable() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        hotKeyRef = nil
        isEnabled = false
    }

    private func installHandlerIfNeeded() throws(HotKeyError) {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var pressed = EventHotKeyID()
                let result = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &pressed
                )
                guard result == noErr,
                      pressed.signature == GlobalHotKeyManager.signature,
                      pressed.id == GlobalHotKeyManager.hotKeyID else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                // Carbon delivers application-target events on the main thread.
                MainActor.assumeIsolated { manager.onPress() }
                return noErr
            },
            1,
            &eventType,
            context,
            &handlerRef
        )
        guard status == noErr else { throw .handlerInstallFailed(status) }
    }
}
