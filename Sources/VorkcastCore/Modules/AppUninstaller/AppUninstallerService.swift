import Foundation

/// Deep macOS App Uninstaller & Leftover/Orphan Scanner (supports LaunchDaemons, PrivilegedHelperTools, and root processes).
public enum AppUninstallerService {
    public struct ScanRoots: Sendable {
        public var applicationDirs: [URL]
        public var systemApplicationDirs: [URL]
        public var userLibrary: URL
        public var systemLibrary: URL
        public var runtimeDirs: [URL]

        public init(
            applicationDirs: [URL],
            systemApplicationDirs: [URL] = [URL(fileURLWithPath: "/System/Applications", isDirectory: true)],
            userLibrary: URL,
            systemLibrary: URL,
            runtimeDirs: [URL]
        ) {
            self.applicationDirs = applicationDirs
            self.systemApplicationDirs = systemApplicationDirs
            self.userLibrary = userLibrary
            self.systemLibrary = systemLibrary
            self.runtimeDirs = runtimeDirs
        }

        public static var macOSDefault: ScanRoots {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return ScanRoots(
                applicationDirs: [
                    URL(fileURLWithPath: "/Applications", isDirectory: true),
                    home.appendingPathComponent("Applications", isDirectory: true)
                ],
                systemApplicationDirs: [
                    URL(fileURLWithPath: "/System/Applications", isDirectory: true)
                ],
                userLibrary: home.appendingPathComponent("Library", isDirectory: true),
                systemLibrary: URL(fileURLWithPath: "/Library", isDirectory: true),
                runtimeDirs: [
                    URL(fileURLWithPath: "/var/run", isDirectory: true),
                    URL(fileURLWithPath: "/tmp", isDirectory: true)
                ]
            )
        }
    }

    private struct PlistDetails {
        var label: String?
        var programPath: String?
        var programArguments: [String]
        var runAtLoad: Bool
        var keepAlive: Bool
    }

    private static let safelistPrefixes: [String] = [
        "com.apple.",
        "group.com.apple.",
        "com.skyiimaple.vorkcast"
    ]

    private static let safelistExactNames: Set<String> = [
        "apple", "vorkcast", "clouddocs", "addressbook", "mobilesync",
        "dock", "crashreporter", "diagnosticreports", "preferences",
        "accessibility", "accounts", "assistant", "calendars", "contacts",
        "cookies", "fonts", "homekit", "identityservices", "keyboard",
        "keychains", "mail", "messages", "metadata", "passes", "safari",
        "siri", "spelling", "suggestions", "syncservices", "webkit",
        "xcode", "homebrew", "coresimulator", "pnpm", "yarn", "pip", "go-build"
    ]

    // MARK: - App Enumeration

