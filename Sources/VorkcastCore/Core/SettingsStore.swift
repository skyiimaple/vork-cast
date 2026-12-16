import AppKit
import Foundation
import ServiceManagement

public enum AppAppearance: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    public var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

public enum AgentKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case hermes
    case pi

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .hermes: return "Hermes Agent"
        case .pi: return "Pi Agent"
        }
    }

    public var shortName: String {
        switch self {
        case .hermes: return "Hermes"
        case .pi: return "Pi"
        }
    }
}

public enum AgentTransportMode: String, Codable, CaseIterable, Sendable {
    case cli
    case httpOpenAI

    public var displayName: String {
        switch self {
        case .cli: return "本地 CLI"
        case .httpOpenAI: return "OpenAI 兼容 HTTP"
        }
    }
}

public enum VorkcastModule: String, Codable, CaseIterable, Identifiable, Sendable {
    case clipboard
    case notes
    case launcher
    case shortcuts
    case cleaner
    case uninstaller
    case agents

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .clipboard: return "粘贴板历史"
        case .notes: return "快速笔记"
        case .launcher: return "快速启动器"
        case .shortcuts: return "当前应用快捷键"
        case .cleaner: return "文件清理"
        case .uninstaller: return "应用卸载与残留检查"
        case .agents: return "Hermes & Pi 智能体"
        }
    }

    public static let defaultMainWindowModules: Set<VorkcastModule> = Set(allCases)
    public static let defaultFloatingPanelModules: Set<VorkcastModule> = [.clipboard, .launcher, .shortcuts]
}

/// Persistent user settings backed by UserDefaults (injectable for tests).
@MainActor
public final class SettingsStore: ObservableObject {
    private enum Keys {
        static let hotkey = "vorkcast.general.hotkey"
        static let shortcutsHotkey = "vorkcast.general.shortcutsHotkey"
        static let launchAtLogin = "vorkcast.general.launchAtLogin"
        static let appearance = "vorkcast.general.appearance"
        static let lightweightMode = "vorkcast.general.lightweightMode"

        static let clipboardEnabled = "vorkcast.clipboard.enabled"
        static let clipboardHotkey = "vorkcast.clipboard.hotkey"
        static let clipboardHotkeyEnabled = "vorkcast.clipboard.hotkeyEnabled"
        static let clipboardRetentionDays = "vorkcast.clipboard.retentionDays"
        static let clipboardMaxItems = "vorkcast.clipboard.maxItems"
        static let ignoredBundleIDs = "vorkcast.clipboard.ignoredBundleIDs"

        static let notesDirectoryPath = "vorkcast.notes.directoryPath"
        static let notesWebEmbedEnabled = "vorkcast.notes.webEmbedEnabled"
        static let notesWebEmbedURL = "vorkcast.notes.webEmbedURL"
        static let notesWebIdleUnloadMinutes = "vorkcast.notes.webIdleUnloadMinutes"

        static let launcherScanPaths = "vorkcast.launcher.scanPaths"
        static let launcherHotkey = "vorkcast.launcher.hotkey"
        static let launcherHotkeyEnabled = "vorkcast.launcher.hotkeyEnabled"
        static let launcherEditorApp = "vorkcast.launcher.editorApp"
        static let launcherTerminalApp = "vorkcast.launcher.terminalApp"

        static let cleanerCustomPaths = "vorkcast.cleaner.customPaths"

        static let defaultAgent = "vorkcast.agents.defaultAgent"
        static let hermesBinaryPath = "vorkcast.agents.hermesBinaryPath"
        static let hermesTransport = "vorkcast.agents.hermesTransport"
        static let hermesGatewayURL = "vorkcast.agents.hermesGatewayURL"
        static let hermesAPIKey = "vorkcast.agents.hermesAPIKey"
        static let piBinaryPath = "vorkcast.agents.piBinaryPath"
        static let piTransport = "vorkcast.agents.piTransport"
        static let piGatewayURL = "vorkcast.agents.piGatewayURL"
        static let piAPIKey = "vorkcast.agents.piAPIKey"

        static let mainWindowModules = "vorkcast.ui.mainWindowModules"
        static let floatingPanelModules = "vorkcast.ui.floatingPanelModules"
    }

