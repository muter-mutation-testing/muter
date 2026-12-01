import Foundation
@testable import muterCore

final class TestingTimeOutExecutorSpy: TestingTimeoutExecution {

    private(set) var withTimeLimitCalled = false
    private(set) var timeLimitPassed: TimeInterval = 0
    private(set) var withTimeLimitCallCount = 0

    var shouldSucceed = true
    /// The results of the next calls, `true` for a run that ends in time. When it is empty, `shouldSucceed`
    /// gives the result.
    var nextResults: [Bool] = []
    func withTimeLimit<T>(
        _ timeLimit: TimeInterval,
        _ body: @escaping @Sendable () async throws -> T,
        timeoutHandler: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        withTimeLimitCalled = true
        timeLimitPassed = timeLimit
        withTimeLimitCallCount += 1

        let succeeds = nextResults.isEmpty ? shouldSucceed : nextResults.removeFirst()
        guard succeeds else {
            // Like a real run that times out: the body starts, then the time limit ends.
            _ = try await body()
            return try await timeoutHandler()
        }

        return try await body()
    }
}
