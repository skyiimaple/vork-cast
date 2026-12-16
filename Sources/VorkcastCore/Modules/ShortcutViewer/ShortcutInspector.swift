import ApplicationServices
import Foundation

/// Inspects the active application's menu bar shortcuts via AXUIElement + optional per-app JSON overrides.
public enum ShortcutInspector {
    public static func inspect(
        pid: pid_t,
        bundleID: String?,
        customShortcutsDirectory: URL? = nil
    ) -> [AppShortcutGroup] {
        var orderedSections: [String] = []
        var grouped: [String: [AppShortcut]] = [:]

        if PermissionChecker.checkAccessibility(prompt: false) {
            let appElement = AXUIElementCreateApplication(pid)
            if let menuBar = copyAttribute(appElement, attribute: kAXMenuBarAttribute) {
                let menuBarElement = menuBar as! AXUIElement
                if let topItems = copyChildren(menuBarElement) {
                    for topItem in topItems {
                        let sectionTitle = (copyStringAttribute(topItem, attribute: kAXTitleAttribute) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        // Skip the Apple menu (empty or apple glyph) when it only holds system shortcuts, keep named menus.
                        let normalizedSection = sectionTitle.isEmpty ? "App" : sectionTitle
                        if normalizedSection == "Apple" { continue }

                        var collected: [AppShortcut] = []
                        if let submenus = copyChildren(topItem) {
                            for submenu in submenus {
                                collectShortcuts(
                                    from: submenu,
                                    section: normalizedSection,
                                    pathPrefix: [],
                                    depth: 0,
                                    output: &collected
                                )
                            }
                        }

                        if !collected.isEmpty {
                            if grouped[normalizedSection] == nil {
                                orderedSections.append(normalizedSection)
                            }
                            grouped[normalizedSection, default: []].append(contentsOf: collected)
                        }
                    }
                }
            }
        }

        // Merge optional custom JSON supplement (<shortcutsDirectory>/<bundleID>.json).
        if let bundleID,
           let customShortcutsDirectory,
           let customEntries = loadCustomShortcuts(bundleID: bundleID, directory: customShortcutsDirectory) {
            for entry in customEntries {
                let section = entry.section.isEmpty ? "Custom" : entry.section
                let shortcut = AppShortcut(
                    menuSection: section,
                    title: entry.title,
                    shortcutDisplay: entry.shortcut,
                    breadcrumb: entry.title
                )
                if grouped[section] == nil {
                    orderedSections.append(section)
                }
                if !(grouped[section]?.contains(where: { $0.title == shortcut.title && $0.shortcutDisplay == shortcut.shortcutDisplay }) ?? false) {
                    grouped[section, default: []].append(shortcut)
                }
            }
        }

        return orderedSections.compactMap { section in
            guard let items = grouped[section], !items.isEmpty else { return nil }
            return AppShortcutGroup(sectionName: section, shortcuts: items)
        }
    }

    public static func loadCustomShortcuts(bundleID: String, directory: URL) -> [CustomShortcutEntry]? {
        let fileURL = directory.appendingPathComponent("\(bundleID).json", isDirectory: false)
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode(CustomShortcutFile.self, from: data) else {
            return nil
        }
        return decoded.shortcuts
    }

    public static func filter(groups: [AppShortcutGroup], query: String) -> [AppShortcutGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return groups }

        return groups.compactMap { group in
            let sectionMatches = group.sectionName.localizedCaseInsensitiveContains(trimmed)
            let filtered = sectionMatches
                ? group.shortcuts
                : group.shortcuts.filter {
                    $0.title.localizedCaseInsensitiveContains(trimmed)
                        || $0.breadcrumb.localizedCaseInsensitiveContains(trimmed)
                        || $0.shortcutDisplay.localizedCaseInsensitiveContains(trimmed)
                }
            guard !filtered.isEmpty else { return nil }
            return AppShortcutGroup(sectionName: group.sectionName, shortcuts: filtered)
        }
    }