    public static func listInstalledApps(
        roots: ScanRoots = .macOSDefault,
        computeSizes: Bool = false
    ) -> [InstalledApp] {
        let fm = FileManager.default
        var apps: [InstalledApp] = []
        var seenPaths = Set<String>()

        for dir in roots.applicationDirs {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for itemURL in items where itemURL.pathExtension.lowercased() == "app" {
                let path = itemURL.path
                guard seenPaths.insert(path).inserted else { continue }
                let infoURL = itemURL.appendingPathComponent("Contents/Info.plist")
                let dict = (NSDictionary(contentsOf: infoURL) as? [String: Any]) ?? [:]
                let bundleID = (dict["CFBundleIdentifier"] as? String) ?? ""
                let displayName = (dict["CFBundleDisplayName"] as? String)
                    ?? (dict["CFBundleName"] as? String)
                    ?? itemURL.deletingPathExtension().lastPathComponent
                let version = (dict["CFBundleShortVersionString"] as? String) ?? ""
                let size = computeSizes ? FileCleanerService.directoryUsage(at: itemURL).bytes : 0

                apps.append(
                    InstalledApp(
                        name: displayName,
                        bundleID: bundleID,
                        version: version,
                        appURL: itemURL,
                        sizeBytes: size
                    )
                )
            }
        }

        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Inspect Installed App

    public static func inspectApp(
        _ app: InstalledApp,
        roots: ScanRoots = .macOSDefault,
        includeRunningProcesses: Bool = true,
        computeSizes: Bool = true
    ) -> [LeftoverItem] {
        var results: [LeftoverItem] = []

        let appSize: Int64
        if app.sizeBytes > 0 {
            appSize = app.sizeBytes
        } else if computeSizes {
            appSize = FileCleanerService.directoryUsage(at: app.appURL).bytes
        } else {
            appSize = 0
        }
        let appRequiresAdmin = !FileManager.default.isWritableFile(atPath: app.appURL.deletingLastPathComponent().path)
        results.append(
            LeftoverItem(
                kind: .appBundle,
                path: app.appURL.path,
                label: app.appURL.lastPathComponent,
                requiresAdmin: appRequiresAdmin,
                confidence: .high,
                reason: "主应用程序包 (\(app.bundleID.isEmpty ? app.name : app.bundleID))",
                sizeBytes: appSize
            )
        )

        let tokens = buildMatchTokens(appName: app.name, bundleID: app.bundleID)
        let otherBundleIDs = installedBundleIDs(excluding: app.bundleID, roots: roots)

        let matched = scanAllLayers(
            tokens: tokens,
            exactBundleID: app.bundleID,
            appBundlePath: app.appURL.path,
            otherInstalledBundleIDs: otherBundleIDs,
            roots: roots,
            includeRunningProcesses: includeRunningProcesses,
            computeSizes: computeSizes
        )
        results.append(contentsOf: matched)

        return sortLeftovers(deduplicateLeftovers(results))
    }

    // MARK: - Inspect Uninstalled App by Keyword (Targeted Leftover Check)

    public static func inspectByKeyword(
        _ keyword: String,
        roots: ScanRoots = .macOSDefault,
        includeRunningProcesses: Bool = true,
        computeSizes: Bool = true
    ) -> [LeftoverItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let tokens = buildMatchTokens(appName: trimmed, bundleID: trimmed.contains(".") ? trimmed : "")
        let allInstalled = installedBundleIDs(excluding: nil, roots: roots)
        // Exclude bundle IDs of unrelated installed apps unless the keyword directly matches that installed app.
        let otherBundleIDs = allInstalled.filter { !bundleIDMatchesTokens($0, tokens: tokens) }

        let items = scanAllLayers(
            tokens: tokens,
            exactBundleID: trimmed.contains(".") ? trimmed : "",
            appBundlePath: nil,
            otherInstalledBundleIDs: otherBundleIDs,
            roots: roots,
            includeRunningProcesses: includeRunningProcesses,
            computeSizes: computeSizes
        )

        return sortLeftovers(deduplicateLeftovers(items))
    }

    // MARK: - Orphan Leftover Discovery

    public static func scanOrphans(
        roots: ScanRoots = .macOSDefault,
        computeSizes: Bool = true
    ) -> [OrphanGroup] {
        let installedApps = listInstalledApps(roots: roots, computeSizes: false)
        let installedIDs = Set(installedApps.map { $0.bundleID.lowercased() }.filter { !$0.isEmpty })
        let installedNames = Set(installedApps.flatMap { normalizeTokens(from: $0.name) })
        let systemApps = listSystemAppBundleIDs(roots: roots)
        let allKnownIDs = installedIDs.union(systemApps)

        var orphanItems: [(groupKey: String, groupName: String, item: LeftoverItem)] = []
        let fm = FileManager.default

        // 1. System LaunchDaemons & LaunchAgents + User LaunchAgents
        let daemonDirs: [(URL, LeftoverKind, Bool)] = [
            (roots.systemLibrary.appendingPathComponent("LaunchDaemons"), .launchDaemon, true),
            (roots.systemLibrary.appendingPathComponent("LaunchAgents"), .launchAgent, true),
            (roots.userLibrary.appendingPathComponent("LaunchAgents"), .launchAgent, false)
        ]

        for (dir, kind, isAdmin) in daemonDirs {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for plistURL in entries where plistURL.pathExtension.lowercased() == "plist" {
                let fileName = plistURL.deletingPathExtension().lastPathComponent
                if isSafelisted(name: fileName) { continue }
                let details = parsePlist(at: plistURL)
                let label = details?.label ?? fileName
                if isSafelisted(name: label) { continue }

                if let execPath = details?.programPath ?? details?.programArguments.first,
                   execPath.contains(".app/") {
                    let bundleRoot = extractAppBundlePath(from: execPath)
                    if let bundleRoot, !fm.fileExists(atPath: bundleRoot) {
                        let inferred = inferGroupIdentity(from: label)
                        let item = LeftoverItem(
                            kind: kind,
                            path: plistURL.path,
                            label: plistURL.lastPathComponent,
                            requiresAdmin: isAdmin,
                            confidence: .high,
                            reason: "Plist 指向的应用程序已不存在: \(bundleRoot)",
                            sizeBytes: computeSizes ? singleFileSize(at: plistURL) : 0
                        )
                        orphanItems.append((inferred.id, inferred.name, item))
                        continue
                    }
                }

                if looksLikeReverseDNS(label),
                   !bundleMatchesAnyKnownApp(label, knownIDs: allKnownIDs, knownNames: installedNames) {
                    let inferred = inferGroupIdentity(from: label)
                    let item = LeftoverItem(
                        kind: kind,
                        path: plistURL.path,
                        label: plistURL.lastPathComponent,
                        requiresAdmin: isAdmin,
                        confidence: .medium,
                        reason: "未找到对应已安装应用: \(label)",
                        sizeBytes: computeSizes ? singleFileSize(at: plistURL) : 0
                    )
                    orphanItems.append((inferred.id, inferred.name, item))
                }
            }
        }

        // 2. PrivilegedHelperTools
        let helpersDir = roots.systemLibrary.appendingPathComponent("PrivilegedHelperTools")
        if let helpers = try? fm.contentsOfDirectory(at: helpersDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for helperURL in helpers {
                let name = helperURL.lastPathComponent
                if isSafelisted(name: name) { continue }
                if looksLikeReverseDNS(name),
                   !bundleMatchesAnyKnownApp(name, knownIDs: allKnownIDs, knownNames: installedNames) {
                    let inferred = inferGroupIdentity(from: name)
                    orphanItems.append((
                        inferred.id,
                        inferred.name,
                        LeftoverItem(
                            kind: .privilegedHelper,
                            path: helperURL.path,
                            label: name,
                            requiresAdmin: true,
                            confidence: .medium,
                            reason: "系统特权组件无对应已安装应用",
                            sizeBytes: computeSizes ? pathSize(at: helperURL) : 0
                        )
                    ))
                }
            }
        }

        // 3. Reverse-DNS user Library directories & preferences
        let libraryDirs: [(String, LeftoverKind)] = [
            ("Application Support", .appSupport),
            ("Caches", .cache),
            ("WebKit", .webkit),
            ("HTTPStorages", .cache),
            ("Containers", .container),
            ("Saved Application State", .cache),
            ("Preferences", .preferences)
        ]

        for (subpath, kind) in libraryDirs {
            let dir = roots.userLibrary.appendingPathComponent(subpath)
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                let rawName = entry.lastPathComponent
                let cleaned = rawName
                    .replacingOccurrences(of: ".savedState", with: "")
                    .replacingOccurrences(of: ".plist", with: "")
                if isSafelisted(name: cleaned) { continue }
                guard looksLikeReverseDNS(cleaned) else { continue }
                guard !bundleMatchesAnyKnownApp(cleaned, knownIDs: allKnownIDs, knownNames: installedNames) else { continue }

                let inferred = inferGroupIdentity(from: cleaned)
                orphanItems.append((
                    inferred.id,
                    inferred.name,
                    LeftoverItem(
                        kind: kind,
                        path: entry.path,
                        label: rawName,
                        requiresAdmin: false,
                        confidence: .medium,
                        reason: "位于 \(subpath) 的孤儿反向域名残留",
                        sizeBytes: computeSizes ? pathSize(at: entry) : 0
                    )
                ))
            }
        }

        // Group orphans by inferred identity
        var grouped: [String: (name: String, items: [LeftoverItem])] = [:]
        for entry in orphanItems {
            var bucket = grouped[entry.groupKey] ?? (name: entry.groupName, items: [])
            bucket.items.append(entry.item)
            grouped[entry.groupKey] = bucket
        }

        return grouped.map { key, value in
            OrphanGroup(
                inferredName: value.name,
                inferredBundleID: key,
                items: sortLeftovers(deduplicateLeftovers(value.items))
            )
        }.sorted { lhs, rhs in
            if lhs.items.count != rhs.items.count {
                return lhs.items.count > rhs.items.count
            }
            return lhs.totalSizeBytes > rhs.totalSizeBytes
        }
    }

