import AVFoundation
import Combine
import Foundation

/// An installed instrument Audio Unit, identified the way Core Audio does,
/// so it can be found again after a relaunch.
struct PluginID: Codable, Equatable, Hashable {
    let type: UInt32
    let subType: UInt32
    let manufacturer: UInt32
    /// For display only; an update may rename a plugin without changing it.
    let name: String

    init(type: UInt32, subType: UInt32, manufacturer: UInt32, name: String) {
        self.type = type
        self.subType = subType
        self.manufacturer = manufacturer
        self.name = name
    }

    init(_ component: AVAudioUnitComponent) {
        let d = component.audioComponentDescription
        self.init(type: d.componentType, subType: d.componentSubType, manufacturer: d.componentManufacturer, name: component.name)
    }

    func isSameComponent(as other: PluginID) -> Bool {
        type == other.type && subType == other.subType && manufacturer == other.manufacturer
    }
}

/// Where every tab's sound comes from.
enum SoundSource: Codable, Equatable {
    case builtIn
    case soundFont(path: String)
    case plugin(PluginID)
}

/// The app-wide sound setup from Settings: the source every tab plays
/// through, the drone and harmony levels, and the volume.
@MainActor
final class SoundSettings: ObservableObject {
    static let shared = SoundSettings(defaults: .standard)

    static let sourceKey = "PipePlayer.soundSource"
    static let droneLevelKey = "PipePlayer.droneLevel"
    static let harmonyLevelKey = "PipePlayer.harmonyLevel"
    static let volumeKey = "PipePlayer.volume"
    static let recentSoundFontsKey = "PipePlayer.recentSoundFonts"
    static let lastPluginKey = "PipePlayer.lastPlugin"
    static let maxRecentSoundFonts = 10
    /// Where the SoundFont choice lived before Settings existed.
    static let legacySoundFontKey = "PipePlayer.customSoundFontPath"
    /// Set once the bundled SoundFont has been added to Recents for someone
    /// who already had a saved choice, so clearing the menu sticks.
    static let bundledSoundFontOfferedKey = "PipePlayer.bundledSoundFontOffered"
    /// The SoundFont that ships inside the app (CC0 Highland pipes samples).
    static let bundledSoundFontName = "FreesoundGHB"

    @Published var source: SoundSource {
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
    @Published var droneLevel: Double { didSet { defaults.set(droneLevel, forKey: Self.droneLevelKey) } }
    @Published var harmonyLevel: Double { didSet { defaults.set(harmonyLevel, forKey: Self.harmonyLevelKey) } }
    @Published var volume: Double { didSet { defaults.set(volume, forKey: Self.volumeKey) } }
    /// The plugin chosen last, so picking Plugin in Settings goes back to
    /// it rather than loading whatever happens to be first in the list.
    @Published private(set) var lastPlugin: PluginID?
    /// SoundFonts chosen before, newest first, for the Settings menu.
    @Published private(set) var recentSoundFonts: [String] = []
    /// Why the saved source couldn't be used at launch, until another is chosen.
    @Published private(set) var problem: String?

    private let defaults: UserDefaults
    private let installedPlugins: () -> [PluginID]
    private let fileExists: (String) -> Bool

    init(
        defaults: UserDefaults,
        installedPlugins: @escaping () -> [PluginID] = { AudioUnitCatalog.availableInstruments().map(PluginID.init) },
        fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        bundledSoundFont: () -> URL? = { Bundle.main.url(forResource: SoundSettings.bundledSoundFontName, withExtension: "sf2") },
        installSoundFont: (URL) throws -> URL = { try SoundFontLibrary.install($0) }
    ) {
        self.defaults = defaults
        self.installedPlugins = installedPlugins
        self.fileExists = fileExists

        // The bundled SoundFont, copied into ~/Library/SoundFonts like any
        // chosen one so it survives the app being moved. nil in `swift run`
        // and tests, or if the copy fails -- then it's the built-in sound.
        let bundled = bundledSoundFont().flatMap { try? installSoundFont($0).path }

        var hadSavedChoice = true
        if let data = defaults.data(forKey: Self.sourceKey),
           let saved = try? JSONDecoder().decode(SoundSource.self, from: data) {
            source = saved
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
        recentSoundFonts = (defaults.stringArray(forKey: Self.recentSoundFontsKey) ?? []).filter(fileExists)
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

    private func rememberSoundFont(_ path: String) {
        var list = recentSoundFonts.filter { $0 != path }
        list.insert(path, at: 0)
        if list.count > Self.maxRecentSoundFonts { list.removeLast(list.count - Self.maxRecentSoundFonts) }
        recentSoundFonts = list
        defaults.set(list, forKey: Self.recentSoundFontsKey)
    }

    func clearRecentSoundFonts() {
        recentSoundFonts = []
        defaults.set([String](), forKey: Self.recentSoundFontsKey)
        if case .soundFont(let path) = source { rememberSoundFont(path) }
    }

    /// Falls back to the built-in sound, saying why, when the saved
    /// SoundFont or plugin is no longer on this Mac.
    func validateAtLaunch() {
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

    private func fallBack() {
        isFallingBack = true
        defer { isFallingBack = false }
        source = .builtIn
    }

    /// Shows why the chosen source isn't playing, e.g. a plugin that failed
    /// to load; cleared when another source is chosen.
    func reportProblem(_ message: String) {
        problem = message
    }
}

/// ~/Library/SoundFonts: where PipePlayer keeps its own copy of every
/// SoundFont opened, so the choice survives the original being moved,
/// deleted or left on an unmounted drive.
enum SoundFontLibrary {
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/SoundFonts", isDirectory: true)
    }

    /// Copies `url` into `folder` (created if needed) and returns the copy.
    /// A file already in the folder is used where it is; one with the same
    /// name and contents is reused; a different file of the same name gets
    /// a numbered name.
    static func install(_ url: URL, into folder: URL = folder) throws -> URL {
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
