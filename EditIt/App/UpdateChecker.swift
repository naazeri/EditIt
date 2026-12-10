import AppKit
import EditItCore
import Sparkle

/// In-app updates through Sparkle: checks the appcast published with each GitHub release
/// (daily by default), then asks: Install Update, Skip This Version or Remind Me Later.
final class UpdateChecker: NSObject, SPUUpdaterDelegate {
    static let repository = "naazeri/EditIt"

    private var controller: SPUStandardUpdaterController?

    /// Development builds have no update key; they never check.
    static var isConfigured: Bool {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return !key.isEmpty && !key.hasPrefix("$(")
    }

    override init() {
        super.init()
        guard Self.isConfigured else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        applySettings()
        controller.startUpdater()
    }

    /// Follows Settings ▸ Updates.
    func applySettings() {
        guard let updater = controller?.updater else { return }
        let settings = AppState.shared.settings.value
        if updater.automaticallyChecksForUpdates != settings.checkForUpdates {
            updater.automaticallyChecksForUpdates = settings.checkForUpdates
        }
        if updater.updateCheckInterval != settings.updateInterval.seconds {
            updater.updateCheckInterval = settings.updateInterval.seconds
        }
    }

    var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }

    /// "Check for Updates…": always reports the result.
    func check() {
        guard let controller else {
            let alert = NSAlert()
            alert.messageText = "Updates aren't available in this build."
            alert.informativeText = "Download the latest version from github.com/\(Self.repository)/releases."
            alert.runModal()
            return
        }
        controller.checkForUpdates(nil)
    }

    /// `EDITIT_UPDATE_FEED` points at a local appcast for testing. Updates still need a valid
    /// signature from the release key, so this can't be used to install anything else.
    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        ProcessInfo.processInfo.environment["EDITIT_UPDATE_FEED"]
    }
}