    // MARK: - Removal

    public static func remove(items: [LeftoverItem]) -> UninstallResult {
        let selected = items.filter(\.isSelected)
        guard !selected.isEmpty else {
            return UninstallResult(removedCount: 0, freedBytes: 0)
        }

        let userItems = selected.filter { !$0.requiresAdmin }
        let adminItems = selected.filter(\.requiresAdmin)

        var removedCount = 0
        var freedBytes: Int64 = 0
        var failed: [(String, String)] = []
        var cancelledByUser = false

        // 1. User-level items (no elevation needed)
        // Bootout LaunchAgents first, then kill user processes, then trash files.
        let orderedUser = userItems.sorted { removalOrder($0.kind) < removalOrder($1.kind) }
        let uid = getuid()
        let fm = FileManager.default

        for item in orderedUser {
            switch item.kind {
            case .launchAgent:
                _ = runTool("/bin/launchctl", arguments: ["bootout", "gui/\(uid)", item.path])
                do {
                    try fm.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
                    removedCount += 1
                    freedBytes += item.sizeBytes
                } catch {
                    failed.append((item.path, error.localizedDescription))
                }
            case .runningProcess:
                if let pid = item.pid {
                    let res = runTool("/bin/kill", arguments: ["-TERM", "\(pid)"])
                    if res.exitCode == 0 {
                        removedCount += 1
                    } else {
                        failed.append((item.label, res.stderr.isEmpty ? "kill failed" : res.stderr))
                    }
                }
            default:
                let url = URL(fileURLWithPath: item.path)
                guard fm.fileExists(atPath: url.path) else { continue }
                do {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                    removedCount += 1
                    freedBytes += item.sizeBytes
                } catch {
                    failed.append((item.path, error.localizedDescription))
                }
            }
        }

        // 2. System/root items (single administrator prompt via AppleScript)
        if !adminItems.isEmpty {
            let orderedAdmin = adminItems.sorted { removalOrder($0.kind) < removalOrder($1.kind) }
            var commands: [String] = []

            for item in orderedAdmin {
                let qPath = posixSingleQuote(item.path)
                switch item.kind {
                case .launchDaemon, .launchAgent:
                    commands.append("/bin/launchctl bootout system \(qPath) 2>/dev/null || true")
                    commands.append("/bin/rm -rf \(qPath)")
                case .runningProcess:
                    if let pid = item.pid {
                        commands.append("/bin/kill -TERM \(pid) 2>/dev/null || true")
                    }
                default:
                    commands.append("/bin/rm -rf \(qPath)")
                }
            }

            let joinedScript = commands.joined(separator: "; ")
            let appleScript = "do shell script \"\(appleScriptStringEscape(joinedScript))\" with administrator privileges"
            let osascriptResult = runTool("/usr/bin/osascript", arguments: ["-e", appleScript])

            if osascriptResult.exitCode == 0 {
                removedCount += orderedAdmin.count
                freedBytes += orderedAdmin.reduce(0) { $0 + $1.sizeBytes }
            } else if osascriptResult.stderr.localizedCaseInsensitiveContains("User canceled")
                        || osascriptResult.stderr.contains("-128") {
                cancelledByUser = true
            } else {
                failed.append(("System / Admin items", osascriptResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)))
            }
        }

