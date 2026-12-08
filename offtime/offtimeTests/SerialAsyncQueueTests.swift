import XCTest
@testable import offtime

final class SerialAsyncQueueTests: XCTestCase {
    func testQueueSerializesOperationsInSubmissionOrder() async {
        let queue = SerialAsyncQueue()
        let probe = QueueProbe()

        let first = Task {
            await queue.run {
                await probe.perform(id: 1, delayMilliseconds: 80)
            }
        }
        await Task.yield()
        let second = Task {
            await queue.run {
                await probe.perform(id: 2, delayMilliseconds: 1)
            }
        }

        _ = await first.value
        _ = await second.value

        let snapshot = await probe.snapshot()
        XCTAssertEqual(snapshot.maximumActiveCount, 1)
        XCTAssertEqual(snapshot.order, [1, 2])
    }
}

private actor QueueProbe {
    private var activeCount = 0
    private var maximumActiveCount = 0
    private var order: [Int] = []

    func perform(id: Int, delayMilliseconds: Int) async {
        activeCount += 1
        maximumActiveCount = max(maximumActiveCount, activeCount)
        try? await Task.sleep(for: .milliseconds(delayMilliseconds))
        order.append(id)
        activeCount -= 1
    }

    func snapshot() -> (maximumActiveCount: Int, order: [Int]) {
        (maximumActiveCount, order)
    }
}
