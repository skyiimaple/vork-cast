import Foundation

/// Resolves and ensures Vorkcast's local application support directories.
public struct AppPaths: Sendable {
    public static let shared = AppPaths()

    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.baseDirectory = appSupport.appendingPathComponent("Vorkcast", isDirectory: true)
        }
    }

    public var databaseURL: URL {
        baseDirectory.appendingPathComponent("vorkcast.sqlite", isDirectory: false)
    }

    public var clipboardImagesDirectory: URL {
        baseDirectory.appendingPathComponent("clips", isDirectory: true)
    }

    public var defaultNotesDirectory: URL {
        baseDirectory.appendingPathComponent("notes", isDirectory: true)
    }

    public var shortcutsDirectory: URL {
        baseDirectory.appendingPathComponent("shortcuts", isDirectory: true)
    }

    public func ensureBaseDirectories() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: clipboardImagesDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: defaultNotesDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: shortcutsDirectory, withIntermediateDirectories: true)
    }
}
