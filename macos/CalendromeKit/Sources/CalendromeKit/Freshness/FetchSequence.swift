// Port of the `seq` counter in src/gui/app/hooks/useWeekData.ts and
// useTasksData.ts: an out-of-order response must never overwrite newer data.

import Foundation

/// Guards a store against stale responses. Take a token before each fetch;
/// apply the result only if the token is still current.
///
///     let token = sequence.begin()
///     let week = try await api.fetchWeek(start: monday)
///     guard sequence.isCurrent(token) else { return } // a newer fetch started
public struct FetchSequence: Sendable, Equatable {
    private var current = 0

    public init() {}

    /// Starts a fetch; every earlier token becomes stale.
    public mutating func begin() -> Int {
        current += 1
        return current
    }

    public func isCurrent(_ token: Int) -> Bool {
        token == current
    }
}
