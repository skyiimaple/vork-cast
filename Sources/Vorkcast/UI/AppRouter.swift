import AppKit
import Foundation

public enum PaletteRoute: Equatable {
    case root
    case clipboard
    case notes
    case launcher
    case shortcuts
    case agents
    case cleaner
    case uninstaller
    case settings
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var route: PaletteRoute = .root
    @Published var selectedSettingsTab: SettingsTab = .general
    @Published var rootQuery: String = ""
    @Published var previousAppName: String?
    @Published var previousApp: NSRunningApplication?
    @Published var toastMessage: String?
    @Published var presentationToken: Int = 0
    @Published var resetToken: Int = 0

    func notifyPresented() {
        presentationToken &+= 1
    }

    func notifyReset() {
        resetToken &+= 1
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if self?.toastMessage == message {
                self?.toastMessage = nil
            }
        }
    }

    func resetTransientState() {
        rootQuery = ""
        toastMessage = nil
    }
}
