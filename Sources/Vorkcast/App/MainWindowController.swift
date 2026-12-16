import AppKit
import SwiftUI
import VorkcastCore

enum MainSection: String, CaseIterable, Identifiable {
    case clipboard = "粘贴板历史"
    case notes = "快速笔记"
    case launcher = "快速启动器"
    case shortcuts = "当前应用快捷键"
    case agents = "Hermes & Pi 智能体"
    case cleaner = "文件清理"
    case uninstaller = "应用卸载与残留检查"
    case settings = "Vorkcast 设置"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .clipboard: return "doc.on.clipboard.fill"
        case .notes: return "note.text"
        case .launcher: return "shippingbox.fill"
        case .shortcuts: return "keyboard.fill"
        case .agents: return "brain.head.profile"
        case .cleaner: return "sparkles.rectangle.stack.fill"
        case .uninstaller: return "trash.slash.fill"
        case .settings: return "gearshape.fill"
        }
    }

    var accentColor: Color {
        switch self {
        case .clipboard: return .red
        case .notes: return .orange
        case .launcher: return .blue
        case .shortcuts: return .indigo
        case .agents: return .purple
        case .cleaner: return .teal
        case .uninstaller: return .pink
        case .settings: return .gray
        }
    }

    var module: VorkcastModule? {
        switch self {
        case .clipboard: return .clipboard
        case .notes: return .notes
        case .launcher: return .launcher
        case .shortcuts: return .shortcuts
        case .agents: return .agents
        case .cleaner: return .cleaner
        case .uninstaller: return .uninstaller
        case .settings: return nil
        }
    }

    static func from(module: VorkcastModule) -> MainSection {
        switch module {
        case .clipboard: return .clipboard
        case .notes: return .notes
        case .launcher: return .launcher
        case .shortcuts: return .shortcuts
        case .agents: return .agents
        case .cleaner: return .cleaner
        case .uninstaller: return .uninstaller
        }
    }
}

@MainActor
final class MainWorkspaceState: ObservableObject {
    @Published var selectedSection: MainSection = .clipboard
    @Published var selectedSettingsTab: SettingsTab = .general
}

/// Persistent standard macOS main window with sidebar navigation (never auto-hides on blur).
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let state = MainWorkspaceState()
    private let router: AppRouter
    private weak var container: AppContainer?
    private var hasCenteredOnce = false

    init(router: AppRouter, container: AppContainer) {
        self.router = router
        self.container = container
        super.init()
    }

    var isVisible: Bool {
        window?.isVisible ?? false
    }

    var isShowingSettings: Bool {
        state.selectedSection == .settings
    }

    func show(section: MainSection? = nil, settingsTab: SettingsTab? = nil) {
        capturePreviousFrontmostApp()
        if let settingsTab {
            state.selectedSettingsTab = settingsTab
        }
        if let section {
            state.selectedSection = section
        } else if let container,
                  let currentModule = state.selectedSection.module,
                  !container.settings.isVisibleInMainWindow(currentModule) {
            if let fallback = VorkcastModule.allCases.first(where: { container.settings.isVisibleInMainWindow($0) }) {
                state.selectedSection = MainSection.from(module: fallback)
            } else {
                state.selectedSection = .settings
            }
        }

        let switchedToRegular = NSApp.activationPolicy() != .regular
        if switchedToRegular {
            NSApp.setActivationPolicy(.regular)
            if let icon = Bundle.main.image(forResource: "AppIcon") {
                NSApp.applicationIconImage = icon
            }
        }

        let win = ensureWindow()
        if let container {
            win.appearance = container.settings.appearance.nsAppearance
        }
        if !hasCenteredOnce {
            win.center()
            hasCenteredOnce = true
        }
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        router.notifyPresented()

        if switchedToRegular {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                win.makeKeyAndOrderFront(nil)
                NSRunningApplication.current.activate(options: [.activateAllWindows])
            }
        }
    }

    func toggle() {
        if let window, window.isVisible, window.isKeyWindow, NSApp.isActive {
            hide()
        } else {
            show()
        }
    }

    func hide() {
        window?.orderOut(nil)
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func releaseWindow() {
        window?.orderOut(nil)
        window?.delegate = nil
        window = nil
        hasCenteredOnce = false
        if NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func applyAppearance(_ appearance: AppAppearance) {
        window?.appearance = appearance.nsAppearance
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Closing the window hides it and its Dock icon while keeping status bar, floating panel, and hotkeys running.
        hide()
        return false
    }

    // MARK: - Private

    private func ensureWindow() -> NSWindow {
        if let existing = window {
            return existing
        }
        guard let container else {
            fatalError("MainWindowController requires AppContainer")
        }

        let rootView = MainWorkspaceView(
            state: state,
            router: router,
            container: container,
            settings: container.settings,
            onHideMainWindow: { [weak self] in self?.hide() }
        )
        let hostingController = NSHostingController(rootView: rootView)

        let newWindow = NSWindow(contentViewController: hostingController)
        newWindow.title = "Vorkcast"
        newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        newWindow.setContentSize(NSSize(width: 980, height: 640))
        newWindow.minSize = NSSize(width: 800, height: 500)
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        newWindow.appearance = container.settings.appearance.nsAppearance

        self.window = newWindow
        return newWindow
    }

    private func capturePreviousFrontmostApp() {
        let current = NSWorkspace.shared.frontmostApplication
        let selfPID = ProcessInfo.processInfo.processIdentifier
        if let current, current.processIdentifier != selfPID {
            router.previousApp = current
            router.previousAppName = current.localizedName
        }
    }
}
