import Foundation
import Testing
@testable import Agency

struct ProcessIOTests {
    @Test(.timeLimit(.minutes(1)))
    func fastExitCanPrecedeWaiterRegistration() async throws {
        try await withThrowingTaskGroup(of: Int32.self) { group in
            for _ in 0..<32 {
                group.addTask {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                    let exit = ProcessExit(process: process)
                    try process.run()
                    while process.isRunning { try await Task.sleep(for: .milliseconds(1)) }
                    await exit.wait()
                    return process.terminationStatus
                }
            }
            for try await status in group {
                #expect(status == 0)
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func concurrentlyDrainsBothStreamsBeyondPipeCapacity() async throws {
        let streamSize = 131_072
        try await withThrowingTaskGroup(of: (Int32, Int, Int).self) { group in
            for _ in 0..<16 {
                group.addTask {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/bin/sh")
                    process.arguments = [
                        "-c", "/usr/bin/head -c \(streamSize) /dev/zero; /usr/bin/head -c \(streamSize) /dev/zero >&2",
                    ]
                    let stdout = Pipe()
                    let stderr = Pipe()
                    process.standardOutput = stdout
                    process.standardError = stderr
                    let exit = ProcessExit(process: process)
                    try process.run()
                    async let out = ProcessPipe.readAll(from: stdout.fileHandleForReading)
                    async let err = ProcessPipe.readAll(from: stderr.fileHandleForReading)
                    await exit.wait()
                    let (output, errors) = await (out, err)
                    return (process.terminationStatus, output.count, errors.count)
                }
            }
            for try await (status, outputCount, errorCount) in group {
                #expect(status == 0)
                #expect(outputCount == streamSize)
                #expect(errorCount == streamSize)
            }
        }
    }
}