    /// Formats AXMenuItemCmdChar + AXMenuItemCmdVirtualKey + AXMenuItemCmdModifiers.
    /// Note: in AXUIElement, Command (⌘) is active by default unless bit 3 (0x08 / kMenuNoCommandModifier) is set.
    public static func formatAXShortcut(cmdChar: String?, virtualKey: Int?, modifiers: Int) -> String? {
        let trimmedChar = cmdChar?.trimmingCharacters(in: .controlCharacters)
        let keyLabel: String?

        if let virtualKey, let mapped = virtualKeyDisplayName(virtualKey) {
            keyLabel = mapped
        } else if let trimmedChar, !trimmedChar.isEmpty {
            keyLabel = trimmedChar.uppercased()
        } else {
            keyLabel = nil
        }

        guard let keyLabel else { return nil }

        var prefix = ""
        if modifiers & 0x04 != 0 { prefix += "⌃" }
        if modifiers & 0x02 != 0 { prefix += "⌥" }
        if modifiers & 0x01 != 0 { prefix += "⇧" }
        if modifiers & 0x08 == 0 { prefix += "⌘" }

        return "\(prefix)\(keyLabel)"
    }

    // MARK: - Private AX Helpers

    private static func collectShortcuts(
        from element: AXUIElement,
        section: String,
        pathPrefix: [String],
        depth: Int,
        output: inout [AppShortcut]
    ) {
        guard depth <= 5, output.count < 600 else { return }
        guard let children = copyChildren(element) else { return }

        for child in children {
            if output.count >= 600 { return }

            let title = (copyStringAttribute(child, attribute: kAXTitleAttribute) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if title.isEmpty { continue }

            let cmdChar = copyStringAttribute(child, attribute: kAXMenuItemCmdCharAttribute)
            let virtualKey = copyIntAttribute(child, attribute: kAXMenuItemCmdVirtualKeyAttribute)
            let modifiers = copyIntAttribute(child, attribute: kAXMenuItemCmdModifiersAttribute) ?? 0

            if let display = formatAXShortcut(cmdChar: cmdChar, virtualKey: virtualKey, modifiers: modifiers) {
                let breadcrumb = (pathPrefix + [title]).joined(separator: " → ")
                output.append(
                    AppShortcut(
                        menuSection: section,
                        title: title,
                        shortcutDisplay: display,
                        breadcrumb: breadcrumb
                    )
                )
            }

            if let nested = copyChildren(child), !nested.isEmpty {
                for subElement in nested {
                    collectShortcuts(
                        from: subElement,
                        section: section,
                        pathPrefix: pathPrefix + [title],
                        depth: depth + 1,
                        output: &output
                    )
                }
            }
        }
    }

    private static func copyAttribute(_ element: AXUIElement, attribute: String) -> AnyObject? {
        var value: AnyObject?
        let err = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard err == .success else { return nil }
        return value
    }

    private static func copyChildren(_ element: AXUIElement) -> [AXUIElement]? {
        guard let value = copyAttribute(element, attribute: kAXChildrenAttribute) as? [AXUIElement] else {
            return nil
        }
        return value
    }

    private static func copyStringAttribute(_ element: AXUIElement, attribute: String) -> String? {
        copyAttribute(element, attribute: attribute) as? String
    }

    private static func copyIntAttribute(_ element: AXUIElement, attribute: String) -> Int? {
        if let num = copyAttribute(element, attribute: attribute) as? NSNumber {
            return num.intValue
        }
        return nil
    }

    private static func virtualKeyDisplayName(_ keyCode: Int) -> String? {
        switch keyCode {
        case 36, 76: return "↩"
        case 48: return "⇥"
        case 49: return "Space"
        case 51: return "⌫"
        case 53: return "⎋"
        case 117: return "⌦"
        case 115: return "↖"
        case 119: return "↘"
        case 116: return "⇞"
        case 121: return "⇟"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        default: return nil
        }
    }
}
