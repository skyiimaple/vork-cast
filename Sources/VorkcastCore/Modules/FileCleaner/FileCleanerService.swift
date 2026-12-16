import Foundation

/// On-demand macOS developer & system cache scanner/cleaner (zero background scanning).
public enum FileCleanerService {
    private static let installerExtensions: Set<String> = ["dmg", "pkg", "zip"]
    private static let minInstallerBytes: Int64 = 20 * 1024 * 1024 // 20 MB

    public static func defaultTargets(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        customPaths: [String] = []
    ) -> [CleanerTarget] {
        let home = homeDirectory.path
        var targets: [CleanerTarget] = [
            CleanerTarget(
                id: "xcode-derived-data",
                name: "Xcode DerivedData 编译缓存",
                category: .developer,
                path: "\(home)/Library/Developer/Xcode/DerivedData",
                safetyLevel: .safe,
                description: "Xcode 构建产物与索引缓存，下次编译时会自动重新生成。",
                isSelected: true
            ),
            CleanerTarget(
                id: "xcode-simulator-caches",
                name: "CoreSimulator 模拟器缓存",
                category: .developer,
                path: "\(home)/Library/Developer/CoreSimulator/Caches",
                safetyLevel: .safe,
                description: "iOS 模拟器运行时 dyld 与资源缓存。",
                isSelected: true
            ),
            CleanerTarget(
                id: "homebrew-cache",
                name: "Homebrew 下载缓存",
                category: .developer,
                path: "\(home)/Library/Caches/Homebrew",
                safetyLevel: .safe,
                description: "已下载的 Homebrew 软件包压缩归档。",
                isSelected: true
            ),
            CleanerTarget(
                id: "npm-cache",
                name: "npm 缓存",
                category: .developer,
                path: "\(home)/.npm/_cacache",
                safetyLevel: .safe,
                description: "npm 包管理器本地下载缓存。",
                isSelected: true
            ),
            CleanerTarget(
                id: "pnpm-cache",
                name: "pnpm 缓存",
                category: .developer,
                path: "\(home)/Library/Caches/pnpm",
                safetyLevel: .safe,
                description: "pnpm 元数据与临时缓存文件。",
                isSelected: true
            ),
            CleanerTarget(
                id: "yarn-cache",
                name: "Yarn 缓存",
                category: .developer,
                path: "\(home)/Library/Caches/Yarn",
                safetyLevel: .safe,
                description: "Yarn 下载的依赖归档缓存。",
                isSelected: true
            ),
            CleanerTarget(
                id: "bun-cache",
                name: "Bun 安装缓存",
                category: .developer,
                path: "\(home)/.bun/install/cache",
                safetyLevel: .safe,
                description: "Bun 下载的软件包缓存。",
                isSelected: true
            ),
            CleanerTarget(
                id: "pip-cache",
                name: "pip 缓存",
                category: .developer,
                path: "\(home)/Library/Caches/pip",
                safetyLevel: .safe,
                description: "Python pip 下载的 wheel 与源码包缓存。",
                isSelected: true
            ),
            CleanerTarget(
                id: "uv-cache",
                name: "uv 缓存",
                category: .developer,
                path: "\(home)/.cache/uv",
                safetyLevel: .safe,
                description: "Python uv 包管理器缓存。",
                isSelected: true
            ),
            CleanerTarget(
                id: "cargo-cache",
                name: "Cargo 依赖缓存",
                category: .developer,
                path: "\(home)/.cargo/registry/cache",
                safetyLevel: .safe,
                description: "Rust Cargo 下载的 .crate 归档缓存。",
                isSelected: true
            ),
            CleanerTarget(
                id: "go-build-cache",
                name: "Go 编译缓存",
                category: .developer,
                path: "\(home)/Library/Caches/go-build",
                safetyLevel: .safe,
                description: "Go 编译中间产物缓存，下次构建自动生成。",
                isSelected: true
            ),
            CleanerTarget(
                id: "user-logs",
                name: "用户应用日志",
                category: .logs,
                path: "\(home)/Library/Logs",
                safetyLevel: .safe,
                description: "各应用运行时产生的诊断日志与崩溃日志。",
                isSelected: true
            ),
            CleanerTarget(
                id: "user-caches",
                name: "用户应用缓存",
                category: .system,
                path: "\(home)/Library/Caches",
                safetyLevel: .moderate,
                description: "用户级应用缓存目录，清理安全但部分应用下次启动需重新预热。",
                isSelected: false
            ),
            CleanerTarget(
                id: "downloads-installers",
                name: "下载目录大安装包 (>20 MB)",
                category: .installers,
                path: "\(home)/Downloads",
                safetyLevel: .review,
                description: "仅将 ~/Downloads 中超过 20 MB 的 .dmg、.pkg、.zip 安装包移入废纸篓。",
                isSelected: false,
                trashInsteadOfDelete: true,
                deleteContentsOnly: true,
                isInstallerArchiveScan: true
            )
        ]

        for custom in customPaths {
            let expanded = (custom.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            guard !expanded.isEmpty else { continue }
            let name = URL(fileURLWithPath: expanded).lastPathComponent
            targets.append(
                CleanerTarget(
                    id: "custom-\(expanded)",
                    name: name.isEmpty ? expanded : name,
                    category: .custom,
                    path: expanded,
                    safetyLevel: .review,
                    description: "用户自定义清理目录。",
                    isSelected: false,
                    trashInsteadOfDelete: true,
                    deleteContentsOnly: true
                )
            )
        }

        return targets
    }

    public static func scan(targets: [CleanerTarget]) -> [CleanerTarget] {
        targets.map { target in
            if Task.isCancelled { return target }
            var updated = target
            let fm = FileManager.default
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: target.path, isDirectory: &isDir) else {
                updated.exists = false
                updated.sizeBytes = 0
                updated.fileCount = 0
                return updated
            }

            updated.exists = true
            let url = URL(fileURLWithPath: target.path, isDirectory: isDir.boolValue)

            if target.isInstallerArchiveScan {
                let matched = largeInstallerURLs(in: url)
                updated.fileCount = matched.count
                updated.sizeBytes = matched.reduce(0) { $0 + fileSize(at: $1) }
            } else if isDir.boolValue {
                let (bytes, count) = directoryUsage(at: url)
                updated.sizeBytes = bytes
                updated.fileCount = count
            } else {
                updated.sizeBytes = fileSize(at: url)
                updated.fileCount = 1
            }

            return updated
        }
    }

