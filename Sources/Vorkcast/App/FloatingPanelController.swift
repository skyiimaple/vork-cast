import AppKit
import SwiftUI
import VorkcastCore

final class FloatingPanel: NSPanel {
    var onEscapeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }
}

/// Manages the reusable non-activating floating NSPanel and purges transient caches on hide.
@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private var panel: FloatingPanel?
    private let router: AppRouter
    private let container: AppContainer

    init(router: AppRouter, container: AppContainer) {
        self.router = router
        self.container = container
        super.init()
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    func toggle(initialRoute: PaletteRoute? = nil) {
        if isVisible {
            if let initialRoute, router.route != initialRoute {
                router.route = initialRoute
                router.notifyPresented()
                return
            }
            hide()
        } else {
            show(route: initialRoute ?? .root)
        }
    }

    func show(route: PaletteRoute = .root, settingsTab: SettingsTab? = nil) {
        capturePreviousFrontmostApp()
        if let settingsTab {
            router.selectedSettingsTab = settingsTab
        }
        router.route = route
        router.toastMessage = nil

        let panel = ensurePanel()
        applyAppearance(container.settings.appearance)
        positionOnActiveScreen(panel)
        router.notifyPresented()

        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func hide() {
        guard let panel else { return }
        panel.orderOut(nil)
        onPanelDidHide()
    }

    func applyAppearance(_ appearance: AppAppearance) {
        panel?.appearance = appearance.nsAppearance
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        // Keep panel alive if an attached popover or system file dialog is active; otherwise hide cleanly.
        guard let panel, panel.isVisible else { return }
        if NSApp.modalWindow != nil { return }
        if !panel.attachedSheet.isNilOrHidden { return }
        // If a popover is open inside the panel (e.g. Actions ⌘K), childWindows contains the popover window.
        if let children = panel.childWindows, !children.isEmpty {
            return
        }
        hide()
    }

    // MARK: - Private

    private func ensurePanel() -> FloatingPanel {
        if let existing = panel {
            return existing
        }

        let size = NSSize(width: 780, height: 500)
        let newPanel = FloatingPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.level = .floating
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.hidesOnDeactivate = false
        newPanel.isReleasedWhenClosed = false
        newPanel.delegate = self
        newPanel.onEscapeKey = { [weak self] in
            self?.handleEscape()
        }

        let visualEffect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        visualEffect.material = .hudWindow
        visualEffect.state = .active
        visualEffect.blendingMode = .behindWindow
        visualEffect.wantsLayer = true
        visualEffect.layer?.cornerRadius = 14
        visualEffect.layer?.masksToBounds = true
        visualEffect.layer?.borderWidth = 0.5
        visualEffect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor

        let rootView = CommandPaletteView(
            router: router,
            container: container,
            onDismiss: { [weak self] in self?.hide() },
            onOpenMainWindow: { [weak self] in
                self?.hide()
                self?.container.mainWindowController.show()
            },
            onOpenSettings: { [weak self] tab in
                guard let self else { return }
                if self.container.settings.lightweightMode {
                    self.router.selectedSettingsTab = tab
                    self.router.route = .settings
                } else {
                    self.hide()
                    self.container.openSettings(tab: tab)
                }
            }
        )

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        visualEffect.addSubview(hostingView)
        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: visualEffect.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: visualEffect.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: visualEffect.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: visualEffect.bottomAnchor)
        ])

        newPanel.contentView = visualEffect
        self.panel = newPanel
        return newPanel
    }

    private func handleEscape() {
        if router.route != .root {
            router.route = .root
        } else {
            hide()
        }
    }

    private func capturePreviousFrontmostApp() {
        let current = NSWorkspace.shared.frontmostApplication
        let selfPID = ProcessInfo.processInfo.processIdentifier
        if let current, current.processIdentifier != selfPID {
            router.previousApp = current
            router.previousAppName = current.localizedName
        }
    }

    private func positionOnActiveScreen(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else { return }

        let size = panel.frame.size
        let x = visibleFrame.midX - size.width / 2
        // Slightly above vertical center like Spotlight / Raycast.
        let y = visibleFrame.minY + (visibleFrame.height - size.height) * 0.62
        panel.setFrameOrigin(NSPoint(x: round(x), y: round(y)))
    }

    private func onPanelDidHide() {
        container.clipboardStore.thumbnailCache.purge()
        router.resetTransientState()
        router.notifyPresented()
    }
}

private extension Optional where Wrapped == NSWindow {
    var isNilOrHidden: Bool {
        guard let window = self else { return true }
        return !window.isVisible
    }
}

extension NSEvent {
    @MainActor
    func targetsFloatingPanel(_ expectFloating: Bool) -> Bool {
        let targetWindow = self.window ?? NSApp.keyWindow
        if expectFloating {
            return targetWindow is FloatingPanel
        }
        return targetWindow != nil && !(targetWindow is FloatingPanel)
    }
}
