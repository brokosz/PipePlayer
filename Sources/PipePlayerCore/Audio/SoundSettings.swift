import AVFoundation
import Combine
import Foundation

/// An installed instrument Audio Unit, identified the way Core Audio does,
/// so it can be found again after a relaunch.
package struct PluginID: Codable, Equatable, Hashable {
    package let type: UInt32
    package let subType: UInt32
    package let manufacturer: UInt32
    /// For display only; an update may rename a plugin without changing it.
    package let name: String

    package init(type: UInt32, subType: UInt32, manufacturer: UInt32, name: String) {
        self.type = type
        self.subType = subType
        self.manufacturer = manufacturer
        self.name = name
    }

    package init(_ component: AVAudioUnitComponent) {
        let d = component.audioComponentDescription
        self.init(type: d.componentType, subType: d.componentSubType, manufacturer: d.componentManufacturer, name: component.name)
    }

    package func isSameComponent(as other: PluginID) -> Bool {
        type == other.type && subType == other.subType && manufacturer == other.manufacturer
    }
}

/// Where every tab's sound comes from.
package enum SoundSource: Codable, Equatable {
    case builtIn
    case soundFont(path: String)
    case plugin(PluginID)
}

/// The app-wide sound setup from Settings: the source every tab plays
/// through, the drone and harmony levels, and the volume.
@MainActor
package final class SoundSettings: ObservableObject {
    package static let shared = SoundSettings(defaults: .standard)

    package static let sourceKey = "PipePlayer.soundSource"
    package static let droneLevelKey = "PipePlayer.droneLevel"
    package static let harmonyLevelKey = "PipePlayer.harmonyLevel"
    package static let volumeKey = "PipePlayer.volume"
    package static let recentSoundFontsKey = "PipePlayer.recentSoundFonts"
    package static let lastPluginKey = "PipePlayer.lastPlugin"
    package static let maxRecentSoundFonts = 10
    /// Where the SoundFont choice lived before Settings existed.
    package static let legacySoundFontKey = "PipePlayer.customSoundFontPath"
    /// Set once the bundled SoundFont has been added to Recents for someone
    /// who already had a saved choice, so clearing the menu sticks.
    package static let bundledSoundFontOfferedKey = "PipePlayer.bundledSoundFontOffered"
    /// The SoundFont that ships inside the app (CC0 Highland pipes samples).
    package nonisolated static let bundledSoundFontName = "FreesoundGHB"

    @Published package var source: SoundSource {
        didSet {
            problem = nil
            if case .soundFont(let path) = source { rememberSoundFont(path) }
            if case .plugin(let id) = source {
                lastPlugin = id
                if let data = try? JSONEncoder().encode(id) { defaults.set(data, forKey: Self.lastPluginKey) }
            }
            // A launch fallback is temporary: the saved choice comes back
            // once its drive is mounted or its plugin reinstalled.
            guard !isFallingBack else { return }
            if let data = try? JSONEncoder().encode(source) { defaults.set(data, forKey: Self.sourceKey) }
        }
    }
    private var isFallingBack = false
    /// The bundled SoundFont, where this app can play it from.
    package let bundledSoundFontPath: String?
    private let fallsBackToBundled: Bool
    /// iOS has no General MIDI sounds of its own to fall back on.
    #if os(iOS)
    package nonisolated static let fallsBackToBundledByDefault = true
    #else
    package nonisolated static let fallsBackToBundledByDefault = false
    #endif
    @Published package var droneLevel: Double { didSet { defaults.set(droneLevel, forKey: Self.droneLevelKey) } }
    @Published package var harmonyLevel: Double { didSet { defaults.set(harmonyLevel, forKey: Self.harmonyLevelKey) } }
    @Published package var volume: Double { didSet { defaults.set(volume, forKey: Self.volumeKey) } }
    /// The plugin chosen last, so picking Plugin in Settings goes back to
    /// it rather than loading whatever happens to be first in the list.
    @Published package private(set) var lastPlugin: PluginID?
    /// SoundFonts chosen before, newest first, for the Settings menu.
    @Published package private(set) var recentSoundFonts: [String] = []
    /// Why the saved source couldn't be used at launch, until another is chosen.
    @Published package private(set) var problem: String?

    private let defaults: UserDefaults
    private let installedPlugins: () -> [PluginID]
    private let fileExists: (String) -> Bool

    package init(
        defaults: UserDefaults,
        installedPlugins: @escaping () -> [PluginID] = { AudioUnitCatalog.availableInstruments().map(PluginID.init) },
        fileExists: @escaping (String) -> Bool = { SoundFontLibrary.canPlay($0) },
        bundledSoundFont: () -> URL? = { Bundle.main.url(forResource: SoundSettings.bundledSoundFontName, withExtension: "sf2") },
        installSoundFont: (URL) throws -> URL = SoundSettings.defaultInstall,
        findMoved: (String) -> String? = SoundFontLibrary.findMoved,
        fallsBackToBundled: Bool = SoundSettings.fallsBackToBundledByDefault
    ) {
        self.defaults = defaults
        self.installedPlugins = installedPlugins
        self.fileExists = fileExists

        // The bundled SoundFont, copied into ~/Library/SoundFonts like any
        // chosen one so it survives the app being moved. nil in `swift run`
        // and tests, or if the copy fails -- then it's the built-in sound.
        let bundled = bundledSoundFont().flatMap { try? installSoundFont($0).path }
        bundledSoundFontPath = bundled
        self.fallsBackToBundled = fallsBackToBundled

        func current(_ path: String) -> String { fileExists(path) ? path : findMoved(path) ?? path }
        var hadSavedChoice = true
        if let data = defaults.data(forKey: Self.sourceKey),
           let saved = try? JSONDecoder().decode(SoundSource.self, from: data) {
            if case .soundFont(let path) = saved { source = .soundFont(path: current(path)) } else { source = saved }
        } else if let legacy = defaults.string(forKey: Self.legacySoundFontKey) {
            source = .soundFont(path: legacy)
        } else if let bundled {
            // Not persisted: someone who never picks keeps following
            // whatever the app ships.
            source = .soundFont(path: bundled)
            hadSavedChoice = false
        } else {
            source = .builtIn
        }
        droneLevel = defaults.object(forKey: Self.droneLevelKey) as? Double ?? 0.7
        harmonyLevel = defaults.object(forKey: Self.harmonyLevelKey) as? Double ?? 0.7
        volume = defaults.object(forKey: Self.volumeKey) as? Double ?? 0.8

        if let data = defaults.data(forKey: Self.lastPluginKey) {
            lastPlugin = try? JSONDecoder().decode(PluginID.self, from: data)
        }
        if case .plugin(let id) = source { lastPlugin = id }
        recentSoundFonts = (defaults.stringArray(forKey: Self.recentSoundFontsKey) ?? []).map { current($0) }.filter(fileExists)
        if case .soundFont(let path) = source, fileExists(path) { rememberSoundFont(path) }
        // Someone who'd already chosen a sound before the app bundled one
        // gets it at the end of Recents, once, so they can find it.
        if hadSavedChoice, let bundled, !defaults.bool(forKey: Self.bundledSoundFontOfferedKey) {
            if !recentSoundFonts.contains(bundled), recentSoundFonts.count < Self.maxRecentSoundFonts {
                recentSoundFonts.append(bundled)
                defaults.set(recentSoundFonts, forKey: Self.recentSoundFontsKey)
            }
            defaults.set(true, forKey: Self.bundledSoundFontOfferedKey)
        }

        if defaults.object(forKey: Self.legacySoundFontKey) != nil {
            if let data = try? JSONEncoder().encode(source) { defaults.set(data, forKey: Self.sourceKey) }
            defaults.removeObject(forKey: Self.legacySoundFontKey)
        }
    }

    /// The Mac keeps its own copy, since the app can be moved. iOS plays the
    /// one inside the app.
    package nonisolated static func defaultInstall(_ url: URL) throws -> URL {
        #if os(macOS)
        return try SoundFontLibrary.install(url)
        #else
        return url
        #endif
    }

    private func rememberSoundFont(_ path: String) {
        var list = recentSoundFonts.filter { $0 != path }
        list.insert(path, at: 0)
        if list.count > Self.maxRecentSoundFonts { list.removeLast(list.count - Self.maxRecentSoundFonts) }
        recentSoundFonts = list
        defaults.set(list, forKey: Self.recentSoundFontsKey)
    }

    package func clearRecentSoundFonts() {
        recentSoundFonts = []
        defaults.set([String](), forKey: Self.recentSoundFontsKey)
        if case .soundFont(let path) = source { rememberSoundFont(path) }
    }

    /// Falls back to the built-in sound, saying why, when the saved
    /// SoundFont or plugin is no longer on this Mac.
    package func validateAtLaunch() {
        switch source {
        case .builtIn:
            return
        case .soundFont(let path):
            guard !fileExists(path) else { return }
            let name = (path as NSString).lastPathComponent
            fallBack()
            problem = "Couldn't find the SoundFont “\(name)”, so PipePlayer is using its built-in sound."
        case .plugin(let id):
            guard !installedPlugins().contains(where: { $0.isSameComponent(as: id) }) else { return }
            fallBack()
            problem = "The plugin “\(id.name)” isn't installed any more, so PipePlayer is using its built-in sound."
        }
    }

    /// Deletes an added SoundFont, going back to the bundled one if it was
    /// playing.
    package func removeSoundFont(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
        if source == .soundFont(path: url.path) { source = fallback }
        recentSoundFonts.removeAll { $0 == url.path }
        defaults.set(recentSoundFonts, forKey: Self.recentSoundFontsKey)
    }

    private var fallback: SoundSource {
        guard fallsBackToBundled, let bundledSoundFontPath else { return .builtIn }
        return .soundFont(path: bundledSoundFontPath)
    }

    private func fallBack() {
        isFallingBack = true
        defer { isFallingBack = false }
        source = fallback
    }

    /// Shows why the chosen source isn't playing, e.g. a plugin that failed
    /// to load; cleared when another source is chosen.
    package func reportProblem(_ message: String) {
        problem = message
    }
}

