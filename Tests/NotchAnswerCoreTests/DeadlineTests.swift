import Foundation
import os
import Testing
@testable import NotchAnswerCore

/// A slow request must be stopped at the limit (no late "ghost" answer).
@Suite("Deadline")
struct DeadlineTests {
    struct Boom: Error {}

    @Test func fastWorkReturnsItsValue() async throws {
        let value = try await Deadline.run(within: .seconds(2)) { 42 }
        #expect(value == 42)
    }

    @Test func slowWorkTimesOutAndIsCancelled() async throws {
        let sawCancellation = OSAllocatedUnfairLock(initialState: false)
        let started = ContinuousClock.now
        await #expect(throws: Deadline.TimedOut.self) {
            try await Deadline.run(within: .milliseconds(50)) {
                do {
                    try await Task.sleep(for: .seconds(10))
                } catch {
                    sawCancellation.withLock { $0 = true }
                    throw error
                }
                return 1
            }
        }
        #expect(ContinuousClock.now - started < .seconds(2))
        #expect(sawCancellation.withLock { $0 })
    }

    @Test func workErrorsPassThrough() async {
        await #expect(throws: Boom.self) {
            try await Deadline.run(within: .seconds(2)) { () async throws -> Int in throw Boom() }
        }
    }
}
