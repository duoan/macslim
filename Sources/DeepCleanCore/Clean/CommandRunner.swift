import Foundation

public struct CommandOutput: Sendable {
    public var status: Int32
    public var stdout: Data
    public var stderr: Data

    public init(status: Int32, stdout: Data, stderr: Data) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }
}

public protocol CommandRunning: Sendable {
    func run(_ c: ShellCommand) async throws -> CommandOutput
    /// 超过 timeout 秒还没结束就结束它（扫描时用：卡住的命令不能让扫描一直等）。
    func run(_ c: ShellCommand, timeout: TimeInterval) async throws -> CommandOutput
}

extension CommandRunning {
    public func run(_ c: ShellCommand, timeout: TimeInterval) async throws -> CommandOutput { try await run(c) }
}

public struct ProcessCommandRunner: CommandRunning {
    public init() {}

    public func run(_ c: ShellCommand) async throws -> CommandOutput {
        try await run(c, timeout: nil)
    }

    public func run(_ c: ShellCommand, timeout: TimeInterval) async throws -> CommandOutput {
        try await run(c, timeout: Optional(timeout))
    }

    private func run(_ c: ShellCommand, timeout: TimeInterval?) async throws -> CommandOutput {
        // 每条命令用自己的队列（自己建的队列总能拿到线程），不用 GCD 的公共队列：扫描时别的活把公共线程占满了，
        // 超时的计时、读输出都会排队，卡住的命令就停不下来（构建机上 0.5 秒的超时等了 20 秒）
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue(label: "macslim.command", qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(filePath: c.executable)
                process.arguments = c.arguments
                let out = Pipe()
                let err = Pipe()
                process.standardOutput = out
                process.standardError = err
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                if let timeout {
                    DispatchQueue(label: "macslim.command.timeout").asyncAfter(deadline: .now() + timeout) {
                        if process.isRunning { process.terminate() }
                    }
                }
                // 两个管道并行读完，避免某一个写满缓冲区导致死锁。
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue(label: "macslim.command.stderr").async {
                    errBox.data = err.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let outData = out.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()
                continuation.resume(returning: CommandOutput(status: process.terminationStatus,
                                                             stdout: outData, stderr: errBox.data))
            }
        }
    }

    private final class DataBox: @unchecked Sendable {
        var data = Data()
    }
}
