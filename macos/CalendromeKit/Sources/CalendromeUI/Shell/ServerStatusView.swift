// Replaces the `Error: …` line of WeekView.tsx for the one error a native
// app can do something about: the server is not there. STUB: the shell
// agent replaces this file. Renders nothing while the server is up.

import SwiftUI
import CalendromeKit

/// A banner above the route content.
public struct ServerStatusView: View {
    @Environment(AppContext.self) private var context
    @Environment(AppStore.self) private var store
    @Environment(\.theme) private var theme

    public init() {}

    public var body: some View {
        switch store.reachability {
        case .up:
            EmptyView()
        case .connecting:
            banner(context.supervisor.statusLine ?? "Connecting to \(context.endpoint.baseURL.absoluteString)…", retry: false)
        case .down(let message):
            banner(message, retry: true)
        }
    }

    private func banner(_ message: String, retry: Bool) -> some View {
        HStack(spacing: 10) {
            Text(message).textStyle(TextStyles.toast)
            Spacer(minLength: 0)
            if retry {
                Button("Retry") {
                    Task {
                        await context.supervisor.ensureRunning()
                        await store.refetch()
                    }
                }
                .accessibilityIdentifier("server.retry")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(theme.color(.surface2))
        .accessibilityIdentifier("serverStatus")
    }
}

/// The bottom of the sidebar: a quiet place for server state.
public struct SidebarFooterView: View {
    @Environment(AppStore.self) private var store

    public init() {}

    public var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(store.reachability.isUp ? Color.green : Color.orange)
                .frame(width: 6, height: 6)
            Text(store.reachability.isUp ? "Server connected" : "Server offline")
                .textStyle(TextStyles.syncBadge)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sidebar.server")
    }
}