    public static let defaultIgnoredBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.apple.keychainaccess"
    ]

    private let defaults: UserDefaults
    private var isBootstrapping = true

    @Published public var hotkey: HotkeyDescriptor {
        didSet {
            guard !isBootstrapping else { return }
            if let data = try? JSONEncoder().encode(hotkey) {
                defaults.set(data, forKey: Keys.hotkey)
            }
            onHotkeyChanged?(hotkey)
        }
    }

    @Published public var shortcutsHotkey: HotkeyDescriptor {
        didSet {
            guard !isBootstrapping else { return }
            if let data = try? JSONEncoder().encode(shortcutsHotkey) {
                defaults.set(data, forKey: Keys.shortcutsHotkey)
            }
            onShortcutsHotkeyChanged?(shortcutsHotkey)
        }
    }

    @Published public var launchAtLogin: Bool {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(launchAtLogin, forKey: Keys.launchAtLogin)
            syncLaunchAtLogin(enabled: launchAtLogin)
        }
    }

    @Published public var appearance: AppAppearance {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(appearance.rawValue, forKey: Keys.appearance)
            onAppearanceChanged?(appearance)
        }
    }

    @Published public var lightweightMode: Bool {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(lightweightMode, forKey: Keys.lightweightMode)
            onLightweightModeChanged?(lightweightMode)
        }
    }

    @Published public var clipboardEnabled: Bool {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(clipboardEnabled, forKey: Keys.clipboardEnabled)
        }
    }

    @Published public var clipboardHotkey: HotkeyDescriptor {
        didSet {
            guard !isBootstrapping else { return }
            if let data = try? JSONEncoder().encode(clipboardHotkey) {
                defaults.set(data, forKey: Keys.clipboardHotkey)
            }
            onClipboardHotkeyChanged?(clipboardHotkey, clipboardHotkeyEnabled)
        }
    }

    @Published public var clipboardHotkeyEnabled: Bool {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(clipboardHotkeyEnabled, forKey: Keys.clipboardHotkeyEnabled)
            onClipboardHotkeyChanged?(clipboardHotkey, clipboardHotkeyEnabled)
        }
    }

    @Published public var clipboardRetentionDays: Int {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(clipboardRetentionDays, forKey: Keys.clipboardRetentionDays)
        }
    }

    @Published public var clipboardMaxItems: Int {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(clipboardMaxItems, forKey: Keys.clipboardMaxItems)
        }
    }

    @Published public var ignoredBundleIDs: [String] {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(ignoredBundleIDs, forKey: Keys.ignoredBundleIDs)
        }
    }

    @Published public var notesDirectoryPath: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(notesDirectoryPath, forKey: Keys.notesDirectoryPath)
            onNotesDirectoryChanged?(notesDirectoryURL)
        }
    }

    // Reserved for future Notes WKWebView extension (disabled by default for zero idle RAM).
    @Published public var notesWebEmbedEnabled: Bool {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(notesWebEmbedEnabled, forKey: Keys.notesWebEmbedEnabled)
        }
    }

    @Published public var notesWebEmbedURL: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(notesWebEmbedURL, forKey: Keys.notesWebEmbedURL)
        }
    }

    @Published public var notesWebIdleUnloadMinutes: Int {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(notesWebIdleUnloadMinutes, forKey: Keys.notesWebIdleUnloadMinutes)
        }
    }

    // M2 Launcher
    @Published public var launcherScanPaths: [String] {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(launcherScanPaths, forKey: Keys.launcherScanPaths)
        }
    }

    @Published public var launcherHotkey: HotkeyDescriptor {
        didSet {
            guard !isBootstrapping else { return }
            if let data = try? JSONEncoder().encode(launcherHotkey) {
                defaults.set(data, forKey: Keys.launcherHotkey)
            }
            onLauncherHotkeyChanged?(launcherHotkey, launcherHotkeyEnabled)
        }
    }

    @Published public var launcherHotkeyEnabled: Bool {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(launcherHotkeyEnabled, forKey: Keys.launcherHotkeyEnabled)
            onLauncherHotkeyChanged?(launcherHotkey, launcherHotkeyEnabled)
        }
    }

    @Published public var launcherEditorApp: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(launcherEditorApp, forKey: Keys.launcherEditorApp)
        }
    }

    @Published public var launcherTerminalApp: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(launcherTerminalApp, forKey: Keys.launcherTerminalApp)
        }
    }

    // M3 Cleaner
    @Published public var cleanerCustomPaths: [String] {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(cleanerCustomPaths, forKey: Keys.cleanerCustomPaths)
        }
    }

    // M4 Agents
    @Published public var defaultAgent: AgentKind {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(defaultAgent.rawValue, forKey: Keys.defaultAgent)
        }
    }

    @Published public var hermesBinaryPath: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(hermesBinaryPath, forKey: Keys.hermesBinaryPath)
        }
    }

    @Published public var hermesTransport: AgentTransportMode {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(hermesTransport.rawValue, forKey: Keys.hermesTransport)
        }
    }

    @Published public var hermesGatewayURL: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(hermesGatewayURL, forKey: Keys.hermesGatewayURL)
        }
    }

    @Published public var hermesAPIKey: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(hermesAPIKey, forKey: Keys.hermesAPIKey)
        }
    }

    @Published public var piBinaryPath: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(piBinaryPath, forKey: Keys.piBinaryPath)
        }
    }

    @Published public var piTransport: AgentTransportMode {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(piTransport.rawValue, forKey: Keys.piTransport)
        }
    }

    @Published public var piGatewayURL: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(piGatewayURL, forKey: Keys.piGatewayURL)
        }
    }

    @Published public var piAPIKey: String {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(piAPIKey, forKey: Keys.piAPIKey)
        }
    }

    @Published public var mainWindowModules: Set<VorkcastModule> {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(mainWindowModules.map(\.rawValue).sorted(), forKey: Keys.mainWindowModules)
        }
    }

    @Published public var floatingPanelModules: Set<VorkcastModule> {
        didSet {
            guard !isBootstrapping else { return }
            defaults.set(floatingPanelModules.map(\.rawValue).sorted(), forKey: Keys.floatingPanelModules)
        }
    }

    public var onHotkeyChanged: ((HotkeyDescriptor) -> Void)?
    public var onShortcutsHotkeyChanged: ((HotkeyDescriptor) -> Void)?
    public var onClipboardHotkeyChanged: ((HotkeyDescriptor, Bool) -> Void)?
    public var onLauncherHotkeyChanged: ((HotkeyDescriptor, Bool) -> Void)?
    public var onAppearanceChanged: ((AppAppearance) -> Void)?
    public var onLightweightModeChanged: ((Bool) -> Void)?
    public var onNotesDirectoryChanged: ((URL) -> Void)?

    public var notesDirectoryURL: URL {
        URL(fileURLWithPath: notesDirectoryPath, isDirectory: true)
    }

    public init(defaults: UserDefaults = .standard, defaultPaths: AppPaths = .shared) {
        self.defaults = defaults

        if let data = defaults.data(forKey: Keys.hotkey),
           let decoded = try? JSONDecoder().decode(HotkeyDescriptor.self, from: data) {
            self.hotkey = decoded
        } else {
            self.hotkey = .defaultOptionSpace
        }

        if let data = defaults.data(forKey: Keys.shortcutsHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyDescriptor.self, from: data) {
            self.shortcutsHotkey = decoded
        } else {
            self.shortcutsHotkey = .defaultShortcutsOverlay
        }

        self.launchAtLogin = defaults.object(forKey: Keys.launchAtLogin) as? Bool ?? false

        if let raw = defaults.string(forKey: Keys.appearance),
           let parsed = AppAppearance(rawValue: raw) {
            self.appearance = parsed
        } else {
            self.appearance = .system
        }

        self.lightweightMode = defaults.object(forKey: Keys.lightweightMode) as? Bool ?? false

        self.clipboardEnabled = defaults.object(forKey: Keys.clipboardEnabled) as? Bool ?? true
        if let data = defaults.data(forKey: Keys.clipboardHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyDescriptor.self, from: data) {
            self.clipboardHotkey = decoded
        } else {
            self.clipboardHotkey = .defaultClipboard
        }
        self.clipboardHotkeyEnabled = defaults.object(forKey: Keys.clipboardHotkeyEnabled) as? Bool ?? true
        let retention = defaults.integer(forKey: Keys.clipboardRetentionDays)
        self.clipboardRetentionDays = retention > 0 ? retention : 30

        let maxItems = defaults.integer(forKey: Keys.clipboardMaxItems)
        self.clipboardMaxItems = maxItems > 0 ? maxItems : 500

        self.ignoredBundleIDs = defaults.stringArray(forKey: Keys.ignoredBundleIDs) ?? Self.defaultIgnoredBundleIDs

        let storedNotesPath = defaults.string(forKey: Keys.notesDirectoryPath)
        self.notesDirectoryPath = (storedNotesPath?.isEmpty == false)
            ? storedNotesPath!
            : defaultPaths.defaultNotesDirectory.path

        self.notesWebEmbedEnabled = defaults.object(forKey: Keys.notesWebEmbedEnabled) as? Bool ?? false
        self.notesWebEmbedURL = defaults.string(forKey: Keys.notesWebEmbedURL) ?? ""
        let idleMins = defaults.integer(forKey: Keys.notesWebIdleUnloadMinutes)
        self.notesWebIdleUnloadMinutes = idleMins > 0 ? idleMins : 3

        self.launcherScanPaths = defaults.stringArray(forKey: Keys.launcherScanPaths) ?? []
        if let data = defaults.data(forKey: Keys.launcherHotkey),
           let decoded = try? JSONDecoder().decode(HotkeyDescriptor.self, from: data) {
            self.launcherHotkey = decoded
        } else {
            self.launcherHotkey = .defaultLauncher
        }
        self.launcherHotkeyEnabled = defaults.object(forKey: Keys.launcherHotkeyEnabled) as? Bool ?? true
        self.launcherEditorApp = defaults.string(forKey: Keys.launcherEditorApp) ?? "Visual Studio Code"
        self.launcherTerminalApp = defaults.string(forKey: Keys.launcherTerminalApp) ?? "Terminal"

        self.cleanerCustomPaths = defaults.stringArray(forKey: Keys.cleanerCustomPaths) ?? []

        if let rawAgent = defaults.string(forKey: Keys.defaultAgent),
           let parsedAgent = AgentKind(rawValue: rawAgent) {
            self.defaultAgent = parsedAgent
        } else {
            self.defaultAgent = .hermes
        }

        self.hermesBinaryPath = defaults.string(forKey: Keys.hermesBinaryPath) ?? ""
        if let rawTransport = defaults.string(forKey: Keys.hermesTransport),
           let parsedTransport = AgentTransportMode(rawValue: rawTransport) {
            self.hermesTransport = parsedTransport
        } else {
            self.hermesTransport = .cli
        }
        self.hermesGatewayURL = defaults.string(forKey: Keys.hermesGatewayURL) ?? "http://127.0.0.1:9119"
        self.hermesAPIKey = defaults.string(forKey: Keys.hermesAPIKey) ?? ""

        self.piBinaryPath = defaults.string(forKey: Keys.piBinaryPath) ?? ""
        if let rawPiTransport = defaults.string(forKey: Keys.piTransport),
           let parsedPiTransport = AgentTransportMode(rawValue: rawPiTransport) {
            self.piTransport = parsedPiTransport
        } else {
            self.piTransport = .cli
        }
        self.piGatewayURL = defaults.string(forKey: Keys.piGatewayURL) ?? "http://127.0.0.1:8787"
        self.piAPIKey = defaults.string(forKey: Keys.piAPIKey) ?? ""

        if let storedMain = defaults.stringArray(forKey: Keys.mainWindowModules) {
            self.mainWindowModules = Set(storedMain.compactMap(VorkcastModule.init(rawValue:)))
        } else {
            self.mainWindowModules = VorkcastModule.defaultMainWindowModules
        }

        if let storedFloating = defaults.stringArray(forKey: Keys.floatingPanelModules) {
            self.floatingPanelModules = Set(storedFloating.compactMap(VorkcastModule.init(rawValue:)))
        } else {
            self.floatingPanelModules = VorkcastModule.defaultFloatingPanelModules
        }

        self.isBootstrapping = false
    }

    public func isVisibleInMainWindow(_ module: VorkcastModule) -> Bool {
        mainWindowModules.contains(module)
    }

    public func isVisibleInFloatingPanel(_ module: VorkcastModule) -> Bool {
        floatingPanelModules.contains(module)
    }

    public func setModule(_ module: VorkcastModule, inMainWindow enabled: Bool) {
        if enabled {
            mainWindowModules.insert(module)
        } else {
            mainWindowModules.remove(module)
        }
    }

    public func setModule(_ module: VorkcastModule, inFloatingPanel enabled: Bool) {
        if enabled {
            floatingPanelModules.insert(module)
        } else {
            floatingPanelModules.remove(module)
        }
    }

    public func resetModuleVisibilityDefaults() {
        mainWindowModules = VorkcastModule.defaultMainWindowModules
        floatingPanelModules = VorkcastModule.defaultFloatingPanelModules
    }

    private func syncLaunchAtLogin(enabled: Bool) {
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Best-effort registration; failures can happen before user approval in System Settings.
        }
    }
}
