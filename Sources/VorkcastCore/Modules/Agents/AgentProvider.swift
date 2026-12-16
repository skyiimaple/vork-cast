import Foundation

public protocol AgentProvider: Sendable {
    var kind: AgentKind { get }
    func checkHealth() async -> AgentHealthStatus
    func send(
        prompt: String,
        history: [AgentMessage],
        sessionID: String?,
        workingDirectory: String?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws -> String
    func cancel()
}

private final class LockedStreamBuffers: @unchecked Sendable {
    private let lock = NSLock()
    private var stdoutText = ""
    private var stderrText = ""

    func appendStdout(_ text: String) {
        lock.lock()
        stdoutText += text
        lock.unlock()
    }

    func appendStderr(_ text: String) {
        lock.lock()
        stderrText += text
        lock.unlock()
    }

    func snapshot() -> (stdout: String, stderr: String) {
        lock.lock()
        defer { lock.unlock() }
        return (
            stdoutText.trimmingCharacters(in: .whitespacesAndNewlines),
            stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

/// Shared CLI streaming helper used by Hermes and Pi providers.
public final class CLIProcessRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var currentProcess: Process?
    private var wasCancelled = false

    public init() {}

    public func cancel() {
        lock.lock()
        wasCancelled = true
        let proc = currentProcess
        lock.unlock()
        if let proc, proc.isRunning {
            proc.terminate()
        }
    }

    public func runStreaming(
        executablePath: String,
        arguments: [String],
        workingDirectory: String?,
        onChunk: @escaping @Sendable (String) -> Void
    ) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let proc = Process()
            let outPipe = Pipe()
            let errPipe = Pipe()

            proc.executableURL = URL(fileURLWithPath: executablePath)
            proc.arguments = arguments
            proc.environment = ExecutableResolver.enrichedEnvironment()
            if let workingDirectory, !workingDirectory.isEmpty {
                proc.currentDirectoryURL = URL(fileURLWithPath: workingDirectory, isDirectory: true)
            }
            proc.standardOutput = outPipe
            proc.standardError = errPipe

            let buffers = LockedStreamBuffers()

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let raw = String(data: data, encoding: .utf8) else { return }
                let clean = ANSICleaner.strip(raw)
                buffers.appendStdout(clean)
                onChunk(clean)
            }

            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty, let raw = String(data: data, encoding: .utf8) else { return }
                buffers.appendStderr(ANSICleaner.strip(raw))
            }

            proc.terminationHandler = { [weak self] terminated in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil

                // Drain any remaining buffered bytes after termination.
                let tailOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                if !tailOut.isEmpty, let tailStr = String(data: tailOut, encoding: .utf8) {
                    let cleanTail = ANSICleaner.strip(tailStr)
                    if !cleanTail.isEmpty {
                        buffers.appendStdout(cleanTail)
                        onChunk(cleanTail)
                    }
                }
                let tailErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                if !tailErr.isEmpty, let tailErrStr = String(data: tailErr, encoding: .utf8) {
                    buffers.appendStderr(ANSICleaner.strip(tailErrStr))
                }

                var cancelled = false
                if let self {
                    self.lock.lock()
                    cancelled = self.wasCancelled
                    self.currentProcess = nil
                    self.wasCancelled = false
                    self.lock.unlock()
                }

                let (finalOut, finalErr) = buffers.snapshot()

                if cancelled {
                    continuation.resume(throwing: AgentError.cancelled)
                } else if terminated.terminationStatus == 0 {
                    continuation.resume(returning: finalOut)
                } else {
                    let errMessage = finalErr.isEmpty ? finalOut : finalErr
                    continuation.resume(throwing: AgentError.processFailed(terminated.terminationStatus, errMessage))
                }
            }

            self.lock.lock()
            self.wasCancelled = false
            self.currentProcess = proc
            self.lock.unlock()

            do {
                try proc.run()
            } catch {
                self.lock.lock()
                self.currentProcess = nil
                self.lock.unlock()
                continuation.resume(throwing: error)
            }
        }
    }
}
