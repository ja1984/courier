import AppKit
import CourierCore
import Observation

/// Asks GitHub for the latest Courier release, at most once a day (and whenever the user asks).
/// The request carries nothing about the user: no cookies, no identifiers, just the app version
/// in the User-Agent.
@Observable
final class UpdateChecker {
    enum ManualResult: Equatable {
        case upToDate(AppVersion)
        case available(AvailableUpdate)
        case failed(String)
    }

    /// A newer release, shown as a banner until the user acts on it or dismisses it.
    private(set) var available: AvailableUpdate?
    private(set) var isChecking = false

    let currentVersion: AppVersion?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let session: URLSession

    private enum Key {
        static let lastCheck = "updateLastCheck"
        static let skippedVersion = "updateSkippedVersion"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        currentVersion = version.flatMap(AppVersion.init)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    private var isEnabled: Bool {
        defaults.object(forKey: SettingsKey.checkForUpdates) as? Bool ?? true
    }

    private var skippedVersion: AppVersion? {
        defaults.string(forKey: Key.skippedVersion).flatMap(AppVersion.init)
    }

    /// Runs for the life of the window: checks when due, then looks again every hour.
    /// Development builds never check on their own.
    func runAutomaticChecks() async {
        guard let currentVersion, !currentVersion.isDevelopmentBuild else { return }
        while !Task.isCancelled {
            let lastCheck = defaults.object(forKey: Key.lastCheck) as? Date
            if isEnabled, !isChecking, UpdateCheck.isDue(lastCheck: lastCheck) {
                // A failed automatic check stays quiet and is retried on the next due check.
                if case .success(let update) = await fetch(current: currentVersion) {
                    available = update
                }
            }
            try? await Task.sleep(for: .seconds(60 * 60))
        }
    }

    /// Check for Updates… in the app menu. Ignores the skipped version, so it can be offered again.
    func checkNow() async -> ManualResult {
        guard let currentVersion else { return .failed("This build of Courier has no version number.") }
        switch await fetch(current: currentVersion, includeSkipped: true) {
        case .success(let update?):
            available = update
            return .available(update)
        case .success(nil):
            return .upToDate(currentVersion)
        case .failure(let error):
            return .failed(error.localizedDescription)
        }
    }

    func download() {
        guard let available else { return }
        NSWorkspace.shared.open(available.downloadURL)
        self.available = nil
    }

    func openReleaseNotes() {
        guard let available else { return }
        NSWorkspace.shared.open(available.releaseNotesURL)
    }

    /// Hides this version for good; a later release is offered again.
    func skip() {
        guard let available else { return }
        defaults.set(available.version.description, forKey: Key.skippedVersion)
        self.available = nil
    }

    /// Hides the banner until the next check finds the release again.
    func dismiss() {
        available = nil
    }

    private struct CheckError: LocalizedError {
        let errorDescription: String?
    }

    private func fetch(current: AppVersion, includeSkipped: Bool = false) async -> Result<AvailableUpdate?, Error> {
        isChecking = true
        defer { isChecking = false }
        var request = URLRequest(url: UpdateCheck.latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Courier/\(current)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw CheckError(errorDescription: "GitHub answered with status \(code). Try again later.")
            }
            let release = try GitHubRelease.decode(data)
            defaults.set(Date(), forKey: Key.lastCheck)
            return .success(UpdateCheck.availableUpdate(
                current: current, latest: release, skipped: includeSkipped ? nil : skippedVersion
            ))
        } catch {
            return .failure(error)
        }
    }
}