        return UninstallResult(
            removedCount: removedCount,
            freedBytes: freedBytes,
            failedItems: failed,
            cancelledByUser: cancelledByUser
        )
    }

    // MARK: - AI Agent Audit Prompt

    public static func buildAgentReviewPrompt(targetName: String, items: [LeftoverItem]) -> String {
        var lines: [String] = [
            "我在 Vorkcast 准备清理/检查「\(targetName)」的卸载残留。下面是扫描到的进程、系统服务和文件列表，请帮我核查是否有可能误删其它软件的文件或后台服务，并标出哪些需要优先停掉：",
            ""
        ]
        for item in items {
            let adminTag = item.requiresAdmin ? "[需要Admin]" : "[用户目录]"
            let sizeStr = item.sizeBytes > 0
                ? ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file)
                : "-"
            let pidStr = item.pid.map { " (PID \($0))" } ?? ""
            lines.append("- [\(item.confidence.displayName)] \(item.kind.rawValue)\(pidStr) \(adminTag): `\(item.path)` (\(sizeStr)) — \(item.reason)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Core Scanning Layers

    private static func scanAllLayers(
        tokens: MatchTokens,
        exactBundleID: String,
        appBundlePath: String?,
        otherInstalledBundleIDs: Set<String>,
        roots: ScanRoots,
        includeRunningProcesses: Bool,
        computeSizes: Bool
    ) -> [LeftoverItem] {
        var results: [LeftoverItem] = []
        let fm = FileManager.default

        // Layer 1: Running Processes
        if includeRunningProcesses {
            results.append(contentsOf: scanRunningProcesses(
                tokens: tokens,
                exactBundleID: exactBundleID,
                appBundlePath: appBundlePath,
                otherInstalledBundleIDs: otherInstalledBundleIDs
            ))
        }

        // Layer 2: LaunchDaemons & LaunchAgents
        let plistDirs: [(URL, LeftoverKind, Bool)] = [
            (roots.systemLibrary.appendingPathComponent("LaunchDaemons"), .launchDaemon, true),
            (roots.systemLibrary.appendingPathComponent("LaunchAgents"), .launchAgent, true),
            (roots.userLibrary.appendingPathComponent("LaunchAgents"), .launchAgent, false)
        ]

        for (dir, kind, isAdmin) in plistDirs {
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for plistURL in entries where plistURL.pathExtension.lowercased() == "plist" {
                let fileName = plistURL.deletingPathExtension().lastPathComponent
                if isSafelisted(name: fileName) { continue }
                let details = parsePlist(at: plistURL)
                let label = details?.label ?? fileName
                if belongsToOtherInstalledApp(label, otherInstalledBundleIDs: otherInstalledBundleIDs) { continue }

                if let confidence = evaluateMatch(
                    candidateName: "\(fileName) \(label) \(details?.programPath ?? "")",
                    tokens: tokens,
                    exactBundleID: exactBundleID,
                    appBundlePath: appBundlePath,
                    plistDetails: details
                ) {
                    var reasonParts: [String] = ["Label: \(label)"]
                    if details?.runAtLoad == true { reasonParts.append("RunAtLoad") }
                    if details?.keepAlive == true { reasonParts.append("KeepAlive") }
                    if let prog = details?.programPath ?? details?.programArguments.first {
                        reasonParts.append("Exec: \(prog)")
                    }
                    results.append(
                        LeftoverItem(
                            kind: kind,
                            path: plistURL.path,
                            label: plistURL.lastPathComponent,
                            requiresAdmin: isAdmin,
                            confidence: confidence,
                            reason: reasonParts.joined(separator: " · "),
                            sizeBytes: computeSizes ? singleFileSize(at: plistURL) : 0
                        )
                    )
                }
            }
        }

        // Layer 3: PrivilegedHelperTools
        let helpersDir = roots.systemLibrary.appendingPathComponent("PrivilegedHelperTools")
        if let helpers = try? fm.contentsOfDirectory(at: helpersDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for helperURL in helpers {
                let name = helperURL.lastPathComponent
                if isSafelisted(name: name) || belongsToOtherInstalledApp(name, otherInstalledBundleIDs: otherInstalledBundleIDs) { continue }
                if let confidence = evaluateMatch(
                    candidateName: name,
                    tokens: tokens,
                    exactBundleID: exactBundleID,
                    appBundlePath: nil,
                    plistDetails: nil
                ) {
                    results.append(
                        LeftoverItem(
                            kind: .privilegedHelper,
                            path: helperURL.path,
                            label: name,
                            requiresAdmin: true,
                            confidence: confidence,
                            reason: "位于 /Library/PrivilegedHelperTools 的系统特权辅助程序",
                            sizeBytes: computeSizes ? pathSize(at: helperURL) : 0
                        )
                    )
                }
            }
        }

        // Layer 4: User & System Library folders
        let userLibraryChecks: [(String, LeftoverKind)] = [
            ("Application Support", .appSupport),
            ("Caches", .cache),
            ("Preferences", .preferences),
            ("WebKit", .webkit),
            ("HTTPStorages", .cache),
            ("Containers", .container),
            ("Group Containers", .container),
            ("Logs", .logs),
            ("Saved Application State", .cache)
        ]

        for (subdir, kind) in userLibraryChecks {
            let dir = roots.userLibrary.appendingPathComponent(subdir)
            results.append(contentsOf: scanDirectoryEntries(
                dir: dir,
                kind: kind,
                requiresAdmin: false,
                tokens: tokens,
                exactBundleID: exactBundleID,
                otherInstalledBundleIDs: otherInstalledBundleIDs,
                reasonPrefix: "用户目录 \(subdir)",
                computeSizes: computeSizes
            ))
        }

        let sysSupportDir = roots.systemLibrary.appendingPathComponent("Application Support")
        results.append(contentsOf: scanDirectoryEntries(
            dir: sysSupportDir,
            kind: .appSupport,
            requiresAdmin: true,
            tokens: tokens,
            exactBundleID: exactBundleID,
            otherInstalledBundleIDs: otherInstalledBundleIDs,
            reasonPrefix: "系统级 Application Support",
            computeSizes: computeSizes
        ))

        // Layer 5: Runtime / Lock files (/var/run, /tmp)
        for runtimeDir in roots.runtimeDirs {
            let isAdmin = runtimeDir.path.hasPrefix("/var/")
            results.append(contentsOf: scanDirectoryEntries(
                dir: runtimeDir,
                kind: .runtimeFile,
                requiresAdmin: isAdmin,
                tokens: tokens,
                exactBundleID: exactBundleID,
                otherInstalledBundleIDs: otherInstalledBundleIDs,
                reasonPrefix: "位于 \(runtimeDir.path) 的运行时/锁文件",
                computeSizes: computeSizes
            ))
        }

        // Layer 6: Stray installer archives in /Applications (e.g. "Clash Verge.zip")
        for appDir in roots.applicationDirs {
            guard let entries = try? fm.contentsOfDirectory(at: appDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for entry in entries {
                let ext = entry.pathExtension.lowercased()
                guard ext == "zip" || ext == "dmg" || ext == "pkg" else { continue }
                let baseName = entry.deletingPathExtension().lastPathComponent
                if let confidence = evaluateMatch(
                    candidateName: baseName,
                    tokens: tokens,
                    exactBundleID: exactBundleID,
                    appBundlePath: nil,
                    plistDetails: nil
                ) {
                    let needsAdmin = !fm.isWritableFile(atPath: appDir.path)
                    results.append(
                        LeftoverItem(
                            kind: .installerArchive,
                            path: entry.path,
                            label: entry.lastPathComponent,
                            requiresAdmin: needsAdmin,
                            confidence: confidence,
                            reason: "应用程序目录遗留的安装压缩包",
                            sizeBytes: computeSizes ? pathSize(at: entry) : 0
                        )
                    )
                }
            }
        }

        return results
    }

    private static func scanDirectoryEntries(
        dir: URL,
        kind: LeftoverKind,
        requiresAdmin: Bool,
        tokens: MatchTokens,
        exactBundleID: String,
        otherInstalledBundleIDs: Set<String>,
        reasonPrefix: String,
        computeSizes: Bool
    ) -> [LeftoverItem] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var matched: [LeftoverItem] = []
        for entry in entries {
            let rawName = entry.lastPathComponent
            let strippedName = rawName
                .replacingOccurrences(of: ".plist", with: "")
                .replacingOccurrences(of: ".savedState", with: "")
            if isSafelisted(name: strippedName) { continue }
            if belongsToOtherInstalledApp(strippedName, otherInstalledBundleIDs: otherInstalledBundleIDs) { continue }

            if let confidence = evaluateMatch(
                candidateName: strippedName,
                tokens: tokens,
                exactBundleID: exactBundleID,
                appBundlePath: nil,
                plistDetails: nil
            ) {
                matched.append(
                    LeftoverItem(
                        kind: kind,
                        path: entry.path,
                        label: rawName,
                        requiresAdmin: requiresAdmin,
                        confidence: confidence,
                        reason: reasonPrefix,
                        sizeBytes: computeSizes ? pathSize(at: entry) : 0
                    )
                )
            }
        }
        return matched
    }

    private static func scanRunningProcesses(
        tokens: MatchTokens,
        exactBundleID: String,
        appBundlePath: String?,
        otherInstalledBundleIDs: Set<String>
    ) -> [LeftoverItem] {
        let output = runTool("/bin/ps", arguments: ["-axo", "pid=,uid=,comm="])
        guard output.exitCode == 0 else { return [] }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        var items: [LeftoverItem] = []

        for line in output.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 2, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count == 3,
                  let pid = Int32(parts[0]),
                  let procUID = UInt32(parts[1]) else { continue }
            if pid == selfPID { continue }

            let commPath = String(parts[2])
            let execName = URL(fileURLWithPath: commPath).lastPathComponent
            if isSafelisted(name: execName) { continue }

            // Never falsely flag processes running inside another installed .app bundle!
            if let otherBundle = extractAppBundlePath(from: commPath),
               let appBundlePath,
               otherBundle != appBundlePath {
                continue
            }
            if belongsToOtherInstalledApp(commPath, otherInstalledBundleIDs: otherInstalledBundleIDs) {
                continue
            }

            var confidence: MatchConfidence?
            if let appBundlePath, commPath.hasPrefix(appBundlePath + "/") {
                confidence = .high
            } else if !exactBundleID.isEmpty && commPath.localizedCaseInsensitiveContains(exactBundleID) {
                confidence = .high
            } else if let slug = tokens.normalizedSlug,
                      slug.count >= 4,
                      execName.lowercased().replacingOccurrences(of: "-", with: "").contains(slug) {
                // Only match executable name directly (prevents matching unrelated sidecars like mihomo).
                confidence = .high
            }

            if let confidence {
                let isRoot = (procUID == 0)
                items.append(
                    LeftoverItem(
                        kind: .runningProcess,
                        path: commPath,
                        label: execName,
                        pid: pid,
                        requiresAdmin: isRoot,
                        confidence: confidence,
                        reason: isRoot ? "Root 权限常驻后台进程 (PID \(pid))" : "运行中后台进程 (PID \(pid))",
                        sizeBytes: 0
                    )
                )
            }
        }
        return items
    }

    // MARK: - Matching Logic

    private struct MatchTokens {
        var exactNameLower: String
        var normalizedSlug: String?
        var hyphenSlug: String?
        var bundleTail: String?
        var significantTokens: [String]
    }

    private static func buildMatchTokens(appName: String, bundleID: String) -> MatchTokens {
        let lowerName = appName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = lowerName.unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
        let hyphen = lowerName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")

        let bundleTail = bundleID
            .split(separator: ".")
            .last
            .map { String($0).lowercased() }

        var tokens = Set<String>()
        if slug.count >= 4 { tokens.insert(slug) }
        if hyphen.count >= 4 { tokens.insert(hyphen) }
        if let bundleTail, bundleTail.count >= 4 {
            tokens.insert(bundleTail)
            let tailSlug = bundleTail.unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
            if tailSlug.count >= 4 { tokens.insert(tailSlug) }
        }

        return MatchTokens(
            exactNameLower: lowerName,
            normalizedSlug: slug.isEmpty ? nil : slug,
            hyphenSlug: hyphen.isEmpty ? nil : hyphen,
            bundleTail: bundleTail,
            significantTokens: Array(tokens)
        )
    }

    private static func evaluateMatch(
        candidateName: String,
        tokens: MatchTokens,
        exactBundleID: String,
        appBundlePath: String?,
        plistDetails: PlistDetails?
    ) -> MatchConfidence? {
        let candidateLower = candidateName.lowercased()

        if let appBundlePath,
           let details = plistDetails,
           let execPath = details.programPath ?? details.programArguments.first,
           execPath.hasPrefix(appBundlePath + "/") {
            return .high
        }

        if !exactBundleID.isEmpty && candidateLower.contains(exactBundleID.lowercased()) {
            return .high
        }

        let candidateNormalized = candidateLower
            .unicodeScalars
            .filter(CharacterSet.alphanumerics.contains)
            .map(String.init)
            .joined()

        if let slug = tokens.normalizedSlug, slug.count >= 4 {
            if candidateNormalized == slug {
                return .high
            }
            if candidateNormalized.contains(slug) {
                return .medium
            }
        }

        if let hyphen = tokens.hyphenSlug, hyphen.count >= 4, candidateLower.contains(hyphen) {
            return .medium
        }

        for token in tokens.significantTokens where token.count >= 5 {
            if candidateLower.contains(token) || candidateNormalized.contains(token) {
                return .low
            }
        }

        return nil
    }

    private static func installedBundleIDs(excluding bundleID: String?, roots: ScanRoots) -> Set<String> {
        let apps = listInstalledApps(roots: roots, computeSizes: false)
        let excluded = bundleID?.lowercased()
        return Set(apps.compactMap { app in
            let id = app.bundleID.lowercased()
            guard !id.isEmpty, id != excluded else { return nil }
            return id
        })
    }

    private static func listSystemAppBundleIDs(roots: ScanRoots) -> Set<String> {
        let fm = FileManager.default
        var ids = Set<String>()
        for dir in roots.systemApplicationDirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for url in items where url.pathExtension.lowercased() == "app" {
                let infoURL = url.appendingPathComponent("Contents/Info.plist")
                if let dict = NSDictionary(contentsOf: infoURL) as? [String: Any],
                   let id = dict["CFBundleIdentifier"] as? String {
                    ids.insert(id.lowercased())
                }
            }
        }
        return ids
    }

    private static func belongsToOtherInstalledApp(_ candidate: String, otherInstalledBundleIDs: Set<String>) -> Bool {
        let lower = candidate.lowercased()
        for otherID in otherInstalledBundleIDs {
            if lower.contains(otherID) {
                return true
            }
        }
        return false
    }

    private static func bundleIDMatchesTokens(_ bundleID: String, tokens: MatchTokens) -> Bool {
        let lower = bundleID.lowercased()
        if let slug = tokens.normalizedSlug,
           lower.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "-", with: "").contains(slug) {
            return true
        }
        if let hyphen = tokens.hyphenSlug, lower.contains(hyphen) {
            return true
        }
        return false
    }

    private static func bundleMatchesAnyKnownApp(
        _ candidate: String,
        knownIDs: Set<String>,
        knownNames: Set<String>
    ) -> Bool {
        let lower = candidate.lowercased()
        for known in knownIDs {
            if lower == known || lower.hasPrefix(known + ".") || known.hasPrefix(lower + ".") {
                return true
            }
            if let last = known.split(separator: ".").last.map(String.init), last.count >= 4 {
                if lower.contains(last) { return true }
            }
        }
        let collapsed = lower.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ".", with: "")
        for name in knownNames where name.count >= 4 {
            if collapsed.contains(name) { return true }
        }
        return false
    }

    private static func normalizeTokens(from name: String) -> [String] {
        let collapsed = name.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
        return collapsed.isEmpty ? [] : [collapsed]
    }

    private static func looksLikeReverseDNS(_ value: String) -> Bool {
        let parts = value.split(separator: ".")
        guard parts.count >= 3 else { return false }
        let tld = parts[0].lowercased()
        return ["com", "io", "org", "net", "dev", "app", "me", "co", "ai", "cn", "jp", "uk"].contains(tld)
    }

    private static func isSafelisted(name: String) -> Bool {
        let lower = name.lowercased()
        if safelistExactNames.contains(lower) { return true }
        return safelistPrefixes.contains { lower.hasPrefix($0) }
    }

    private static func inferGroupIdentity(from identifier: String) -> (id: String, name: String) {
        let parts = identifier.split(separator: ".").map(String.init)
        if parts.count >= 3 {
            let groupID = parts.prefix(3).joined(separator: ".")
            let appToken = parts[2]
            return (groupID, appToken)
        }
        return (identifier, identifier)
    }

    private static func parsePlist(at url: URL) -> PlistDetails? {
        guard let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return PlistDetails(
            label: dict["Label"] as? String,
            programPath: dict["Program"] as? String,
            programArguments: (dict["ProgramArguments"] as? [String]) ?? [],
            runAtLoad: (dict["RunAtLoad"] as? Bool) ?? false,
            keepAlive: (dict["KeepAlive"] as? Bool) ?? false
        )
    }

    private static func extractAppBundlePath(from execPath: String) -> String? {
        guard let range = execPath.range(of: ".app/") else { return nil }
        return String(execPath[..<range.lowerBound]) + ".app"
    }

    private static func deduplicateLeftovers(_ items: [LeftoverItem]) -> [LeftoverItem] {
        var seen = Set<String>()
        var result: [LeftoverItem] = []
        for item in items {
            if seen.insert(item.id).inserted {
                result.append(item)
            }
        }
        return result
    }

    private static func sortLeftovers(_ items: [LeftoverItem]) -> [LeftoverItem] {
        items.sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence {
                return lhs.confidence > rhs.confidence
            }
            let lOrder = removalOrder(lhs.kind)
            let rOrder = removalOrder(rhs.kind)
            if lOrder != rOrder {
                return lOrder < rOrder
            }
            return lhs.sizeBytes > rhs.sizeBytes
        }
    }

    private static func removalOrder(_ kind: LeftoverKind) -> Int {
        switch kind {
        case .runningProcess: return 0
        case .launchDaemon: return 1
        case .launchAgent: return 2
        case .privilegedHelper: return 3
        case .appBundle: return 4
        case .runtimeFile: return 5
        case .appSupport: return 6
        case .container: return 7
        case .webkit: return 8
        case .preferences: return 9
        case .cache: return 10
        case .logs: return 11
        case .installerArchive: return 12
        }
    }

    public static func computeSize(at path: String) -> Int64 {
        pathSize(at: URL(fileURLWithPath: path))
    }

    private static func pathSize(at url: URL) -> Int64 {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if isDir.boolValue {
            return FileCleanerService.directoryUsage(at: url).bytes
        }
        return singleFileSize(at: url)
    }

    private static func singleFileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
    }

    private static func runTool(_ executablePath: String, arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return (-1, "", error.localizedDescription)
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }

    private static func posixSingleQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptStringEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
