import Foundation
import Carbon
import OneLeafCore

/// Registers the global show/hide shortcut using Carbon's RegisterEventHotKey.
/// Does NOT require Accessibility or Input Monitoring permissions on macOS.
public final class GlobalHotkeyManager {
    public enum RegistrationState: Equatable {
        case unbound
        case registered(KeyShortcut)
        case failed(shortcut: KeyShortcut, status: OSStatus)
    }

    private static let signature: OSType = 0x4F4C4648 // 'OLFH'
    private static let toggleMainId: UInt32 = 1

    private var eventHandlerRef: EventHandlerRef?
    private var hotKeyRef: EventHotKeyRef?

    public var onToggleMain: (() -> Void)?

    public init() {
        installEventHandler()
    }

    deinit {
        unregisterAll()
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    @discardableResult
    public func apply(settings: AppSettings) -> RegistrationState {
        unregisterAll()
        guard let shortcut = settings.toggleMainShortcut else { return .unbound }
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.toggleMainId)
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if status == noErr, let ref = ref {
            hotKeyRef = ref
            return .registered(shortcut)
        }
        return .failed(shortcut: shortcut, status: status)
    }

    public func unregisterAll() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    private func installEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()

        let callback: EventHandlerUPP = { _, eventRef, userData -> OSStatus in
            guard let userData = userData, let eventRef = eventRef else { return OSStatus(eventNotHandledErr) }
            let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr,
                  hotKeyID.signature == GlobalHotkeyManager.signature,
                  hotKeyID.id == GlobalHotkeyManager.toggleMainId else {
                return OSStatus(eventNotHandledErr)
            }
            DispatchQueue.main.async {
                manager.onToggleMain?()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            selfPointer,
            &eventHandlerRef
        )
    }
}
