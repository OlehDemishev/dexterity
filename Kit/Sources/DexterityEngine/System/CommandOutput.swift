import Darwin
import Foundation

/// How a program ended.
struct CommandRun {
    /// The exit status; nil: it could not be started, or a signal ended it.
    var status: Int32?
    var output: String
    var errorOutput: String
    var timedOut: Bool
    var pid: Int32?
}

/// Runs a program and hands over what it wrote, within a time limit: a program that does not end is killed.
enum CommandOutput {
    /// `done` comes on a background thread. `keepErrors`: what it wrote to the error output, which must be short.
    static func run(_ path: String, _ arguments: [String], limit: TimeInterval, keepErrors: Bool = false,
                    environment: [String: String] = ["LC_ALL": "en_US.UTF-8"], done: @escaping (CommandRun) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            // Numbers with a point, names as UTF-8.
            process.environment = environment
            let pipe = Pipe()
            let errors = keepErrors ? Pipe() : nil
            process.standardOutput = pipe
            process.standardError = errors ?? FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else {
                return done(CommandRun(status: nil, output: "", errorOutput: "", timedOut: false, pid: nil))
            }
            let pid = process.processIdentifier
            let timedOut = Atomic(false)
            let kill = DispatchWorkItem {
                if process.isRunning {
                    timedOut.set(true)
                    Darwin.kill(pid, SIGKILL)
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + limit, execute: kill)
            // Read before waiting: a long list does not fit the pipe's buffer.
            let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            let complaint = errors.flatMap { try? $0.fileHandleForReading.readToEnd() } ?? Data()
            process.waitUntilExit()
            kill.cancel()
            let ended = process.terminationReason == .exit
            done(CommandRun(status: ended ? process.terminationStatus : nil,
                            output: String(decoding: data, as: UTF8.self), errorOutput: String(decoding: complaint, as: UTF8.self),
                            // It may have ended by itself just as its time was over.
                            timedOut: !ended && timedOut.value, pid: pid))
        }
    }

    /// What a program that ended well wrote; nil for any other end.
    static func read(_ path: String, _ arguments: [String], limit: TimeInterval,
                     done: @escaping (_ output: String?, _ pid: Int32?) -> Void) {
        run(path, arguments, limit: limit) { done($0.status == 0 ? $0.output : nil, $0.pid) }
    }
}
