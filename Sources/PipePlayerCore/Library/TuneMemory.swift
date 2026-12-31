import Foundation

/// What the Mac keeps with a tab: a tune's tempo, mutes, harmonies and
/// instrument, remembered on this device by where the file is in the library.
/// A set's tempos and harmonies are in the set itself.
@MainActor
package final class TuneMemory {
    private struct Remembered: Codable {
        var tempo: Double?
        var mutes: [String] = []
        var harmonies: [String] = []
        var instrument: Int?
    }

    private let root: URL
    private let defaults: UserDefaults
    private static let key = "PipePlayer.tuneMemory"

    package init(root: URL, defaults: UserDefaults = .standard) {
        self.root = root
        self.defaults = defaults
    }

    private var all: [String: Remembered] {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Remembered].self, from: $0) } ?? [:] }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.key) }
    }

    private func path(of url: URL) -> String {
        SetList.relativePath(of: url, from: root.appendingPathComponent("library"))
    }

    package func remember(_ state: AppState) {
        guard let url = state.currentURL else { return }
        var item = Remembered(mutes: state.engine.mutedVoiceIDs.sorted(), instrument: state.engine.instrumentProgram)
        if !state.isSet {
            item.tempo = state.tempoOverride
            item.harmonies = state.harmonyURLs.map(path(of:))
        }
        all[path(of: url)] = item
    }

    /// `old`, a file or folder in the library, is now `new`.
    package func moved(from old: URL, to new: URL) {
        func now(_ path: String) -> String {
            root.appendingPathComponent(path).moved(from: old, to: new).map(self.path(of:)) ?? path
        }
        var kept: [String: Remembered] = [:], moved: [String: Remembered] = [:]
        for (path, item) in all {
            var item = item
            item.harmonies = item.harmonies.map(now)
            if now(path) == path { kept[path] = item } else { moved[now(path)] = item }
        }
        // Over anything remembered for a file that used to be there.
        all = kept.merging(moved) { $1 }
    }

    /// Call once the file is open. A harmony that's gone is skipped.
    package func restore(_ state: AppState) {
        guard let url = state.currentURL, let item = all[path(of: url)] else { return }
        if let instrument = item.instrument { state.engine.restoreInstrument(program: instrument) }
        if state.isSet {
            for id in item.mutes where state.engine.segments.contains(where: { $0.voices.contains { $0.id == id } }) {
                state.engine.setVoiceMuted(id: id, muted: true)
            }
            return
        }
        let harmonies = item.harmonies.map { root.appendingPathComponent($0).standardizedFileURL }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        if !harmonies.isEmpty { state.addHarmony(urls: harmonies) }
        state.applyPlaybackSettings(tempoOverride: item.tempo, mutedVoiceIDs: Set(item.mutes))
    }
}
