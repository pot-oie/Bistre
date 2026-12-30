import Foundation

public enum UpdateTarget: String, Equatable {
    case bistre
    case invokeAI
}

public struct AvailableUpdate: Equatable {
    public let target: UpdateTarget
    public let currentVersion: String?
    public let latestVersion: String
    public let releaseURL: URL
    public let sourceLabel: String?

    public init(
        target: UpdateTarget,
        currentVersion: String?,
        latestVersion: String,
        releaseURL: URL,
        sourceLabel: String? = nil
    ) {
        self.target = target
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.releaseURL = releaseURL
        self.sourceLabel = sourceLabel
    }
}

/// Pure, side-effect-free scheduling and filtering rules for automatic update checks.
public enum UpdatePolicy {
    public static let defaultCheckInterval: TimeInterval = 24 * 60 * 60

    /// Returns `true` when automatic checks are enabled and enough time has elapsed since `lastCheckAt`.
    public static func shouldRunAutoCheck(
        enabled: Bool,
        lastCheckAt: TimeInterval,
        now: TimeInterval,
        interval: TimeInterval = defaultCheckInterval
    ) -> Bool {
        guard enabled else { return false }
        if lastCheckAt <= 0 { return true }
        return (now - lastCheckAt) >= interval
    }

    /// Returns `true` when `latestVersion` is strictly newer than `currentVersion`
    /// and has not already been skipped via `ignoredVersion` (or is strictly newer than `ignoredVersion`).
    public static func shouldNotify(
        latestVersion: String?,
        currentVersion: String?,
        ignoredVersion: String?
    ) -> Bool {
        guard let latest = latestVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !latest.isEmpty else {
            return false
        }
        guard let current = currentVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
              !current.isEmpty else {
            return false
        }
        guard SemVer.isVersion(latest, newerThan: current) else {
            return false
        }
        if let ignored = ignoredVersion?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ignored.isEmpty,
           !SemVer.isVersion(latest, newerThan: ignored) {
            return false
        }
        return true
    }
}
