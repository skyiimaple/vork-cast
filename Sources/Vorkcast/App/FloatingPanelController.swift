import AppKit
import Combine
import SwiftUI
import VorkcastCore

final class FloatingPanel: NSPanel {
    var onEscapeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command), !flags.contains(.control), !flags.contains(.option),
           let key = event.charactersIgnoringModifiers?.lowercased() {
            if flags.contains(.shift) {
                if key == "z" {
                    return NSApp.sendAction(Selector(("redo:")), to: nil, from: self)
                }
            } else {
                switch key {
                case "a":
                    return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: self)
                case "c":
                    return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: self)
                case "v":
                    return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: self)
                case "x":
                    return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: self)
                case "z":
                    return NSApp.sendAction(Selector(("undo:")), to: nil, from: self)
                default:
                    break
                }
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Manages the reusable non-activating floating NSPanel and purges transient caches on hide.
@MainActor
final class FloatingPanelController: NSObject, NSWindowDelegate {
    private var panel: FloatingPanel?
    private let router: AppRouter
    private let container: AppContainer
    private var routeCancellable: AnyCancellable?

    init(router: AppRouter, container: AppContainer) {
        self.router = router
        self.container = container
        super.init()

        self.routeCancellable = router.$route
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] newRoute in
                guard let self, let panel = self.panel, panel.isVisible else { return }
                guard Self.isSearchableRoute(newRoute) else { return }
                self.scheduleSearchFieldFocus(for: panel)
            }
    }

    private static func isSearchableRoute(_ route: PaletteRoute) -> Bool {
        switch route {
        case .root, .clipboard, .notes, .launcher, .shortcuts, .cleaner, .uninstaller:
            return true
        case .agents, .settings:
            return false
        }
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
            hide(restorePreviousApp: true)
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

        if NSApp.isHidden {
            NSApp.unhide(nil)
        }
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        router.notifyPresented()
        if Self.isSearchableRoute(route) {
            scheduleSearchFieldFocus(for: panel)
        }
    }

    func hide(restorePreviousApp: Bool = false) {
        guard let panel else { return }
        let targetApp = restorePreviousApp ? router.previousApp : nil
        panel.makeFirstResponder(nil)
        panel.orderOut(nil)
        onPanelDidHide()
        guard restorePreviousApp else { return }
        if let targetApp, !targetApp.isTerminated {
            NSApp.yieldActivation(to: targetApp)
            targetApp.activate()
        }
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
        newPanel.becomesKeyOnlyIfNeeded = false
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
            onDismiss: { [weak self] in self?.hide(restorePreviousApp: true) },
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
            hide(restorePreviousApp: true)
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

    private func scheduleSearchFieldFocus(for panel: FloatingPanel) {
        focusSearchField(in: panel)
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel, panel.isVisible, Self.isSearchableRoute(self.router.route) else { return }
            self.focusSearchField(in: panel)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak panel] in
            guard let self, let panel, panel.isVisible, Self.isSearchableRoute(self.router.route) else { return }
            if !(panel.firstResponder is NSTextView) {
                self.focusSearchField(in: panel)
            }
        }
    }

    private func focusSearchField(in panel: FloatingPanel) {
        guard let contentView = panel.contentView,
              let textField = Self.findFirstEditableTextField(in: contentView) else {
            return
        }
        if !panel.isKeyWindow {
            panel.makeKey()
        }
        panel.makeFirstResponder(textField)
    }

    private static func findFirstEditableTextField(in view: NSView) -> NSTextField? {
        guard !view.isHidden, view.alphaValue > 0 else { return nil }
        if let tf = view as? NSTextField, tf.isEditable, tf.isEnabled {
            return tf
        }
        for subview in view.subviews {
            if let found = findFirstEditableTextField(in: subview) {
                return found
            }
        }
        return nil
    }

    private func onPanelDidHide() {
        container.clipboardStore.thumbnailCache.purge()
        router.resetTransientState()
        router.notifyReset()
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
