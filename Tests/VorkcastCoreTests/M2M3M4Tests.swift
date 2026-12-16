import Foundation
import Testing
@testable import VorkcastCore

private func makeIsolatedDir(name: String = UUID().uuidString) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vorkcast-m234-\(name)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite("VorkcastCore M2, M3 & M4 Tests")
struct M2M3M4Tests {

    // MARK: - M2: PackageProjectScanner

    @Test("PackageProjectScanner detects package managers, skips node_modules/.git, and sorts scripts")
    func packageProjectScanner() throws {
        let root = try makeIsolatedDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let appA = root.appendingPathComponent("web-app")
        let appB = root.appendingPathComponent("bun-tool")
        let ignoredNodeModules = appA.appendingPathComponent("node_modules/nested-pkg")
        let ignoredGit = appA.appendingPathComponent(".git/hooks-pkg")

        try FileManager.default.createDirectory(at: appA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: appB, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignoredNodeModules, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ignoredGit, withIntermediateDirectories: true)

        try """
        {
          "name": "web-app",
          "version": "1.2.0",
          "scripts": {
            "zebra": "echo z",
            "build": "vite build",
            "dev": "vite"
          }
        }
        """.write(to: appA.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "".write(to: appA.appendingPathComponent("pnpm-lock.yaml"), atomically: true, encoding: .utf8)

        try """
        {
          "name": "bun-tool",
          "scripts": {
            "start": "bun index.ts"
          }
        }
        """.write(to: appB.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try "".write(to: appB.appendingPathComponent("bun.lock"), atomically: true, encoding: .utf8)

        try """
        { "name": "should-ignore-nm" }
        """.write(to: ignoredNodeModules.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        try """
        { "name": "should-ignore-git" }
        """.write(to: ignoredGit.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)

        let results = PackageProjectScanner.scan(roots: [root.path], maxDepth: 4)
        #expect(results.count == 2)
        #expect(!results.contains(where: { $0.name.hasPrefix("should-ignore") }))

        let web = try #require(results.first(where: { $0.name == "web-app" }))
        #expect(web.packageManager == .pnpm)
        #expect(web.scripts.map(\.name) == ["dev", "build", "zebra"])

        let bunTool = try #require(results.first(where: { $0.name == "bun-tool" }))
        #expect(bunTool.packageManager == .bun)
    }

    // MARK: - M2: ShortcutInspector

    @Test("ShortcutInspector AX modifier formatting, custom JSON loading, and filtering")
    func shortcutInspectorLogic() throws {
        // Default Command (bit 3 unset -> ⌘)
        #expect(ShortcutInspector.formatAXShortcut(cmdChar: "c", virtualKey: nil, modifiers: 0) == "⌘C")
        // Shift + Command (bit 0 set, bit 3 unset)
        #expect(ShortcutInspector.formatAXShortcut(cmdChar: "p", virtualKey: nil, modifiers: 0x01) == "⇧⌘P")
        // Option + Control without Command (bits 1, 2, and 3 set)
        #expect(ShortcutInspector.formatAXShortcut(cmdChar: nil, virtualKey: 49, modifiers: 0x02 | 0x04 | 0x08) == "⌃⌥Space")
        // Missing both cmdChar and virtualKey returns nil
        #expect(ShortcutInspector.formatAXShortcut(cmdChar: nil, virtualKey: nil, modifiers: 0) == nil)

        let dir = try makeIsolatedDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let custom = CustomShortcutFile(shortcuts: [
            CustomShortcutEntry(section: "Navigation", title: "Quick Open", shortcut: "⌘P"),
            CustomShortcutEntry(section: "Terminal", title: "Toggle Terminal", shortcut: "⌃`")
        ])
        let data = try JSONEncoder().encode(custom)
        try data.write(to: dir.appendingPathComponent("com.example.editor.json"))

        let loaded = try #require(ShortcutInspector.loadCustomShortcuts(bundleID: "com.example.editor", directory: dir))
        #expect(loaded.count == 2)

        let groups = [
            AppShortcutGroup(sectionName: "Navigation", shortcuts: [
                AppShortcut(menuSection: "Navigation", title: "Quick Open", shortcutDisplay: "⌘P", breadcrumb: "Quick Open")
            ]),
            AppShortcutGroup(sectionName: "Terminal", shortcuts: [
                AppShortcut(menuSection: "Terminal", title: "Toggle Terminal", shortcutDisplay: "⌃`", breadcrumb: "Toggle Terminal")
            ])
        ]
        let filtered = ShortcutInspector.filter(groups: groups, query: "Terminal")
        #expect(filtered.count == 1)
        #expect(filtered[0].sectionName == "Terminal")
    }

    // MARK: - M3: FileCleanerService

    @Test("FileCleanerService scans sizes, preserves parent cache dir on clean, and builds agent prompt")
    func fileCleanerService() throws {
        let root = try makeIsolatedDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let cacheDir = root.appendingPathComponent("npm-cache", isDirectory: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let payload = Data(repeating: 0x41, count: 4096)
        try payload.write(to: cacheDir.appendingPathComponent("blob.bin"))

        let target = CleanerTarget(
            id: "test-npm",
            name: "Test npm Cache",
            category: .developer,
            path: cacheDir.path,
            safetyLevel: .safe,
            description: "Test cache",
            isSelected: true,
            trashInsteadOfDelete: false,
            deleteContentsOnly: true
        )

        let scanned = FileCleanerService.scan(targets: [target])
        #expect(scanned.count == 1)
        #expect(scanned[0].exists == true)
        #expect(scanned[0].fileCount == 1)
        #expect(scanned[0].sizeBytes >= 4096)

        let prompt = FileCleanerService.buildAgentReviewPrompt(targets: scanned)
        #expect(prompt.contains("Test npm Cache"))

        let report = FileCleanerService.clean(targets: scanned)
        #expect(report.deletedCount == 1)
        #expect(report.failedPaths.isEmpty)
        // Parent cache folder must remain intact
        #expect(FileManager.default.fileExists(atPath: cacheDir.path))
        let children = try FileManager.default.contentsOfDirectory(atPath: cacheDir.path)
        #expect(children.isEmpty)
    }

    // MARK: - M3: AppUninstallerService

    @Test("AppUninstallerService detects LaunchDaemons, helpers, caches, keyword leftovers, and protects unrelated apps")
    func appUninstallerService() throws {
        let root = try makeIsolatedDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let appsDir = root.appendingPathComponent("Applications")
        let sysAppsDir = root.appendingPathComponent("SystemApplications")
        let userLib = root.appendingPathComponent("UserLibrary")
        let sysLib = root.appendingPathComponent("SystemLibrary")
        let runDir = root.appendingPathComponent("var_run")

        for url in [
            appsDir,
            sysAppsDir,
            userLib.appendingPathComponent("Caches"),
            userLib.appendingPathComponent("Preferences"),
            userLib.appendingPathComponent("WebKit"),
            sysLib.appendingPathComponent("LaunchDaemons"),
            sysLib.appendingPathComponent("PrivilegedHelperTools"),
            sysLib.appendingPathComponent("Application Support"),
            runDir
        ] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        // Create an unrelated installed app (io.github.skyiimaple.wisp) that must NOT be flagged
        let wispApp = appsDir.appendingPathComponent("Wisp.app/Contents")
        try FileManager.default.createDirectory(at: wispApp, withIntermediateDirectories: true)
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>CFBundleIdentifier</key><string>io.github.skyiimaple.wisp</string>
            <key>CFBundleName</key><string>Wisp</string>
        </dict></plist>
        """.write(to: wispApp.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)

        let wispCache = userLib.appendingPathComponent("Caches/io.github.skyiimaple.wisp")
        try FileManager.default.createDirectory(at: wispCache, withIntermediateDirectories: true)

        // Simulate leftovers of already-deleted Clash Verge (io.github.clash-verge-rev.clash-verge-rev)
        let daemonPlist = sysLib.appendingPathComponent("LaunchDaemons/io.github.clash-verge-rev.clash-verge-rev.service.plist")
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
            <key>Label</key><string>io.github.clash-verge-rev.clash-verge-rev.service</string>
            <key>ProgramArguments</key><array><string>/Library/PrivilegedHelperTools/io.github.clash-verge-rev.clash-verge-rev.service.bundle</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><true/>
        </dict></plist>
        """.write(to: daemonPlist, atomically: true, encoding: .utf8)

        let helper = sysLib.appendingPathComponent("PrivilegedHelperTools/io.github.clash-verge-rev.clash-verge-rev.service.bundle")
        try Data("bin".utf8).write(to: helper)

        let cache = userLib.appendingPathComponent("Caches/io.github.clash-verge-rev.clash-verge-rev")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try Data("cache".utf8).write(to: cache.appendingPathComponent("data.db"))

        let strayZip = appsDir.appendingPathComponent("Clash Verge.zip")
        try Data("zip".utf8).write(to: strayZip)

        let roots = AppUninstallerService.ScanRoots(
            applicationDirs: [appsDir],
            systemApplicationDirs: [sysAppsDir],
            userLibrary: userLib,
            systemLibrary: sysLib,
            runtimeDirs: [runDir]
        )

        // Keyword check
        let matched = AppUninstallerService.inspectByKeyword("clash-verge-rev", roots: roots, includeRunningProcesses: false)
        #expect(matched.contains(where: { $0.kind == .launchDaemon && $0.requiresAdmin && $0.reason.contains("RunAtLoad") }))
        #expect(matched.contains(where: { $0.kind == .privilegedHelper && $0.requiresAdmin }))
        #expect(matched.contains(where: { $0.kind == .cache && !$0.requiresAdmin }))
        #expect(!matched.contains(where: { $0.path.contains("skyiimaple.wisp") }))

        // Orphan discovery
        let orphans = AppUninstallerService.scanOrphans(roots: roots)
        #expect(orphans.contains(where: { $0.inferredBundleID.contains("clash-verge-rev") }))
        #expect(!orphans.contains(where: { $0.inferredBundleID.contains("skyiimaple.wisp") }))

        let prompt = AppUninstallerService.buildAgentReviewPrompt(targetName: "clash-verge-rev", items: matched)
        #expect(prompt.contains("LaunchDaemon"))
        #expect(prompt.contains("[需要Admin]"))
    }

    // MARK: - M4: Agents & Helpers

    @Test("Agents helpers: ANSICleaner, OpenAISSEClient, Hermes/Pi CLI arguments, and ExecutableResolver")
    func agentHelpers() {
        let stripped = ANSICleaner.strip("\u{001B}[32mHello\u{001B}[0m World")
        #expect(stripped == "Hello World")

        let sseChunk = OpenAISSEClient.parseSSEDataLine(#"data: {"choices":[{"delta":{"content":"Hi!"}}]}"#)
        #expect(sseChunk == "Hi!")
        #expect(OpenAISSEClient.parseSSEDataLine("data: [DONE]") == nil)
        #expect(OpenAISSEClient.parseSSEDataLine("event: ping") == nil)

        let hermesArgs = HermesAgentProvider.buildCLIArguments(
            prompt: "audit",
            sessionID: "sess-1",
            workingDirectory: "/tmp"
        )
        #expect(hermesArgs == ["chat", "-Q", "-q", "audit", "--resume", "sess-1", "--in", "/tmp"])

        let piNewArgs = PiAgentProvider.buildCLIArguments(prompt: "review", sessionID: nil)
        #expect(piNewArgs == ["--print", "--no-session", "review"])

        let piResumeArgs = PiAgentProvider.buildCLIArguments(prompt: "review", sessionID: "vk-123")
        #expect(piResumeArgs == ["--print", "--session-id", "vk-123", "review"])

        // System /bin/ls should always resolve via ExecutableResolver
        #expect(ExecutableResolver.resolve(binary: "ls") != nil)
    }
}
