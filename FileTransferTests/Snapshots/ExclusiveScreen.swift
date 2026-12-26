@testable import Domain
import Testing

/// Runs a whole suite while no other suite with this trait is running.
///
/// Snapshot suites put their own window on the test host's only screen, and
/// `.serialized` orders the tests of one suite only. Two such suites running
/// at once photograph each other's windows.
struct ExclusiveScreen: SuiteTrait, TestScoping {
    func provideScope(
        for test: Test, testCase: Test.Case?,
        performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        await ScreenLock.shared.acquire()
        do {
            try await function()
        } catch {
            await ScreenLock.shared.release()
            throw error
        }
        await ScreenLock.shared.release()
    }
}

extension Trait where Self == ExclusiveScreen {
    static var exclusiveScreen: Self { Self() }
}

/// First come, first served; waiters are handed the lock directly.
private actor ScreenLock {
    static let shared = ScreenLock()
    private var isHeld = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        guard isHeld else { isHeld = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty { isHeld = false } else { waiters.removeFirst().resume() }
    }
}
