import Foundation

/// A release version like 1.2.3 or 1.2.3-beta.1 (a leading "v" is ignored), ordered like SemVer.
public struct AppVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// Dot-separated identifiers after "-", e.g. ["beta", "1"]. Empty for a final release.
    public let prerelease: [String]

    public init?(_ string: String) {
        var text = string.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        // Build metadata ("+abc") doesn't affect ordering.
        if let plus = text.firstIndex(of: "+") { text = String(text[..<plus]) }
        let parts = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let raw = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        let numbers = raw.compactMap { $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) ? Int($0) : nil }
        guard (1...3).contains(raw.count), numbers.count == raw.count else { return nil }
        major = numbers[0]
        minor = numbers.count > 1 ? numbers[1] : 0
        patch = numbers.count > 2 ? numbers[2] : 0
        if parts.count == 2 {
            let identifiers = parts[1].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            guard !identifiers.contains(where: \.isEmpty) else { return nil }
            prerelease = identifiers
        } else {
            prerelease = []
        }
    }

    /// Builds made without a release version (local and manual CI builds) are 0.0.0-dev….
    public var isDevelopmentBuild: Bool { prerelease.first == "dev" }

    public var description: String {
        let core = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? core : "\(core)-\(prerelease.joined(separator: "."))"
    }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let left = [lhs.major, lhs.minor, lhs.patch], right = [rhs.major, rhs.minor, rhs.patch]
        if left != right { return left.lexicographicallyPrecedes(right) }
        // A pre-release sorts before its final release.
        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true), (true, false): return false
        case (false, true): return true
        case (false, false): break
        }
        for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
            switch (Int(a), Int(b)) {
            case let (x?, y?): return x < y
            case (_?, nil): return true // numeric identifiers sort before alphanumeric ones
            case (nil, _?): return false
            case (nil, nil): return a < b
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

/// The parts of a GitHub release (`GET /repos/{owner}/{repo}/releases/latest`) the update check uses.
public struct GitHubRelease: Decodable, Sendable, Equatable {
    public struct Asset: Decodable, Sendable, Equatable {
        public let name: String
        public let browserDownloadURL: URL

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
        }
    }

    public let tagName: String
    public let htmlURL: URL
    public let draft: Bool
    public let prerelease: Bool
    public let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
        case draft, prerelease, assets
    }

    public init(tagName: String, htmlURL: URL, draft: Bool = false, prerelease: Bool = false, assets: [Asset] = []) {
        self.tagName = tagName
        self.htmlURL = htmlURL
        self.draft = draft
        self.prerelease = prerelease
        self.assets = assets
    }

    public static func decode(_ data: Data) throws -> GitHubRelease {
        try JSONDecoder().decode(GitHubRelease.self, from: data)
    }
}

/// A newer release than the running app.
public struct AvailableUpdate: Equatable, Sendable {
    public let version: AppVersion
    /// The release page, with its notes.
    public let releaseNotesURL: URL
    /// The disk image when the release has one, else the release page.
    public let downloadURL: URL
}

public enum UpdateCheck {
    public static let latestReleaseURL = URL(string: "https://api.github.com/repos/ja1984/courier/releases/latest")!
    /// Automatic checks run at most this often.
    public static let interval: TimeInterval = 24 * 60 * 60

    /// Whether an automatic check is due.
    public static func isDue(lastCheck: Date?, now: Date = Date()) -> Bool {
        guard let lastCheck else { return true }
        // A clock set backwards shouldn't stop checks for good.
        return now.timeIntervalSince(lastCheck) >= interval || lastCheck > now
    }

    /// The release, if it's newer than `current` and not the version the user chose to skip.
    /// Drafts, pre-releases and tags that aren't versions are ignored.
    public static func availableUpdate(
        current: AppVersion, latest: GitHubRelease, skipped: AppVersion? = nil
    ) -> AvailableUpdate? {
        guard !latest.draft, !latest.prerelease,
              let version = AppVersion(latest.tagName), version.prerelease.isEmpty,
              version > current, version != skipped
        else { return nil }
        let dmg = latest.assets.first { $0.name.lowercased().hasSuffix(".dmg") }
        return AvailableUpdate(
            version: version,
            releaseNotesURL: latest.htmlURL,
            downloadURL: dmg?.browserDownloadURL ?? latest.htmlURL
        )
    }
}
