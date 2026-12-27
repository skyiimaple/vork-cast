import AppKit
import Foundation
import VorkcastCore
import WebKit

// MARK: - Drop-enabled WKWebView

private final class FileViewerDropWebView: WKWebView {
    var onFilesDropped: (([URL]) -> Void)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !extractFileURLs(sender).isEmpty {
            evaluateJavaScript("document.getElementById('dropOverlay')?.classList.add('show')", completionHandler: nil)
            return .copy
        }
        return []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        evaluateJavaScript("document.getElementById('dropOverlay')?.classList.remove('show')", completionHandler: nil)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        evaluateJavaScript("document.getElementById('dropOverlay')?.classList.remove('show')", completionHandler: nil)
        let urls = extractFileURLs(sender)
        guard !urls.isEmpty else { return false }
        onFilesDropped?(urls)
        return true
    }

    private func extractFileURLs(_ info: NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]) ?? []
    }
}

// MARK: - On-Demand File Viewer Window Controller (Zero Idle WebView Overhead)

@MainActor
final class FileViewerWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    private var webView: FileViewerDropWebView?
    private var isWebReady = false
    private(set) var currentFileURL: URL?
    private var fileWatcher: DispatchSourceFileSystemObject?
    private var reloadWorkItem: DispatchWorkItem?
    private var suppressWatchUntil: Date = .distantPast
    private var currentZoom: CGFloat = 1.0
    private var isDirty = false
    private var originalPlistFormat: PropertyListSerialization.PropertyListFormat?
    private weak var notesStore: NotesStore?

    var onClose: ((FileViewerWindowController) -> Void)?
    var onOpenDroppedFiles: (([URL], FileViewerWindowController) -> Void)?

    init(fileURL: URL? = nil, appearance: AppAppearance, notesStore: NotesStore? = nil, cascadeFrom origin: NSPoint? = nil) {
        self.notesStore = notesStore
        let frame = NSRect(x: 0, y: 0, width: 960, height: 700)
        let window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 520, height: 380)
        window.title = fileURL?.lastPathComponent ?? "Vorkcast 文件查看器"
        window.appearance = appearance.nsAppearance
        window.isReleasedWhenClosed = false

        if let origin {
            window.setFrameTopLeftPoint(NSPoint(x: origin.x + 24, y: origin.y - 24))
        } else {
            window.center()
        }

        super.init(window: window)
        window.delegate = self

        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "vorkcastViewer")

        let wv = FileViewerDropWebView(frame: window.contentView?.bounds ?? frame, configuration: config)
        wv.autoresizingMask = [.width, .height]
        wv.navigationDelegate = self
        wv.onFilesDropped = { [weak self] urls in
            guard let self else { return }
            self.onOpenDroppedFiles?(urls, self)
        }
        self.webView = wv
        window.contentView = wv

        loadViewerHTML()
        if let fileURL {
            loadFile(fileURL)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        fileWatcher?.cancel()
    }

    func applyAppearance(_ appearance: AppAppearance) {
        window?.appearance = appearance.nsAppearance
    }

    func loadFile(_ url: URL) {
        currentFileURL = url
        isDirty = false
        originalPlistFormat = nil
        window?.title = url.lastPathComponent
        window?.representedURL = url
        window?.isDocumentEdited = false
        startWatching(url)
        if isWebReady {
            sendFileToWebView(url)
        }
    }

    func reloadCurrentFile() {
        guard let url = currentFileURL else { return }
        sendFileToWebView(url)
    }

    func saveCurrentFile() {
        webView?.evaluateJavaScript("window.vorkSaveNow && window.vorkSaveNow()", completionHandler: nil)
    }

    func toggleSearch() {
        webView?.evaluateJavaScript("window.vorkToggleSearch && window.vorkToggleSearch()", completionHandler: nil)
    }

    func setViewMode(_ mode: String) {
        webView?.evaluateJavaScript("window.vorkSetMode && window.vorkSetMode('\(mode)')", completionHandler: nil)
    }

    func adjustZoom(delta: CGFloat) {
        currentZoom = max(0.6, min(2.0, currentZoom + delta))
        webView?.pageZoom = currentZoom
    }

    func resetZoom() {
        currentZoom = 1.0
        webView?.pageZoom = 1.0
    }

    func revealInFinder() {
        guard let url = currentFileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    // MARK: - HTML Loading & File Serialization

    private func loadViewerHTML() {
        if let htmlURL = resolveViewerHTMLURL() {
            webView?.loadFileURL(htmlURL, allowingReadAccessTo: htmlURL.deletingLastPathComponent())
        } else {
            webView?.loadHTMLString("<h3>找不到 file-viewer.html 资源文件</h3>", baseURL: nil)
        }
    }

    private func resolveViewerHTMLURL() -> URL? {
        if let bundled = Bundle.main.url(forResource: "file-viewer", withExtension: "html") {
            return bundled
        }
        let fm = FileManager.default
        let cwdCandidate = URL(fileURLWithPath: fm.currentDirectoryPath)
            .appendingPathComponent("Resources/file-viewer.html")
        if fm.fileExists(atPath: cwdCandidate.path) {
            return cwdCandidate
        }
        return nil
    }

    private func sendFileToWebView(_ url: URL) {
        do {
            let data = try Data(contentsOf: url)
            let ext = url.pathExtension.lowercased()
            var content: String
            var plistTree: Any?
            var plistFormatLabel: String?

            if ext == "plist" {
                var fmt: PropertyListSerialization.PropertyListFormat = .xml
                if let plistObj = try? PropertyListSerialization.propertyList(from: data, options: [], format: &fmt) {
                    originalPlistFormat = fmt
                    plistFormatLabel = (fmt == .binary) ? "binary" : "xml"
                    plistTree = Self.jsonSafePlistObject(plistObj)
                    if fmt == .binary,
                       let xmlData = try? PropertyListSerialization.data(fromPropertyList: plistObj, format: .xml, options: 0),
                       let xmlString = String(data: xmlData, encoding: .utf8) {
                        content = xmlString
                    } else {
                        content = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                    }
                } else {
                    content = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
                }
            } else if let utf8 = String(data: data, encoding: .utf8) {
                content = utf8
            } else if let utf16 = String(data: data, encoding: .utf16) {
                content = utf16
            } else {
                content = String(decoding: data, as: UTF8.self)
            }

            var payload: [String: Any] = [
                "path": url.path,
                "name": url.lastPathComponent,
                "ext": ext,
                "size": data.count,
                "content": content,
                "canSaveToNotes": notesStore != nil
            ]
            if let plistTree {
                payload["plistTree"] = plistTree
            }
            if let plistFormatLabel {
                payload["plistFormat"] = plistFormatLabel
            }

            let jsonData = try JSONSerialization.data(withJSONObject: payload, options: [])
            let base64 = jsonData.base64EncodedString()
            webView?.evaluateJavaScript("window.vorkLoadBase64('\(base64)')", completionHandler: nil)
        } catch {
            let errPayload: [String: Any] = [
                "path": url.path,
                "name": url.lastPathComponent,
                "ext": "txt",
                "size": 0,
                "content": "无法读取文件: \(error.localizedDescription)",
                "canSaveToNotes": false
            ]
            if let jsonData = try? JSONSerialization.data(withJSONObject: errPayload, options: []) {
                let base64 = jsonData.base64EncodedString()
                webView?.evaluateJavaScript("window.vorkLoadBase64('\(base64)')", completionHandler: nil)
            }
        }
    }

    private func writeContentToDisk(_ text: String) {
        guard let url = currentFileURL else { return }
        suppressWatchUntil = Date().addingTimeInterval(0.6)
        do {
            if url.pathExtension.lowercased() == "plist",
               let fmt = originalPlistFormat,
               fmt == .binary,
               let xmlData = text.data(using: .utf8) {
                let plistObj = try PropertyListSerialization.propertyList(from: xmlData, options: [], format: nil)
                let binaryData = try PropertyListSerialization.data(fromPropertyList: plistObj, format: .binary, options: 0)
                try binaryData.write(to: url, options: .atomic)
            } else {
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
            isDirty = false
            window?.isDocumentEdited = false
            startWatching(url)
            webView?.evaluateJavaScript("window.vorkSaved && window.vorkSaved(true, '已保存到磁盘')", completionHandler: nil)
        } catch {
            let msg = error.localizedDescription.replacingOccurrences(of: "'", with: "\\'")
            webView?.evaluateJavaScript("window.vorkSaved && window.vorkSaved(false, '保存失败: \(msg)')", completionHandler: nil)
        }
    }

    private static func jsonSafePlistObject(_ obj: Any) -> Any {
        switch obj {
        case let dict as [String: Any]:
            var out: [String: Any] = [:]
            for (k, v) in dict { out[k] = jsonSafePlistObject(v) }
            return out
        case let arr as [Any]:
            return arr.map { jsonSafePlistObject($0) }
        case let date as Date:
            return ISO8601DateFormatter().string(from: date)
        case let data as Data:
            return "<Data \(data.count) bytes>"
        case let num as NSNumber:
            return num
        case let str as String:
            return str
        default:
            return String(describing: obj)
        }
    }

    // MARK: - Live File Watching

    private func startWatching(_ url: URL) {
        stopWatching()
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete],
            queue: DispatchQueue.main
        )
        source.setEventHandler { [weak self] in
            guard let self, let current = self.currentFileURL else { return }
            if Date() < self.suppressWatchUntil { return }
            let flags = source.data
            self.reloadWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if flags.contains(.rename) || flags.contains(.delete) {
                    self.startWatching(current)
                }
                if !self.isDirty {
                    self.sendFileToWebView(current)
                }
            }
            self.reloadWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: item)
        }
        source.setCancelHandler { [fd] in
            Darwin.close(fd)
        }
        fileWatcher = source
        source.resume()
    }

    private func stopWatching() {
        reloadWorkItem?.cancel()
        reloadWorkItem = nil
        fileWatcher?.cancel()
        fileWatcher = nil
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isWebReady = true
        if let url = currentFileURL {
            sendFileToWebView(url)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
            if url.scheme == "http" || url.scheme == "https" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
        }
        decisionHandler(.allow)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "vorkcastViewer", let body = message.body as? [String: Any],
              let action = body["action"] as? String else { return }

        switch action {
        case "copy":
            if let text = body["text"] as? String {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
            }
        case "dirty":
            if let dirty = body["isDirty"] as? Bool {
                isDirty = dirty
                window?.isDocumentEdited = dirty
            }
        case "save":
            if let text = body["content"] as? String {
                writeContentToDisk(text)
            }
        case "saveToNotes":
            if let store = notesStore,
               let title = body["title"] as? String,
               let content = body["content"] as? String {
                do {
                    _ = try store.createNote(title: title, body: content)
                    webView?.evaluateJavaScript("window.vorkNoteSaved && window.vorkNoteSaved(true, '已存入快速笔记')", completionHandler: nil)
                } catch {
                    webView?.evaluateJavaScript("window.vorkNoteSaved && window.vorkNoteSaved(false, '存入笔记失败')", completionHandler: nil)
                }
            }
        default:
            break
        }
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "文件有未保存的修改"
        alert.informativeText = "关闭窗口前是否放弃对「\(currentFileURL?.lastPathComponent ?? "当前文件")」的更改？"
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: "放弃并关闭")
        let response = alert.runModal()
        return response == .alertSecondButtonReturn
    }

    func windowWillClose(_ notification: Notification) {
        stopWatching()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "vorkcastViewer")
        webView?.navigationDelegate = nil
        webView?.onFilesDropped = nil
        window?.contentView = nil
        webView = nil
        onClose?(self)
    }
}

