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
    /// Where the SoundFont choice lived before Settings existed.
    static let legacySoundFontKey = "PipePlayer.customSoundFontPath"

    @Published var source: SoundSource {
        didSet {
            problem = nil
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
    /// Why the saved source couldn't be used at launch, until another is chosen.
    @Published private(set) var problem: String?

    private let defaults: UserDefaults
    private let installedPlugins: () -> [PluginID]
    private let fileExists: (String) -> Bool

    init(
        defaults: UserDefaults,
        installedPlugins: @escaping () -> [PluginID] = { AudioUnitCatalog.availableInstruments().map(PluginID.init) },
        fileExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.defaults = defaults
        self.installedPlugins = installedPlugins
        self.fileExists = fileExists

        if let data = defaults.data(forKey: Self.sourceKey),
           let saved = try? JSONDecoder().decode(SoundSource.self, from: data) {
            source = saved
        } else if let legacy = defaults.string(forKey: Self.legacySoundFontKey) {
            source = .soundFont(path: legacy)
        } else {
            source = .builtIn
        }
        droneLevel = defaults.object(forKey: Self.droneLevelKey) as? Double ?? 0.7
        harmonyLevel = defaults.object(forKey: Self.harmonyLevelKey) as? Double ?? 0.7
        volume = defaults.object(forKey: Self.volumeKey) as? Double ?? 0.8

        if defaults.object(forKey: Self.legacySoundFontKey) != nil {
            if let data = try? JSONEncoder().encode(source) { defaults.set(data, forKey: Self.sourceKey) }
            defaults.removeObject(forKey: Self.legacySoundFontKey)
        }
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
