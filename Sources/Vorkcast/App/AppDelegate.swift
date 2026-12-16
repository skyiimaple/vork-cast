import AppKit
import Foundation
import VorkcastCore

/// Dependency container & application delegate for Vorkcast.
@MainActor
final class AppContainer: ObservableObject {
    let paths: AppPaths
    let settings: SettingsStore
    let database: SQLiteDatabase
    let clipboardStore: ClipboardStore
    let clipboardMonitor: ClipboardMonitor
    let notesStore: NotesStore
    let scriptRunner: ScriptRunner
    let agentStore: AgentSessionStore
    let mainRouter: AppRouter
    let floatingRouter: AppRouter
    let hotkeyManager: GlobalHotkeyManager
    lazy var mainWindowController = MainWindowController(router: mainRouter, container: self)
    lazy var panelController = FloatingPanelController(router: floatingRouter, container: self)
    var onStatusMenuNeedsUpdate: (() -> Void)?

    init() {
        let paths = AppPaths.shared
        try? paths.ensureBaseDirectories()
        self.paths = paths

        let settings = SettingsStore(defaultPaths: paths)
        self.settings = settings

        do {
            let db = try SQLiteDatabase(url: paths.databaseURL)
            self.database = db
            self.clipboardStore = try ClipboardStore(database: db, imagesDirectory: paths.clipboardImagesDirectory)
        } catch {
            fatalError("Failed to initialize Vorkcast SQLite database: \(error)")
        }

        self.clipboardMonitor = ClipboardMonitor(store: clipboardStore, settings: settings)
        do {
            self.notesStore = try NotesStore(directoryURL: settings.notesDirectoryURL)
        } catch {
            self.notesStore = try! NotesStore(directoryURL: paths.defaultNotesDirectory)
        }

        self.scriptRunner = ScriptRunner()
        self.agentStore = AgentSessionStore(settings: settings)
        self.mainRouter = AppRouter()
        self.floatingRouter = AppRouter()
        self.hotkeyManager = GlobalHotkeyManager()

        settings.onHotkeyChanged = { [weak self] newHotkey in
            self?.registerMainHotkey(newHotkey)
            self?.onStatusMenuNeedsUpdate?()
        }
        settings.onShortcutsHotkeyChanged = { [weak self] newHotkey in
            self?.registerShortcutsHotkey(newHotkey)
        }
        settings.onClipboardHotkeyChanged = { [weak self] newHotkey, enabled in
            self?.registerClipboardHotkey(newHotkey, enabled: enabled)
        }
        settings.onLauncherHotkeyChanged = { [weak self] newHotkey, enabled in
            self?.registerLauncherHotkey(newHotkey, enabled: enabled)
        }
        settings.onAppearanceChanged = { [weak self] newAppearance in
            self?.mainWindowController.applyAppearance(newAppearance)
            self?.panelController.applyAppearance(newAppearance)
        }
        settings.onLightweightModeChanged = { [weak self] enabled in
            self?.applyLightweightMode(enabled)
        }
        settings.onNotesDirectoryChanged = { [weak self] newURL in
            try? self?.notesStore.updateDirectory(newURL)
        }
    }

    func start() {
        clipboardMonitor.start()
        registerMainHotkey(settings.hotkey)
        registerShortcutsHotkey(settings.shortcutsHotkey)
        registerClipboardHotkey(settings.clipboardHotkey, enabled: settings.clipboardHotkeyEnabled)
        registerLauncherHotkey(settings.launcherHotkey, enabled: settings.launcherHotkeyEnabled)
    }

    func registerMainHotkey(_ descriptor: HotkeyDescriptor) {
        hotkeyManager.register(id: 1, hotkey: descriptor) { [weak self] in
            guard let self else { return }
            if self.settings.lightweightMode {
                self.panelController.toggle(initialRoute: .root)
            } else {
                self.mainWindowController.toggle()
            }
        }
    }

    func registerShortcutsHotkey(_ descriptor: HotkeyDescriptor) {
        hotkeyManager.register(id: 2, hotkey: descriptor) { [weak self] in
            self?.panelController.toggle(initialRoute: .shortcuts)
        }
    }

    func registerClipboardHotkey(_ descriptor: HotkeyDescriptor, enabled: Bool) {
        if enabled {
            hotkeyManager.register(id: 3, hotkey: descriptor) { [weak self] in
                self?.panelController.toggle(initialRoute: .clipboard)
            }
        } else {
            hotkeyManager.unregister(id: 3)
        }
    }

    func registerLauncherHotkey(_ descriptor: HotkeyDescriptor, enabled: Bool) {
        if enabled {
            hotkeyManager.register(id: 4, hotkey: descriptor) { [weak self] in
                self?.panelController.toggle(initialRoute: .launcher)
            }
        } else {
            hotkeyManager.unregister(id: 4)
        }
    }

