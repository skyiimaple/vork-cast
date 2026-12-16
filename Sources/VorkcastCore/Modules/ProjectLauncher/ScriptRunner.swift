import AppKit
import Foundation

/// Runs package.json scripts inline (streaming capped logs) or externally in Terminal/Editor.
@MainActor
public final class ScriptRunner: ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var activeProjectName: String?
    @Published public private(set) var activeScriptName: String?
    @Published public private(set) var outputLog: String = ""
    @Published public private(set) var lastExitCode: Int32?

    private var process: Process?
    private var outputPipe: Pipe?
    private let maxLogCharacters = 120_000

    public init() {}

    public func runInline(project: PackageProject, script: PackageScript) {
        stop()

        let proc = Process()
        let pipe = Pipe()

        proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
        let cmd = project.packageManager.commandLine(for: script.name)
        proc.arguments = ["-lc", cmd]
        proc.currentDirectoryURL = URL(fileURLWithPath: project.directoryPath, isDirectory: true)
        proc.environment = ExecutableResolver.enrichedEnvironment()
        proc.standardOutput = pipe
        proc.standardError = pipe

        isRunning = true
        activeProjectName = project.name
        activeScriptName = script.name
        lastExitCode = nil
        outputLog = "$ \(cmd)\n"

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            let cleaned = ANSICleaner.strip(chunk)
            Task { @MainActor [weak self] in
                self?.appendOutput(cleaned)
            }
        }

        proc.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                self?.outputPipe?.fileHandleForReading.readabilityHandler = nil
                self?.isRunning = false
                self?.lastExitCode = terminated.terminationStatus
                self?.appendOutput("\n[Process exited with code \(terminated.terminationStatus)]\n")
                self?.process = nil
                self?.outputPipe = nil
            }
        }

        do {
            self.process = proc
            self.outputPipe = pipe
            try proc.run()
        } catch {
            isRunning = false
            outputLog += "\nFailed to start process: \(error.localizedDescription)\n"
            self.process = nil
            self.outputPipe = nil
        }
    }

    public func stop() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        outputPipe = nil
        isRunning = false
    }

    public func clearLog() {
        outputLog = ""
        lastExitCode = nil
    }

    private func appendOutput(_ text: String) {
        outputLog += text
        if outputLog.count > maxLogCharacters {
            outputLog = String(outputLog.suffix(maxLogCharacters))
        }
    }

    // MARK: - External Terminal & Editor Launchers

    public static func openInEditor(directoryPath: String, editorApp: String) {
        let dirURL = URL(fileURLWithPath: directoryPath, isDirectory: true)
        let trimmedEditor = editorApp.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmedEditor.isEmpty,
           let appURL = resolveApplicationURL(named: trimmedEditor) {
            let config = NSWorkspace.OpenConfiguration()
            NSWorkspace.shared.open([dirURL], withApplicationAt: appURL, configuration: config)
            return
        }

        NSWorkspace.shared.open(dirURL)
    }

    public static func runInTerminal(project: PackageProject, script: PackageScript, terminalApp: String) {
        let cmd = "cd '\(posixEscape(project.directoryPath))' && \(project.packageManager.commandLine(for: script.name))"
        let lowerTerminal = terminalApp.lowercased()

        if lowerTerminal.contains("iterm") {
            let scriptSource = """
            tell application "iTerm"
                activate
                if (count of windows) = 0 then
                    create window with default profile
                else
                    tell current window to create tab with default profile
                end if
                tell current session of current window
                    write text "\(appleScriptEscape(cmd))"
                end tell
            end tell
            """
            runAppleScript(scriptSource)
            return
        }

        // Default to macOS Terminal.app (reliable even for Ghostty/Warp fallback).
        let scriptSource = """
        tell application "Terminal"
            activate
            do script "\(appleScriptEscape(cmd))"
        end tell
        """
        runAppleScript(scriptSource)
    }

    private static func resolveApplicationURL(named appName: String) -> URL? {
        if appName.hasPrefix("/"), FileManager.default.fileExists(atPath: appName) {
            return URL(fileURLWithPath: appName)
        }
        let candidates = [
            "/Applications/\(appName).app",
            "/Applications/\(appName)",
            "\(NSHomeDirectory())/Applications/\(appName).app",
            "/System/Applications/\(appName).app"
        ]
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private static func runAppleScript(_ source: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        try? proc.run()
    }

    private static func posixEscape(_ value: String) -> String {
        value.replacingOccurrences(of: "'", with: "'\\''")
    }

    private static func appleScriptEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
