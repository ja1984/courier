import Foundation
import Testing
@testable import CourierCore

@Suite struct UpdateCheckTests {
    private func version(_ string: String) throws -> AppVersion {
        try #require(AppVersion(string))
    }

    private func release(_ tag: String, draft: Bool = false, prerelease: Bool = false, assets: [GitHubRelease.Asset] = []) -> GitHubRelease {
        GitHubRelease(
            tagName: tag,
            htmlURL: URL(string: "https://github.com/ja1984/courier/releases/tag/\(tag)")!,
            draft: draft,
            prerelease: prerelease,
            assets: assets
        )
    }

    @Test(arguments: [
        ("1.2.3", "1.2.3"),
        ("v1.2.3", "1.2.3"),
        ("1.2", "1.2.0"),
        ("2", "2.0.0"),
        ("1.2.3-beta.1", "1.2.3-beta.1"),
        ("0.0.0-dev.42", "0.0.0-dev.42"),
        ("1.2.3+build.7", "1.2.3"),
    ])
    func parsesVersions(input: String, expected: String) throws {
        #expect(try version(input).description == expected)
    }

    @Test(arguments: ["", "v", "1.2.3.4", "1..2", "a.b.c", "1.2.-3", "1.2.3-", "1.2.3-beta..1", "１.2.3"])
    func rejectsInvalidVersions(input: String) {
        #expect(AppVersion(input) == nil)
    }

    @Test(arguments: [
        ("1.2.3", "1.2.4"),
        ("1.2.9", "1.3.0"),
        ("1.9.0", "1.10.0"),
        ("1.10.0", "2.0.0"),
        ("1.3.0-beta.1", "1.3.0"),
        ("1.3.0-alpha", "1.3.0-beta"),
        ("1.3.0-beta.2", "1.3.0-beta.10"),
        ("1.3.0-beta", "1.3.0-beta.1"),
        ("1.3.0-1", "1.3.0-alpha"),
        ("0.0.0-dev.5", "1.0.0"),
    ])
    func ordersVersions(older: String, newer: String) throws {
        #expect(try version(older) < version(newer))
        #expect(try !(version(newer) < version(older)))
    }

    @Test func treatsEquivalentVersionsAsEqual() throws {
        #expect(try version("v1.2") == version("1.2.0"))
    }

    @Test func recognisesDevelopmentBuilds() throws {
        #expect(try version("0.0.0-dev").isDevelopmentBuild)
        #expect(try version("0.0.0-dev.12").isDevelopmentBuild)
        #expect(try !version("1.3.0").isDevelopmentBuild)
        #expect(try !version("1.3.0-beta.1").isDevelopmentBuild)
    }

    @Test func offersNewerReleaseWithItsDiskImage() throws {
        let dmg = URL(string: "https://github.com/ja1984/courier/releases/download/v1.4.0/Courier-1.4.0.dmg")!
        let latest = release("v1.4.0", assets: [
            .init(name: "Courier-1.4.0.zip", browserDownloadURL: URL(string: "https://example.com/Courier-1.4.0.zip")!),
            .init(name: "Courier-1.4.0.dmg", browserDownloadURL: dmg),
        ])
        let update = try #require(UpdateCheck.availableUpdate(current: version("1.3.0"), latest: latest))
        #expect(update.version == (try version("1.4.0")))
        #expect(update.downloadURL == dmg)
        #expect(update.releaseNotesURL == latest.htmlURL)
    }

    @Test func fallsBackToReleasePageWithoutDiskImage() throws {
        let latest = release("v1.4.0")
        let update = try #require(UpdateCheck.availableUpdate(current: version("1.3.0"), latest: latest))
        #expect(update.downloadURL == latest.htmlURL)
    }

    @Test func offersNothingWhenUpToDateOrAhead() throws {
        #expect(UpdateCheck.availableUpdate(current: try version("1.3.0"), latest: release("v1.3.0")) == nil)
        #expect(UpdateCheck.availableUpdate(current: try version("1.4.0"), latest: release("v1.3.0")) == nil)
    }

    @Test func skipsTheVersionTheUserSkipped() throws {
        let current = try version("1.3.0")
        #expect(UpdateCheck.availableUpdate(current: current, latest: release("v1.4.0"), skipped: try version("1.4.0")) == nil)
        // A later release is offered again.
        #expect(UpdateCheck.availableUpdate(current: current, latest: release("v1.5.0"), skipped: try version("1.4.0")) != nil)
    }

    @Test func ignoresDraftsPreReleasesAndOddTags() throws {
        let current = try version("1.3.0")
        #expect(UpdateCheck.availableUpdate(current: current, latest: release("v1.4.0", draft: true)) == nil)
        #expect(UpdateCheck.availableUpdate(current: current, latest: release("v1.4.0", prerelease: true)) == nil)
        #expect(UpdateCheck.availableUpdate(current: current, latest: release("v1.4.0-beta.1")) == nil)
        #expect(UpdateCheck.availableUpdate(current: current, latest: release("nightly")) == nil)
    }

    @Test func isDueOncePerInterval() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(UpdateCheck.isDue(lastCheck: nil, now: now))
        #expect(!UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-60 * 60), now: now))
        #expect(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(-UpdateCheck.interval), now: now))
        // Last check "in the future" (clock moved back): check again rather than wait.
        #expect(UpdateCheck.isDue(lastCheck: now.addingTimeInterval(60 * 60), now: now))
    }

    @Test func decodesGitHubReleaseJSON() throws {
        let json = #"""
        {
          "tag_name": "v1.3.0",
          "name": "Courier 1.3.0",
          "html_url": "https://github.com/ja1984/courier/releases/tag/v1.3.0",
          "draft": false,
          "prerelease": false,
          "body": "## What's new",
          "assets": [
            {"name": "Courier-1.3.0.dmg", "size": 123, "browser_download_url": "https://github.com/ja1984/courier/releases/download/v1.3.0/Courier-1.3.0.dmg"}
          ]
        }
        """#
        let release = try GitHubRelease.decode(Data(json.utf8))
        #expect(release.tagName == "v1.3.0")
        #expect(release.assets.map(\.name) == ["Courier-1.3.0.dmg"])
        #expect(!release.draft && !release.prerelease)
    }
}
