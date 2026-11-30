import Foundation
import os

// Install the exit observer before launch. Store the result if the process
// exits before the async waiter has registered its continuation.
nonisolated final class ProcessExit: Sendable {
    private enum State: Sendable {
        case idle
        case waiting(CheckedContinuation<Void, Never>)
        case finished
    }

    private let state = OSAllocatedUnfairLock(initialState: State.idle)

    init(process: Process) {
        process.terminationHandler = { [self] _ in
            let waiter = state.withLock { state -> CheckedContinuation<Void, Never>? in
                defer { state = .finished }
                if case .waiting(let waiter) = state { return waiter }
                return nil
            }
            waiter?.resume()
        }
    }

    func wait() async {
        await withCheckedContinuation { waiter in
            let finished = state.withLock { state -> Bool in
                switch state {
                case .idle:
                    state = .waiting(waiter)
                    return false
                case .finished:
                    return true
                case .waiting:
                    preconditionFailure("ProcessExit supports one concurrent waiter")
                }
            }
            if finished { waiter.resume() }
        }
    }
}

nonisolated enum ProcessPipe {
    // Foundation services this callback on its I/O machinery instead of
    // performing a blocking read inside a Swift concurrency task.
    static func chunks(from handle: FileHandle) -> AsyncStream<Data> {
        AsyncStream { continuation in
            continuation.onTermination = { _ in handle.readabilityHandler = nil }
            handle.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    continuation.finish()
                } else {
                    continuation.yield(data)
                }
            }
        }
    }

    static func readAll(from handle: FileHandle) async -> Data {
        var result = Data()
        for await chunk in chunks(from: handle) {
            result.append(chunk)
        }
        return result
    }
}
