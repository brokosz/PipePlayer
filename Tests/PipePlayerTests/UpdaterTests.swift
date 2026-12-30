import Testing
@testable import PipePlayer
@testable import PipePlayerCore

@MainActor
struct UpdaterTests {
    /// Sparkle only starts in a packaged build that names a feed and key;
    /// `swift run` and tests would otherwise get its "failed to start" alert.
    @Test func updaterStartsOnlyWithFeedAndKey() {
        let feed = "https://github.com/brokosz/PipePlayer/releases/latest/download/appcast.xml"
        #expect(Updater.shouldStart(info: ["SUFeedURL": feed, "SUPublicEDKey": "abc="]))
        #expect(!Updater.shouldStart(info: ["SUFeedURL": feed]))
        #expect(!Updater.shouldStart(info: ["SUPublicEDKey": "abc="]))
        #expect(!Updater.shouldStart(info: ["SUFeedURL": "", "SUPublicEDKey": ""]))
        #expect(!Updater.shouldStart(info: nil))
    }
}
