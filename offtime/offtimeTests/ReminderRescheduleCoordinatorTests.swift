import XCTest
@testable import offtime

@MainActor
final class ReminderRescheduleCoordinatorTests: XCTestCase {
    func testCoordinatorSerializesRequestsAndFinishesWithLatestConfiguration() async {
        let coordinator = ReminderRescheduleCoordinator()
        let state = CoordinatorTestState()

        let operation: @MainActor @Sendable () async -> ReminderSchedulingReport = {
            state.operationCount += 1
            let currentOperation = state.operationCount
            state.activeOperations += 1
            state.maximumActiveOperations = max(
                state.maximumActiveOperations,
                state.activeOperations
            )
            try? await Task.sleep(for: .milliseconds(60))
            state.activeOperations -= 1
            var report = ReminderSchedulingReport()
            report.scheduledCount = currentOperation
            return report
        }
        let completion: @MainActor @Sendable (ReminderSchedulingReport) -> Void = { report in
            state.completionCount += 1
            state.finalReport = report
        }

        coordinator.request(operation: operation, completion: completion)
        await Task.yield()
        coordinator.request(operation: operation, completion: completion)
        coordinator.request(operation: operation, completion: completion)

        for _ in 0..<20 where state.completionCount == 0 {
            try? await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertEqual(state.maximumActiveOperations, 1)
        XCTAssertGreaterThanOrEqual(state.operationCount, 2)
        XCTAssertEqual(state.completionCount, 1)
        XCTAssertEqual(state.finalReport?.scheduledCount, state.operationCount)
    }
}

@MainActor
private final class CoordinatorTestState {
    var operationCount = 0
    var activeOperations = 0
    var maximumActiveOperations = 0
    var completionCount = 0
    var finalReport: ReminderSchedulingReport?
}
