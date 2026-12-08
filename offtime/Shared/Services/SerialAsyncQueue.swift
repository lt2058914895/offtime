import Foundation

/// 按提交顺序执行异步事务，前一个操作结束后才启动下一个操作。
actor SerialAsyncQueue {
    private var tail: Task<Void, Never>?

    func run<T: Sendable>(
        _ operation: @escaping @Sendable () async -> T
    ) async -> T {
        let previous = tail
        let task = Task<T, Never> {
            await previous?.value
            return await operation()
        }
        tail = Task {
            _ = await task.value
        }
        return await task.value
    }

    func runThrowing<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let previous = tail
        let task = Task<T, Error> {
            await previous?.value
            return try await operation()
        }
        tail = Task {
            _ = try? await task.value
        }
        return try await task.value
    }
}
