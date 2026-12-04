import Foundation

enum Tools {
    static let diskutil = "/usr/sbin/diskutil"
    static let hdiutil = "/usr/bin/hdiutil"
    static let osascript = "/usr/bin/osascript"
    static let sync = "/bin/sync"

    /// Prefers a copy bundled inside the app (Contents/MacOS or Contents/Helpers);
    /// otherwise the usual Homebrew / MacPorts places, since GUI apps don't inherit PATH.
    static var wimlib: String? {
        if let bundled = Bundle.main.url(forAuxiliaryExecutable: "wimlib-imagex")?.path,
           FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        let helpers = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/wimlib-imagex").path
        if FileManager.default.isExecutableFile(atPath: helpers) { return helpers }
        return ["/opt/homebrew/bin/wimlib-imagex",
         "/usr/local/bin/wimlib-imagex",
         "/opt/local/bin/wimlib-imagex"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

struct ShellResult: Sendable {
    let status: Int32
    let stdout: Data
    let stderr: String
    var output: String { String(decoding: stdout, as: UTF8.self) }
}

enum ShellError: LocalizedError {
    case failed(command: String, status: Int32, message: String)

    var errorDescription: String? {
        switch self {
        case let .failed(command, status, message):
            let msg = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return "\(command) failed (exit \(status))" + (msg.isEmpty ? "" : ": \(msg)")
        }
    }
}

private final class DataBox: @unchecked Sendable { var data = Data() }

private final class ProcessBox: @unchecked Sendable {
    let process: Process
    init(_ process: Process) { self.process = process }
    func terminate() { if process.isRunning { process.terminate() } }
}

enum Shell {
    /// Runs a command to completion and collects its output.
    @discardableResult
    static func run(_ executable: String, _ arguments: [String], check: Bool = true) async throws -> ShellResult {
        let result: ShellResult = try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: executable)
                process.arguments = arguments
                let outPipe = Pipe()
                let errPipe = Pipe()
                process.standardOutput = outPipe
                process.standardError = errPipe
                process.standardInput = FileHandle.nullDevice

                do { try process.run() } catch {
                    cont.resume(throwing: error)
                    return
                }

                // Drain both pipes concurrently so a chatty process can't deadlock.
                let errBox = DataBox()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .utility).async {
                    errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    group.leave()
                }
                let out = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.wait()
                process.waitUntilExit()

                cont.resume(returning: ShellResult(
                    status: process.terminationStatus,
                    stdout: out,
                    stderr: String(decoding: errBox.data, as: UTF8.self)
                ))
            }
        }

        if check && result.status != 0 {
            let name = ([URL(fileURLWithPath: executable).lastPathComponent] + arguments.prefix(1)).joined(separator: " ")
            let message = result.stderr.isEmpty ? result.output : result.stderr
            throw ShellError.failed(command: name, status: result.status, message: message)
        }
        return result
    }

    /// Runs a command, streaming combined stdout/stderr chunks to `onOutput`.
    /// Cancelling the calling task terminates the process.
    static func stream(_ executable: String,
                       _ arguments: [String],
                       onOutput: @escaping @Sendable (String) -> Void) async throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty {
                h.readabilityHandler = nil
            } else {
                onOutput(String(decoding: data, as: UTF8.self))
            }
        }

        let box = ProcessBox(process)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Int32, Error>) in
                process.terminationHandler = { p in
                    cont.resume(returning: p.terminationStatus)
                }
                do { try process.run() } catch {
                    process.terminationHandler = nil
                    handle.readabilityHandler = nil
                    cont.resume(throwing: error)
                }
            }
        } onCancel: {
            box.terminate()
        }
    }
}

// MARK: - Formatting helpers

func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func formatDuration(_ seconds: Double) -> String {
    let s = max(Int(seconds.rounded()), 0)
    if s < 60 { return "\(s) s" }
    if s < 3600 { return "\(s / 60) min \(s % 60) s" }
    return "\(s / 3600) h \((s % 3600) / 60) min"
}
