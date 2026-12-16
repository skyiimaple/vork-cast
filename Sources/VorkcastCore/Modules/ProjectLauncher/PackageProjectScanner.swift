import Foundation

/// Recursively scans configured root folders for package.json files with strict directory pruning.
public enum PackageProjectScanner {
    public static let ignoredDirectoryNames: Set<String> = [
        "node_modules", ".git", ".next", ".nuxt", "dist", "build", ".turbo",
        ".cache", "out", "coverage", ".venv", "venv", "vendor", "Pods",
        "DerivedData", ".build", ".idea", ".vscode", ".svelte-kit", ".output"
    ]

    private static let priorityScriptOrder: [String: Int] = [
        "dev": 0,
        "start": 1,
        "serve": 2,
        "preview": 3,
        "build": 4,
        "test": 5,
        "lint": 6,
        "typecheck": 7
    ]

    public static func scan(roots: [String], maxDepth: Int = 4) -> [PackageProject] {
        var seenPackagePaths = Set<String>()
        var projects: [PackageProject] = []

        for rawRoot in roots {
            if Task.isCancelled { break }
            let expanded = (rawRoot.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            guard !expanded.isEmpty else { continue }
            let rootURL = URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: rootURL.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            scanDirectory(
                url: rootURL,
                depth: 0,
                maxDepth: maxDepth,
                seenPaths: &seenPackagePaths,
                output: &projects
            )
        }

        return projects.sorted { lhs, rhs in
            if lhs.lastModified != rhs.lastModified {
                return lhs.lastModified > rhs.lastModified
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func scanDirectory(
        url: URL,
        depth: Int,
        maxDepth: Int,
        seenPaths: inout Set<String>,
        output: inout [PackageProject]
    ) {
        if Task.isCancelled { return }

        let packageURL = url.appendingPathComponent("package.json", isDirectory: false)
        if FileManager.default.isReadableFile(atPath: packageURL.path) {
            let resolvedPath = packageURL.resolvingSymlinksInPath().path
            if seenPaths.insert(resolvedPath).inserted,
               let project = parsePackageJSON(at: packageURL, projectDirectory: url) {
                output.append(project)
            }
        }

        guard depth < maxDepth else { return }

        guard let children = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for child in children {
            if Task.isCancelled { return }
            let name = child.lastPathComponent
            if ignoredDirectoryNames.contains(name) || name.hasPrefix(".") {
                continue
            }
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
            scanDirectory(
                url: child,
                depth: depth + 1,
                maxDepth: maxDepth,
                seenPaths: &seenPaths,
                output: &output
            )
        }
    }

    private static func parsePackageJSON(at packageURL: URL, projectDirectory: URL) -> PackageProject? {
        guard let data = try? Data(contentsOf: packageURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let dirName = projectDirectory.lastPathComponent
        let rawName = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (rawName?.isEmpty == false) ? rawName! : dirName
        let version = json["version"] as? String
        let description = json["description"] as? String

        let rawScripts = (json["scripts"] as? [String: Any]) ?? [:]
        let scripts: [PackageScript] = rawScripts.compactMap { key, value in
            guard let cmd = value as? String else { return nil }
            return PackageScript(name: key, command: cmd)
        }.sorted { lhs, rhs in
            let lRank = priorityScriptOrder[lhs.name] ?? 100
            let rRank = priorityScriptOrder[rhs.name] ?? 100
            if lRank != rRank {
                return lRank < rRank
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        let pm = detectPackageManager(in: projectDirectory, json: json)
        let modDate = (try? packageURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast

        return PackageProject(
            name: name,
            version: version,
            description: description,
            directoryPath: projectDirectory.path,
            packageJSONPath: packageURL.path,
            packageManager: pm,
            scripts: scripts,
            lastModified: modDate
        )
    }

    private static func detectPackageManager(in dir: URL, json: [String: Any]) -> PackageManagerKind {
        if let pmField = (json["packageManager"] as? String)?.lowercased() {
            if pmField.hasPrefix("pnpm") { return .pnpm }
            if pmField.hasPrefix("yarn") { return .yarn }
            if pmField.hasPrefix("bun") { return .bun }
            if pmField.hasPrefix("npm") { return .npm }
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent("pnpm-lock.yaml").path) { return .pnpm }
        if fm.fileExists(atPath: dir.appendingPathComponent("yarn.lock").path) { return .yarn }
        if fm.fileExists(atPath: dir.appendingPathComponent("bun.lockb").path)
            || fm.fileExists(atPath: dir.appendingPathComponent("bun.lock").path) {
            return .bun
        }
        return .npm
    }
}
