import Cocoa
import Sparkle

/// Thin, zero-idle-overhead wrapper around Sparkle 2 (`SPUStandardUpdaterController`).
/// Activates only when running inside a `.app` bundle with a configured `SUPublicEDKey`,
/// gracefully falling back to GitHub Releases browser download otherwise.
final class SparkleUpdaterBridge: NSObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController?

    var isAvailable: Bool {
        controller != nil
    }

    override init() {
        super.init()
        guard Self.isSparkleConfiguredInBundle() else { return }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
    }

    static func isSparkleConfiguredInBundle() -> Bool {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return false }
        guard let pubKey = Bundle.main.infoDictionary?["SUPublicEDKey"] as? String else { return false }
        let trimmed = pubKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !trimmed.hasPrefix("REPLACE_WITH")
    }

    func checkForUpdates() {
        guard let controller = controller else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    // Never show Sparkle's first-launch permission dialog; Bistre's own UpdateScheduler manages cadence.
    func updaterShouldPromptForPermissionOnLaunch(_ updater: SPUUpdater) -> Bool {
        false
    }
}
