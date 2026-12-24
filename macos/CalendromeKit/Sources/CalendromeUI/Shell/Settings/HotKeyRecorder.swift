// No React source: records a global shortcut. Click, then type the
// combination; Escape cancels, Delete clears.

import SwiftUI
import AppKit

struct HotKeyRecorder: View {
    @Environment(\.theme) private var theme
    let action: HotKeyAction
    let center: HotKeyCenter
    @State private var recording = false
    @State private var problem: HotKeyCombo.Problem?
    @State private var monitor: Any?

    var body: some View {
        let combo = center.combos[action]
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                Button {
                    recording ? stop() : start()
                } label: {
                    Text(recording ? ShellCopy.HotKey.recording : (combo?.display ?? ShellCopy.HotKey.record))
                        .font(.system(size: 12, weight: combo == nil || recording ? .regular : .medium, design: .rounded))
                        .frame(minWidth: 118)
                }
                .buttonStyle(.bordered)
                .tint(recording ? theme.color(.accent) : nil)
                .accessibilityLabel("\(action.title): \(combo?.display ?? ShellCopy.HotKey.none)")
                .accessibilityIdentifier("hotkey.\(action.rawValue).record")
                if combo != nil {
                    Button {
                        problem = nil
                        center.set(nil, for: action)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .help(ShellCopy.HotKey.clear)
                    .accessibilityLabel(ShellCopy.HotKey.clear)
                    .accessibilityIdentifier("hotkey.\(action.rawValue).clear")
                } else if !recording {
                    Button(ShellCopy.HotKey.use(action.suggestion.display)) {
                        problem = center.set(action.suggestion, for: action)
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("hotkey.\(action.rawValue).suggest")
                }
            }
            if let message = problem?.message ?? (center.failed.contains(action) ? ShellCopy.HotKey.taken : nil) {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.color(.stOverspent))
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("hotkey.\(action.rawValue).problem")
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        problem = nil
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let combo = HotKeyCombo(event: event)
            if combo.keyCode == 53, combo.modifiers.isEmpty {          // Escape
                stop()
            } else if combo.keyCode == 51, combo.modifiers.isEmpty {   // Delete
                center.set(nil, for: action)
                stop()
            } else {
                problem = center.set(combo, for: action)
                if problem == nil { stop() }
            }
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
