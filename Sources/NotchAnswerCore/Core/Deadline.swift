import Foundation

/// Runs work with a hard time limit. When the limit passes, the work is
/// cancelled (URLSession requests stop) and `Deadline.TimedOut` is thrown, so
/// a slow request can never deliver a late "ghost" answer.
public enum Deadline {
    public struct TimedOut: Error, Equatable, Sendable {}

    public static func run<T: Sendable>(
        within limit: Duration,
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw TimedOut()
            }
            defer { group.cancelAll() }
            // The first child to finish decides: the result, its error, or TimedOut.
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }
}
