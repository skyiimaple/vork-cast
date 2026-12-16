import Foundation

/// Resolves CLI binaries and constructs enriched PATH environments for GUI .app launches.
public enum ExecutableResolver {
    public static func searchPaths() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let defaults = [
            "\(home)/.local/bin",
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.cargo/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]
        let existing = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
            .filter { !$0.isEmpty }

        var seen = Set<String>()
        var combined: [String] = []
        for dir in defaults + existing {
            if seen.insert(dir).inserted {
                combined.append(dir)
            }
        }
        return combined
    }

    public static func resolve(binary: String, configuredPath: String = "") -> String? {
        let fm = FileManager.default
        let trimmedConfigured = configuredPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedConfigured.isEmpty {
            let expanded = (trimmedConfigured as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expanded) {
                return expanded
            }
            if !trimmedConfigured.contains("/") {
                for dir in searchPaths() {
                    let candidate = URL(fileURLWithPath: dir).appendingPathComponent(trimmedConfigured).path
                    if fm.isExecutableFile(atPath: candidate) {
                        return candidate
                    }
                }
            }
            return nil
        }

        let expandedBinary = (binary as NSString).expandingTildeInPath
        if expandedBinary.contains("/"), fm.isExecutableFile(atPath: expandedBinary) {
            return expandedBinary
        }

        for dir in searchPaths() {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(binary).path
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public static func enrichedEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = searchPaths().joined(separator: ":")
        for (k, v) in extra {
            env[k] = v
        }
        return env
    }
}
