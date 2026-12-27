import AppKit
import ApplicationServices
import Carbon
import Foundation

public enum PasteOutcome: Equatable, Sendable {
    case pasted
    case copiedOnly
    case copiedOnlyNeedsAccessibility
}

/// Writes selected clipboard entries back to NSPasteboard and optionally triggers synthetic ⌘V.
@MainActor
public enum PasteService {
    @discardableResult
    public static func copyToPasteboard(
        item: ClipboardItem,
        store: ClipboardStore,
        monitor: ClipboardMonitor,
        pasteboard: NSPasteboard = .general
    ) -> Bool {
        monitor.markInternalWrite()
        pasteboard.clearContents()

        switch item.contentType {
        case .text, .link:
            guard let text = item.textContent else { return false }
            return pasteboard.setString(text, forType: .string)

        case .file:
            let urls = item.filePaths.map { URL(fileURLWithPath: $0) as NSURL }
            guard !urls.isEmpty else { return false }
            return pasteboard.writeObjects(urls)

        case .image:
            guard let imageURL = store.imageURL(for: item),
                  let data = try? Data(contentsOf: imageURL) else {
                return false
            }
            return pasteboard.setData(data, forType: .png)
        }
    }

    public static func pasteToPreviousApp(
        item: ClipboardItem,
        store: ClipboardStore,
        monitor: ClipboardMonitor,
        previousApp: NSRunningApplication?,
        hidePanel: () -> Void
    ) -> PasteOutcome {
        guard copyToPasteboard(item: item, store: store, monitor: monitor) else {
            return .copiedOnly
        }
        hidePanel()

        if let previousApp, !previousApp.isTerminated,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != previousApp.processIdentifier {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate()
        }

        guard PermissionChecker.checkAccessibility(prompt: false) else {
            return .copiedOnlyNeedsAccessibility
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            sendCommandV()
        }
        return .pasted
    }

    private static func sendCommandV() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let vKeyCode = CGKeyCode(kVK_ANSI_V)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        keyUp?.flags = .maskCommand

        keyDown?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.012) {
            keyUp?.post(tap: .cghidEventTap)
        }
    }
}
