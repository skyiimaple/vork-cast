import AppKit
import ApplicationServices
import Foundation

public struct PermissionStatus: Equatable, Sendable {
    public var accessibilityGranted: Bool
    public var fullDiskAccessGranted: Bool

    public init(accessibilityGranted: Bool, fullDiskAccessGranted: Bool) {
        self.accessibilityGranted = accessibilityGranted
        self.fullDiskAccessGranted = fullDiskAccessGranted
    }
}

/// Checks and opens macOS privacy permissions needed for auto-paste, shortcut inspection, and cleanup.
public enum PermissionChecker {
    public static func currentStatus() -> PermissionStatus {
        PermissionStatus(
            accessibilityGranted: checkAccessibility(prompt: false),
            fullDiskAccessGranted: checkFullDiskAccess()
        )
    }

    public static func checkAccessibility(prompt: Bool = false) -> Bool {
        if prompt {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        }
        return AXIsProcessTrusted()
    }

    public static func checkFullDiskAccess() -> Bool {
        let tccPath = "/Library/Application Support/com.apple.TCC/TCC.db"
        if FileManager.default.isReadableFile(atPath: tccPath) {
            return true
        }
        let fd = open(tccPath, O_RDONLY)
        if fd >= 0 {
            close(fd)
            return true
        }
        return false
    }

    @MainActor
    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    public static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