/// ~/Library/SoundFonts on the Mac (the one in the app's container, in the
/// Mac App Store build), the app's own folder on iOS: where PipePlayer keeps its own copy of every
/// SoundFont opened, so the choice survives the original being moved,
/// deleted or left on an unmounted drive.
package enum SoundFontLibrary {
    package static var folder: URL {
        #if os(macOS)
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/SoundFonts", isDirectory: true)
        #else
        return URL.applicationSupportDirectory.appendingPathComponent("SoundFonts", isDirectory: true)
        #endif
    }

    package struct NotASoundFont: LocalizedError {
        package let name: String
        package var errorDescription: String? { "“\(name)” isn't a SoundFont PipePlayer can play." }
    }

    /// The SoundFonts in `folder`, by name.
    package static func all(in folder: URL = folder) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { !$0.hasPrefix(".") && ($0 as NSString).pathExtension.lowercased() == "sf2" }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { folder.appendingPathComponent($0) }
    }

    /// `install`, for a file that turns out to be a SoundFont.
    package static func add(_ url: URL, to folder: URL = folder) throws -> URL {
        // One picked from Files or iCloud Drive is only lent.
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard !SoundFontPresetReader.presets(at: url).isEmpty else { throw NotASoundFont(name: url.lastPathComponent) }
        return try install(url, into: folder)
    }

    /// Where a SoundFont saved as `path` is now. iOS gives an app new
    /// folders with each update, so the saved one stops existing.
    package static func find(_ path: String, in folder: URL, bundled: URL?) -> String? {
        let name = (path as NSString).lastPathComponent
        let added = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: added.path) { return added.path }
        return bundled?.lastPathComponent == name ? bundled?.path : nil
    }

    /// There, and allowed: the sandbox can see that a file in
    /// ~/Library/SoundFonts exists, but not read it.
    package static func canPlay(_ path: String, isSandboxed: Bool = FilePermissions.isAppSandboxed) -> Bool {
        isSandboxed ? FileManager.default.isReadableFile(atPath: path) : FileManager.default.fileExists(atPath: path)
    }

    package static func findMoved(_ path: String) -> String? {
        #if os(macOS)
        // Settings brought into the sandbox name files outside it. Otherwise
        // a missing one may be on a drive that's away.
        return FilePermissions.isAppSandboxed ? find(path, in: folder, bundled: nil) : nil
        #else
        return find(path, in: folder, bundled: Bundle.main.url(forResource: SoundSettings.bundledSoundFontName, withExtension: "sf2"))
        #endif
    }

    /// Copies `url` into `folder` (created if needed) and returns the copy.
    /// A file already in the folder is used where it is; one with the same
    /// name and contents is reused; a different file of the same name gets
    /// a numbered name.
    package static func install(_ url: URL, into folder: URL = folder) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = url.standardizedFileURL.resolvingSymlinksInPath()
        if source.deletingLastPathComponent().path == folder.standardizedFileURL.resolvingSymlinksInPath().path {
            return source
        }
        var name = source.lastPathComponent
        let taken = Set(((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
        let existing = folder.appendingPathComponent(name)
        if fm.fileExists(atPath: existing.path) {
            if fm.contentsEqual(atPath: existing.path, andPath: source.path) { return existing }
            name = SetList.uniqueName(for: name, taken: taken)
        }
        let destination = folder.appendingPathComponent(name)
        try fm.copyItem(at: source, to: destination)
        return destination
    }
}
