import Foundation

public struct AppShortcut: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let menuSection: String
    public let title: String
    public let shortcutDisplay: String
    public let breadcrumb: String

    public init(menuSection: String, title: String, shortcutDisplay: String, breadcrumb: String) {
        self.id = "\(menuSection)|\(breadcrumb)|\(shortcutDisplay)"
        self.menuSection = menuSection
        self.title = title
        self.shortcutDisplay = shortcutDisplay
        self.breadcrumb = breadcrumb
    }
}

public struct AppShortcutGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let sectionName: String
    public let shortcuts: [AppShortcut]

    public init(sectionName: String, shortcuts: [AppShortcut]) {
        self.id = sectionName
        self.sectionName = sectionName
        self.shortcuts = shortcuts
    }
}

public struct CustomShortcutEntry: Codable, Equatable, Sendable {
    public var section: String
    public var title: String
    public var shortcut: String

    public init(section: String, title: String, shortcut: String) {
        self.section = section
        self.title = title
        self.shortcut = shortcut
    }
}

public struct CustomShortcutFile: Codable, Equatable, Sendable {
    public var shortcuts: [CustomShortcutEntry]

    public init(shortcuts: [CustomShortcutEntry]) {
        self.shortcuts = shortcuts
    }
}