// MARK: - File Viewer Window Manager

@MainActor
final class FileViewerManager {
    private var controllers: [FileViewerWindowController] = []
    private var appearance: AppAppearance
    private weak var notesStore: NotesStore?

    init(appearance: AppAppearance = .system, notesStore: NotesStore? = nil) {
        self.appearance = appearance
        self.notesStore = notesStore
    }

    var activeController: FileViewerWindowController? {
        if let keyWin = NSApp.keyWindow,
           let matched = controllers.first(where: { $0.window === keyWin }) {
            return matched
        }
        return controllers.last
    }

    var hasOpenWindows: Bool {
        !controllers.isEmpty
    }

    func applyAppearance(_ appearance: AppAppearance) {
        self.appearance = appearance
        for wc in controllers {
            wc.applyAppearance(appearance)
        }
    }

    func openFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        for url in urls {
            let normalized = url.standardizedFileURL
            if let existing = controllers.first(where: { $0.currentFileURL?.standardizedFileURL == normalized }) {
                existing.reloadCurrentFile()
                bringToFront(existing)
                continue
            }
            if let empty = controllers.first(where: { $0.currentFileURL == nil }) {
                empty.loadFile(normalized)
                bringToFront(empty)
                continue
            }
            let wc = createWindow(for: normalized)
            bringToFront(wc)
        }
    }

    func presentOpenPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = "选择要查看的文件"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        if panel.runModal() == .OK {
            openFiles(panel.urls)
        }
    }

    private func createWindow(for url: URL?) -> FileViewerWindowController {
        let origin: NSPoint? = controllers.last?.window.map {
            NSPoint(x: $0.frame.minX, y: $0.frame.maxY)
        }
        let wc = FileViewerWindowController(
            fileURL: url,
            appearance: appearance,
            notesStore: notesStore,
            cascadeFrom: origin
        )
        wc.onClose = { [weak self] closed in
            self?.controllers.removeAll { $0 === closed }
        }
        wc.onOpenDroppedFiles = { [weak self] urls, target in
            guard let self, let first = urls.first else { return }
            target.loadFile(first)
            if urls.count > 1 {
                self.openFiles(Array(urls.dropFirst()))
            }
        }
        controllers.append(wc)
        return wc
    }

    private func bringToFront(_ wc: FileViewerWindowController) {
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [.activateAllWindows])
    }
}
