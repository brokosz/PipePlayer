import Foundation
@testable import PipePlayerCore

// Shared with PipePlayerMobileTests, which links to this file.

/// A tune file of its own name and tempo.
func writeTune(_ title: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "X:1\nT:\(title)\nM:4/4\nL:1/4\nQ:1/4=60\nK:HP\n|:ABcd|efga:|\n".write(to: url, atomically: true, encoding: .utf8)
}

func scratchFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PipePlayerMobileTests/\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.resolvingSymlinksInPath()
}

@MainActor
func scratchRecents() -> RecentTunes {
    RecentTunes(defaults: UserDefaults(suiteName: "PipePlayerMobileTests-\(UUID().uuidString)")!)
}
