import Foundation

public struct AppUpdateCheckResult {
    public let currentVersion: String
    public let latestVersion: String?
    public let releaseURL: URL
    public let errorMessage: String?

    public var hasUpdate: Bool {
        guard let latest = latestVersion else { return false }
        return SemVer.isVersion(latest, newerThan: currentVersion)
    }

    public init(currentVersion: String, latestVersion: String?, releaseURL: URL, errorMessage: String?) {
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.releaseURL = releaseURL
        self.errorMessage = errorMessage
    }
}

/// UI-free updater for Bistre itself.
/// Prefers the GitHub web `/releases/latest` HEAD redirect (avoids api.github.com 60/h rate limits)
/// and falls back to the Releases JSON API if needed.
public enum AppUpdateChecker {
    public static let releasesPageURL = URL(string: "https://github.com/pot-oie/bistre/releases")!
    private static let latestRedirectURL = URL(string: "https://github.com/pot-oie/bistre/releases/latest")!
    private static let latestReleaseAPI = URL(string: "https://api.github.com/repos/pot-oie/bistre/releases/latest")!

    public static func checkLatestRelease(
        currentVersion: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0",
        completion: @escaping (AppUpdateCheckResult) -> Void
    ) {
        var req = URLRequest(url: latestRedirectURL)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8.0
        req.setValue("Bistre-macOS", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { _, response, error in
            if error == nil,
               let finalURL = response?.url,
               let latest = InvokeUpdater.extractTagVersion(fromGitHubRedirectURL: finalURL.absoluteString) {
                DispatchQueue.main.async {
                    completion(AppUpdateCheckResult(
                        currentVersion: currentVersion,
                        latestVersion: latest,
                        releaseURL: finalURL,
                        errorMessage: nil
                    ))
                }
                return
            }

            // Fallback to GitHub Releases API
            fetchFromAPI(currentVersion: currentVersion, completion: completion)
        }.resume()
    }

    private static func fetchFromAPI(
        currentVersion: String,
        completion: @escaping (AppUpdateCheckResult) -> Void
    ) {
        var req = URLRequest(url: latestReleaseAPI)
        req.timeoutInterval = 8.0
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Bistre-macOS", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, response, error in
            DispatchQueue.main.async {
                guard error == nil,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      let data = data,
                      let parsed = parseReleaseAPIResponse(data) else {
                    completion(AppUpdateCheckResult(
                        currentVersion: currentVersion,
                        latestVersion: nil,
                        releaseURL: releasesPageURL,
                        errorMessage: error?.localizedDescription
                    ))
                    return
                }

                completion(AppUpdateCheckResult(
                    currentVersion: currentVersion,
                    latestVersion: parsed.version,
                    releaseURL: parsed.url ?? releasesPageURL,
                    errorMessage: nil
                ))
            }
        }.resume()
    }

    public static func parseReleaseAPIResponse(_ data: Data) -> (version: String, url: URL?)? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = json["tag_name"] as? String else {
            return nil
        }
        let version = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        guard !version.isEmpty else { return nil }
        let url = (json["html_url"] as? String).flatMap(URL.init(string:))
        return (version, url)
    }
}
