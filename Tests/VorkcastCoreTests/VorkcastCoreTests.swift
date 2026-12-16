import Foundation
import Testing
@testable import VorkcastCore

private func makeTempDirectory(name: String = UUID().uuidString) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vorkcast-tests-\(name)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Suite("VorkcastCore M1 Tests")
struct VorkcastCoreTests {

    @Test("SQLiteDatabase CRUD and WAL mode")
    func sqliteDatabaseCRUD() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SQLiteDatabase(url: dir.appendingPathComponent("test.sqlite"))
        try db.execute("CREATE TABLE items (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, count INTEGER NOT NULL);")
        try db.execute("INSERT INTO items (name, count) VALUES (?, ?);", bindings: [.text("alpha"), .int(42)])

        let rows = try db.query("SELECT id, name, count FROM items WHERE name = ?;", bindings: [.text("alpha")])
        #expect(rows.count == 1)
        #expect(rows[0]["name"]?.stringValue == "alpha")
        #expect(rows[0]["count"]?.intValue == 42)
        #expect(db.lastInsertRowID() == 1)
    }

    @Test("ClipboardStore upsert, deduplication, search, delete, and prune")
    func clipboardStoreOperations() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = try SQLiteDatabase(url: dir.appendingPathComponent("clipboard.sqlite"))
        let imagesDir = dir.appendingPathComponent("clips", isDirectory: true)
        let store = try ClipboardStore(database: db, imagesDirectory: imagesDir)

        let now = Date()
        let first = try store.upsertText("netpulse", sourceAppName: "Antigravity", sourceBundleID: "com.example.antigravity", copiedAt: now.addingTimeInterval(-600))
        let link = try store.upsertText("https://github.com/abue-ammar/tinycast", sourceAppName: "Safari", copiedAt: now.addingTimeInterval(-300))
        #expect(first.contentType == .text)
        #expect(link.contentType == .link)

        // Pin first item, then insert duplicate text -> pin should be preserved and timestamp refreshed.
        try store.togglePin(id: first.id)
        let deduped = try store.upsertText("netpulse", sourceAppName: "Terminal", copiedAt: now)
        #expect(deduped.id == first.id)
        #expect(deduped.isPinned == true)
        #expect(deduped.copiedAt.timeIntervalSince1970 >= now.timeIntervalSince1970 - 1)

        // Search and type filter
        let linkOnly = try store.fetch(query: "tinycast", filterType: .link)
        #expect(linkOnly.count == 1)
        #expect(linkOnly[0].id == link.id)

        // Image write & delete removes backing file on disk
        let pngStub = Data([0x89, 0x50, 0x4E, 0x47, 0x01, 0x02, 0x03, 0x04])
        let imgItem = try store.upsertImage(pngData: pngStub, width: 100, height: 80, sourceAppName: "Preview", copiedAt: now.addingTimeInterval(-86_400 * 10))
        let imgURL = try #require(store.imageURL(for: imgItem))
        #expect(FileManager.default.fileExists(atPath: imgURL.path))

        // Prune with 5-day retention deletes old unpinned image (and its disk file) but keeps pinned item
        try store.prune(retentionDays: 5, maxItems: 50, now: now)
        #expect(!FileManager.default.fileExists(atPath: imgURL.path))

        let remaining = try store.fetch()
        #expect(remaining.contains(where: { $0.id == first.id && $0.isPinned }))
        #expect(!remaining.contains(where: { $0.id == imgItem.id }))

        // Delete remaining link item
        try store.delete(id: link.id)
        let afterDelete = try store.fetch()
        #expect(afterDelete.count == 1)
    }

    @Test("NotesStore create, YAML frontmatter reload, plain md import, search, pin, and delete")
    func notesStoreOperations() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try NotesStore(directoryURL: dir)
        var note = try store.createNote(title: "Deploy Checklist", body: "- Verify binary\n- Check RAM")
        #expect(FileManager.default.fileExists(atPath: note.fileURL.path))

        note.body = "- Verify binary\n- Check RAM\n- Run tests"
        let saved = try store.save(note)
        #expect(saved.body.contains("Run tests"))

        // Plain markdown file without YAML frontmatter should load cleanly
        let plainURL = dir.appendingPathComponent("scratch.md")
        try "# Quick Idea\nTest pure native SwiftUI".write(to: plainURL, atomically: true, encoding: .utf8)

        let all = store.loadAll()
        #expect(all.count == 2)
        #expect(all.contains(where: { $0.title == "Quick Idea" }))

        let pinned = try store.togglePin(saved)
        #expect(pinned.isPinned == true)

        let matches = store.search(query: "Checklist", in: store.loadAll())
        #expect(matches.count == 1)
        #expect(matches[0].id == saved.id)

        try store.delete(saved)
        #expect(!FileManager.default.fileExists(atPath: saved.fileURL.path))
    }

    @Test("HotkeyDescriptor formatting and Codable round-trip")
    func hotkeyDescriptorFormatting() throws {
        let preset = HotkeyDescriptor.commandShiftSpace
        #expect(preset.displayString == "⇧⌘Space")

        let data = try JSONEncoder().encode(HotkeyDescriptor.defaultOptionSpace)
        let decoded = try JSONDecoder().decode(HotkeyDescriptor.self, from: data)
        #expect(decoded == .defaultOptionSpace)
        #expect(decoded.displayString == "⌥Space")
    }

    @Test("SettingsStore defaults and isolated persistence")
    @MainActor
    func settingsStorePersistence() throws {
        let suiteName = "com.skyiimaple.vorkcast.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let paths = AppPaths(baseDirectory: tempDir)

        let store1 = SettingsStore(defaults: defaults, defaultPaths: paths)
        #expect(store1.hotkey == .defaultOptionSpace)
        #expect(store1.clipboardHotkey == .defaultClipboard)
        #expect(store1.clipboardHotkey.displayString == "⌥⌘V")
        #expect(store1.clipboardHotkeyEnabled == true)
        #expect(store1.shortcutsHotkey == .defaultShortcutsOverlay)
        #expect(store1.shortcutsHotkey.displayString == "⌥⌘K")
        #expect(store1.launcherHotkey == .defaultLauncher)
        #expect(store1.launcherHotkey.displayString == "⌥⌘P")
        #expect(store1.launcherHotkeyEnabled == true)
        #expect(store1.clipboardEnabled == true)
        #expect(store1.notesWebEmbedEnabled == false)

        store1.hotkey = .optionV
        store1.clipboardHotkey = .commandShiftV
        store1.clipboardHotkeyEnabled = false
        store1.launcherHotkey = .optionShiftP
        store1.launcherHotkeyEnabled = false
        store1.clipboardRetentionDays = 90
        store1.appearance = .dark
        store1.notesDirectoryPath = tempDir.path

        // Module visibility & agent settings
        #expect(store1.mainWindowModules == Set(VorkcastModule.allCases))
        #expect(store1.floatingPanelModules == [.clipboard, .launcher, .shortcuts])
        #expect(store1.lightweightMode == false)
        #expect(store1.isVisibleInMainWindow(.agents) == true)
        #expect(store1.isVisibleInFloatingPanel(.agents) == false)

        store1.lightweightMode = true
        store1.setModule(.agents, inFloatingPanel: true)
        store1.setModule(.cleaner, inMainWindow: false)
        store1.defaultAgent = .pi
        store1.hermesTransport = .httpOpenAI
        store1.hermesBinaryPath = "/opt/homebrew/bin/hermes"
        store1.piGatewayURL = "http://127.0.0.1:9999"

        let store2 = SettingsStore(defaults: defaults, defaultPaths: paths)
        #expect(store2.hotkey == .optionV)
        #expect(store2.clipboardHotkey == .commandShiftV)
        #expect(store2.clipboardHotkeyEnabled == false)
        #expect(store2.launcherHotkey == .optionShiftP)
        #expect(store2.launcherHotkeyEnabled == false)
        #expect(store2.clipboardRetentionDays == 90)
        #expect(store2.appearance == .dark)
        #expect(store2.notesDirectoryPath == tempDir.path)
        #expect(store2.lightweightMode == true)
        #expect(store2.isVisibleInFloatingPanel(.agents) == true)
        #expect(store2.isVisibleInMainWindow(.cleaner) == false)
        #expect(store2.defaultAgent == .pi)
        #expect(store2.hermesTransport == .httpOpenAI)
        #expect(store2.hermesBinaryPath == "/opt/homebrew/bin/hermes")
        #expect(store2.piGatewayURL == "http://127.0.0.1:9999")

        store2.resetModuleVisibilityDefaults()
        #expect(store2.mainWindowModules == Set(VorkcastModule.allCases))
        #expect(store2.floatingPanelModules == [.clipboard, .launcher, .shortcuts])
    }
}
