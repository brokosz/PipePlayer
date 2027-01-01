import Foundation

/// Waits for something the main queue or a timer still has to do. A fixed
/// wait isn't enough: with the suites running in parallel, the main thread
/// can be busy for longer. Gives up after 10 seconds, and the test's own
/// expectation then says what was wrong.
@MainActor
func eventually(_ isTrue: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !isTrue(), ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
}
