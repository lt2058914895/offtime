import XCTest
@testable import offtime

@MainActor
final class ReminderRescheduleCoordinatorTests: XCTestCase {
    func testCoordinatorSerializesRequestsAndFinishesWithLatestConfiguration() async {
        let coordinator = ReminderRescheduleCoordinator()
        var operationCount = 0
        var activeOperations = 0
        var maximumActiveOperations = 0
        var completionCount = 0
        var finalReport: ReminderSchedulingReport?

        let operation: @MainActor () async -> ReminderSchedulingReport = {
            operationCount += 1
            let currentOperation = operationCount
            activeOperations += 1
            maximumActiveOperations = max(maximumActiveOperations, activeOperations)
            try? await Task.sleep(for: .milliseconds(60))
            activeOperations -= 1
            var report = ReminderSchedulingReport()
            report.scheduledCount = currentOperation
            return report
        }
        let completion: @MainActor (ReminderSchedulingReport) -> Void = { report in
            completionCount += 1
            finalReport = report
        }

        coordinator.request(operation: operation, completion: completion)
        await Task.yield()
        coordinator.request(operation: operation, completion: completion)
        coordinator.request(operation: operation, completion: completion)

        for _ in 0..<20 where completionCount == 0 {
            try? await Task.sleep(for: .milliseconds(25))
        }

        XCTAssertEqual(maximumActiveOperations, 1)
        XCTAssertGreaterThanOrEqual(operationCount, 2)
        XCTAssertEqual(completionCount, 1)
        XCTAssertEqual(finalReport?.scheduledCount, operationCount)
    }
}