    func openSettings(tab: SettingsTab = .general) {
        if settings.lightweightMode {
            panelController.show(route: .settings, settingsTab: tab)
        } else {
            mainWindowController.show(section: .settings, settingsTab: tab)
        }
    }

    func applyLightweightMode(_ enabled: Bool) {
        registerMainHotkey(settings.hotkey)

        if enabled {
            let wasInMainSettings = mainWindowController.isVisible && mainWindowController.isShowingSettings
            mainWindowController.releaseWindow()
            if wasInMainSettings {
                panelController.show(route: .settings, settingsTab: .general)
                floatingRouter.showToast("已切换为轻量模式")
            }
        } else {
            let wasInFloatingSettings = panelController.isVisible && floatingRouter.route == .settings
            let targetSettingsTab = floatingRouter.selectedSettingsTab
            if panelController.isVisible {
                panelController.hide()
            }
            mainWindowController.show(
                section: wasInFloatingSettings ? .settings : nil,
                settingsTab: wasInFloatingSettings ? targetSettingsTab : nil
            )
            mainRouter.showToast("已恢复完整双模式")
        }

        onStatusMenuNeedsUpdate?()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var container: AppContainer!
    private var statusItem: NSStatusItem?
    private var allowTermination = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let icon = Bundle.main.image(forResource: "AppIcon") {
            NSApp.applicationIconImage = icon
        }
        setupMainMenu()

        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleSystemPowerOff(_:)),
            name: NSWorkspace.willPowerOffNotification,
            object: nil
        )

        container = AppContainer()
        container.onStatusMenuNeedsUpdate = { [weak self] in
            self?.rebuildStatusMenu()
        }
        container.start()
        setupStatusItem()
        if !container.settings.lightweightMode {
            DispatchQueue.main.async { [weak self] in
                self?.container.mainWindowController.show()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if container?.settings.lightweightMode == true {
            container?.panelController.show(route: .root)
        } else {
            container?.mainWindowController.show()
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowTermination {
            return .terminateNow
        }
        // Dock "Quit" or standard terminate requests only hide the persistent main window and Dock icon,
        // keeping the status bar item, floating panel, hotkeys, and clipboard monitor active.
        container?.mainWindowController.hide()
        return .terminateCancel
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        addMenuItem(to: menu, title: "打开主窗口", action: #selector(openMainWindow))
        addMenuItem(to: menu, title: "设置…", action: #selector(openSettings))
        return menu
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        container?.clipboardMonitor.stop()
        container?.hotkeyManager.unregisterAll()
        container?.scriptRunner.stop()
        container?.agentStore.cancelActiveRequest()
    }

    // MARK: - Status Bar

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "command.square.fill", accessibilityDescription: "Vorkcast")
            image?.isTemplate = true
            button.image = image
            button.toolTip = nil
        }
        self.statusItem = item
        rebuildStatusMenu()
    }

    private func rebuildStatusMenu() {
        guard let statusItem else { return }
        let hotkeyHint = container.settings.hotkey.displayString

        let menu = NSMenu()
        if container.settings.lightweightMode {
            addMenuItem(to: menu, title: "打开快捷浮窗 (\(hotkeyHint))", action: #selector(openFloatingRoot))
            menu.addItem(.separator())
            addMenuItem(to: menu, title: "粘贴板历史", action: #selector(openFloatingClipboard))
            addMenuItem(to: menu, title: "快速启动器", action: #selector(openFloatingLauncher))
            addMenuItem(to: menu, title: "当前应用快捷键", action: #selector(openFloatingShortcuts))
            addMenuItem(to: menu, title: "快速笔记", action: #selector(openFloatingNotes))
            addMenuItem(to: menu, title: "Hermes & Pi 智能体", action: #selector(openFloatingAgents))
            addMenuItem(to: menu, title: "文件清理", action: #selector(openFloatingCleaner))
            addMenuItem(to: menu, title: "应用卸载与残留检查", action: #selector(openFloatingUninstaller))
        } else {
            addMenuItem(to: menu, title: "打开主窗口 (\(hotkeyHint))", action: #selector(openMainWindow))
            menu.addItem(.separator())
            addMenuItem(to: menu, title: "快捷浮窗：粘贴板历史", action: #selector(openFloatingClipboard))
            addMenuItem(to: menu, title: "快捷浮窗：快速启动器", action: #selector(openFloatingLauncher))
            addMenuItem(to: menu, title: "快捷浮窗：当前应用快捷键", action: #selector(openFloatingShortcuts))
            menu.addItem(.separator())
            addMenuItem(to: menu, title: "快速笔记", action: #selector(openMainNotes))
            addMenuItem(to: menu, title: "Hermes & Pi 智能体", action: #selector(openMainAgents))
            addMenuItem(to: menu, title: "文件清理", action: #selector(openMainCleaner))
            addMenuItem(to: menu, title: "应用卸载与残留检查", action: #selector(openMainUninstaller))
        }

        menu.addItem(.separator())

        let lightweightItem = NSMenuItem(
            title: "轻量模式（仅状态栏与浮窗）",
            action: #selector(toggleLightweightMode),
            keyEquivalent: ""
        )
        lightweightItem.target = self
        lightweightItem.state = container.settings.lightweightMode ? .on : .off
        menu.addItem(lightweightItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        addMenuItem(to: menu, title: "重启 Vorkcast", action: #selector(relaunchApplication))

        let quitItem = NSMenuItem(title: "彻底退出 Vorkcast", action: #selector(terminateApplication), keyEquivalent: "q")
        quitItem.keyEquivalentModifierMask = [.option, .command]
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    private func addMenuItem(to menu: NSMenu, title: String, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    @objc private func openMainWindow() { container.mainWindowController.show() }
    @objc private func openFloatingRoot() { container.panelController.show(route: .root) }
    @objc private func openFloatingClipboard() { container.panelController.show(route: .clipboard) }
    @objc private func openFloatingLauncher() { container.panelController.show(route: .launcher) }
    @objc private func openFloatingShortcuts() { container.panelController.show(route: .shortcuts) }
    @objc private func openFloatingNotes() { container.panelController.show(route: .notes) }
    @objc private func openFloatingAgents() { container.panelController.show(route: .agents) }
    @objc private func openFloatingCleaner() { container.panelController.show(route: .cleaner) }
    @objc private func openFloatingUninstaller() { container.panelController.show(route: .uninstaller) }
    @objc private func openMainNotes() { container.mainWindowController.show(section: .notes) }
    @objc private func openMainAgents() { container.mainWindowController.show(section: .agents) }
    @objc private func openMainCleaner() { container.mainWindowController.show(section: .cleaner) }
    @objc private func openMainUninstaller() { container.mainWindowController.show(section: .uninstaller) }

    @objc private func toggleLightweightMode() {
        container.settings.lightweightMode.toggle()
    }

    @objc private func openSettings() {
        container.openSettings()
    }

    @objc private func closeMainWindowOnly() {
        // Only hide the persistent main window; keep floating panel, hotkeys, and clipboard monitor alive.
        container.mainWindowController.hide()
    }

    @objc private func handleSystemPowerOff(_ notification: Notification) {
        allowTermination = true
    }

    @objc private func relaunchApplication() {
        allowTermination = true

        let pid = ProcessInfo.processInfo.processIdentifier
        let bundlePath = Bundle.main.bundlePath
        let targetPath = bundlePath.hasSuffix(".app")
            ? bundlePath
            : (Bundle.main.executablePath ?? CommandLine.arguments[0])

        let script: String
        if bundlePath.hasSuffix(".app") {
            script = """
            i=0
            while kill -0 "$1" 2>/dev/null && [ "$i" -lt 50 ]; do
              sleep 0.1
              i=$((i + 1))
            done
            /usr/bin/open "$2"
            """
        } else {
            script = """
            i=0
            while kill -0 "$1" 2>/dev/null && [ "$i" -lt 50 ]; do
              sleep 0.1
              i=$((i + 1))
            done
            "$2" >/dev/null 2>&1 &
            """
        }

        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", script, "--", "\(pid)", targetPath]
        try? helper.run()

        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }

    @objc private func terminateApplication() {
        allowTermination = true
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
    }

    // MARK: - Main Menu (ensures ⌘C/V/X/A/Z/,/Q work inside TextFields & NSTextView)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        let settingsMenuItem = NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        settingsMenuItem.target = self
        appMenu.addItem(settingsMenuItem)
        appMenu.addItem(.separator())

        let closeMainMenuItem = NSMenuItem(title: "关闭常驻窗口", action: #selector(closeMainWindowOnly), keyEquivalent: "q")
        closeMainMenuItem.target = self
        appMenu.addItem(closeMainMenuItem)

        let relaunchMenuItem = NSMenuItem(title: "重启 Vorkcast", action: #selector(relaunchApplication), keyEquivalent: "")
        relaunchMenuItem.target = self
        appMenu.addItem(relaunchMenuItem)

        let forceQuitMenuItem = NSMenuItem(title: "彻底退出 Vorkcast", action: #selector(terminateApplication), keyEquivalent: "q")
        forceQuitMenuItem.keyEquivalentModifierMask = [.option, .command]
        forceQuitMenuItem.target = self
        appMenu.addItem(forceQuitMenuItem)

        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenuItem.submenu = editMenu
        editMenu.addItem(NSMenuItem(title: "撤销", action: Selector(("undo:")), keyEquivalent: "z"))
        editMenu.addItem(NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z"))
        editMenu.addItem(.separator())
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(NSMenuItem(title: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))

        NSApp.mainMenu = mainMenu
    }
}
