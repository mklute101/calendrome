// No React source: global shortcuts through Carbon's RegisterEventHotKey,
// which needs no accessibility permission. A sandboxed launch registers
// nothing.

import AppKit
import Carbon.HIToolbox
import Observation

@MainActor
@Observable
public final class HotKeyCenter {
    public private(set) var combos: [HotKeyAction: HotKeyCombo] = [:]
    /// Actions whose registration the system refused (taken by another app).
    public private(set) var failed: Set<HotKeyAction> = []
    /// False on a sandboxed launch: combos are stored, never registered.
    public let registersGlobally: Bool

    @ObservationIgnored private let prefs: Prefs
    @ObservationIgnored private var references: [HotKeyAction: EventHotKeyRef] = [:]
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored public var onFire: @MainActor (HotKeyAction) -> Void = { _ in }
    @ObservationIgnored fileprivate static weak var shared: HotKeyCenter?

    static let signature: OSType = 0x434C_444D // 'CLDM'

    public init(prefs: Prefs, registersGlobally: Bool) {
        self.prefs = prefs
        self.registersGlobally = registersGlobally
        for action in HotKeyAction.allCases {
            if let stored = prefs.string(action.prefsKey), let combo = HotKeyCombo(stored) {
                combos[action] = combo
            }
        }
    }

    /// Registers what is stored. Call once the app is up.
    public func start() {
        guard registersGlobally else { return }
        Self.shared = self
        installHandler()
        for (action, combo) in combos { register(action, combo) }
    }

    /// Sets or clears one shortcut. Returns the problem when it is refused.
    @discardableResult
    public func set(_ combo: HotKeyCombo?, for action: HotKeyAction) -> HotKeyCombo.Problem? {
        if let combo {
            let other = HotKeyAction.allCases.first { $0 != action }.flatMap { combos[$0] }
            if let problem = combo.problem(conflictingWith: other) { return problem }
        }
        unregister(action)
        combos[action] = combo
        prefs.set(combo?.stored, for: action.prefsKey)
        failed.remove(action)
        if let combo, registersGlobally {
            installHandler()
            register(action, combo)
        }
        return nil
    }

    /// Drops every registration (quit).
    public func stop() {
        for action in HotKeyAction.allCases { unregister(action) }
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func register(_ action: HotKeyAction, _ combo: HotKeyCombo) {
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.carbonID)
        let status = RegisterEventHotKey(
            UInt32(combo.keyCode), combo.carbonModifiers, id, GetEventDispatcherTarget(), 0, &reference
        )
        if status == noErr, let reference {
            references[action] = reference
            failed.remove(action)
        } else {
            failed.insert(action)
        }
    }

    private func unregister(_ action: HotKeyAction) {
        if let reference = references.removeValue(forKey: action) { UnregisterEventHotKey(reference) }
    }

    private func installHandler() {
        guard handler == nil else { return }
        Self.shared = self
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, id.signature == HotKeyCenter.signature else { return OSStatus(eventNotHandledErr) }
            let raw = id.id
            // Carbon calls back on the main thread.
            MainActor.assumeIsolated {
                if let action = HotKeyAction.allCases.first(where: { $0.carbonID == raw }) {
                    HotKeyCenter.shared?.onFire(action)
                }
            }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}

extension HotKeyCombo {
    /// The combo of a key-down event, for the recorder.
    @MainActor
    public init(event: NSEvent) {
        var modifiers: Modifiers = []
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.control) { modifiers.insert(.control) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: event.keyCode, modifiers: modifiers)
    }
}