    public static func clean(targets: [CleanerTarget]) -> CleanupReport {
        let fm = FileManager.default
        var freedBytes: Int64 = 0
        var deletedCount = 0
        var failedPaths: [String] = []

        for target in targets where target.isSelected && target.exists {
            let url = URL(fileURLWithPath: target.path)

            if target.isInstallerArchiveScan {
                for installerURL in largeInstallerURLs(in: url) {
                    let size = fileSize(at: installerURL)
                    do {
                        try removeOrTrash(installerURL, trash: true)
                        freedBytes += size
                        deletedCount += 1
                    } catch {
                        failedPaths.append(installerURL.path)
                    }
                }
                continue
            }

            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue && target.deleteContentsOnly {
                let children = (try? fm.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: nil,
                    options: []
                )) ?? []
                for child in children {
                    let (childSize, _) = directoryOrFileUsage(at: child)
                    do {
                        try removeOrTrash(child, trash: target.trashInsteadOfDelete)
                        freedBytes += childSize
                        deletedCount += 1
                    } catch {
                        failedPaths.append(child.path)
                    }
                }
            } else {
                let (size, _) = directoryOrFileUsage(at: url)
                do {
                    try removeOrTrash(url, trash: target.trashInsteadOfDelete)
                    freedBytes += size
                    deletedCount += 1
                } catch {
                    failedPaths.append(url.path)
                }
            }
        }

        return CleanupReport(
            freedBytes: freedBytes,
            deletedCount: deletedCount,
            failedPaths: failedPaths
        )
    }

    public static func buildAgentReviewPrompt(targets: [CleanerTarget]) -> String {
        let active = targets.filter { $0.exists && $0.sizeBytes > 0 }
        guard !active.isEmpty else {
            return "我刚用 Vorkcast 扫描了系统缓存目录，当前没有可清理的大体积目标。"
        }

        var lines: [String] = [
            "我在 Vorkcast 文件清理里扫描到了以下目录，请帮我评估哪些可以安全清理、哪些清理前需要注意（例如是否会影响本地开发环境或登录态）：",
            ""
        ]
        for target in active {
            let sizeStr = ByteCountFormatter.string(fromByteCount: target.sizeBytes, countStyle: .file)
            let selectedMark = target.isSelected ? "[已勾选]" : "[未勾选]"
            lines.append("- \(selectedMark) **\(target.name)** (`\(target.path)`) — \(sizeStr) (\(target.fileCount) files, \(target.safetyLevel.displayName))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Helpers

    private static func largeInstallerURLs(in downloadsURL: URL) -> [URL] {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: downloadsURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .totalFileAllocatedSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return entries.filter { url in
            let ext = url.pathExtension.lowercased()
            guard installerExtensions.contains(ext) else { return false }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey])
            guard values?.isRegularFile == true else { return false }
            return fileSize(at: url) >= minInstallerBytes
        }
    }

    private static func removeOrTrash(_ url: URL, trash: Bool) throws {
        let fm = FileManager.default
        if trash {
            do {
                try fm.trashItem(at: url, resultingItemURL: nil)
                return
            } catch {
                // Fall back to direct removal only if Trash is unavailable on this volume.
                try fm.removeItem(at: url)
                return
            }
        } else {
            try fm.removeItem(at: url)
        }
    }

    private static func directoryOrFileUsage(at url: URL) -> (Int64, Int) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return (0, 0)
        }
        if isDir.boolValue {
            return directoryUsage(at: url)
        }
        return (fileSize(at: url), 1)
    }

    public static func directoryUsage(at url: URL) -> (bytes: Int64, files: Int) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return (0, 0)
        }

        var totalBytes: Int64 = 0
        var count = 0
        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            if values?.isRegularFile == true {
                count += 1
                totalBytes += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
            }
        }
        return (totalBytes, count)
    }

    private static func fileSize(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
    }
}
