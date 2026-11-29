import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Whether macOS reopens PipePlayer's tabs at launch. Backed by the app's
/// own `NSQuitAlwaysKeepsWindows`, which overrides the system-wide
/// "Close windows when quitting an application" for this app only.
struct ReopenTabs {
    static let key = "NSQuitAlwaysKeepsWindows"
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.key) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.key) }
    }
}

/// PipePlayer → Settings… (⌘,)
struct SettingsView: View {
    @ObservedObject var updater: Updater

    var body: some View {
        TabView {
            SoundSettingsTab()
                .tabItem { Label("Sound", systemImage: "speaker.wave.2") }
            GeneralSettingsTab(updater: updater)
                .tabItem { Label("General", systemImage: "gearshape") }
        }
        .frame(width: 460)
    }
}

/// The source picker's three choices. File-level, and the picker's setter
/// is a closure rather than a method reference: Swift 6.1 (Xcode 16.4, the
/// release runner) crashes generating code for the nested-enum form.
private enum SoundSourceKind: Hashable { case builtIn, soundFont, plugin }

private struct SoundSettingsTab: View {
    @ObservedObject private var settings = SoundSettings.shared
    @State private var plugins: [AVAudioUnitComponent] = []

    private var kind: SoundSourceKind {
        switch settings.source {
        case .builtIn: return .builtIn
        case .soundFont: return .soundFont
        case .plugin: return .plugin
        }
    }

    var body: some View {
        Form {
            Picker("Sound source", selection: Binding(get: { kind }, set: { choose($0) })) {
                Text("Built-in").tag(SoundSourceKind.builtIn)
                Text("SoundFont").tag(SoundSourceKind.soundFont)
                Text("Plugin").tag(SoundSourceKind.plugin)
                    .disabled(plugins.isEmpty)
            }
            .pickerStyle(.radioGroup)

            if plugins.isEmpty {
                Text("No instrument plugins are installed on this Mac.")
                    .foregroundStyle(.secondary)
            }

            switch settings.source {
            case .builtIn:
                Text("Apple's General MIDI sounds, built into macOS.")
                    .foregroundStyle(.secondary)
            case .soundFont(let path):
                LabeledContent("SoundFont") {
                    Menu((path as NSString).lastPathComponent) { soundFontItems(current: path) }
                        .fixedSize()
                }
            case .plugin(let id):
                LabeledContent("Plugin") {
                    Menu(id.name) { pluginItems }
                        .fixedSize()
                }
            }

            if let problem = settings.problem {
                Text(problem)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            levelSlider("Drone level", value: $settings.droneLevel)
            levelSlider("Harmony level", value: $settings.harmonyLevel)
        }
        .padding(20)
        .onAppear { plugins = AudioUnitCatalog.availableInstruments() }
    }

    /// Like the main window's volume slider: speaker icons at each end,
    /// snapping to 10% marks.
    private func levelSlider(_ title: String, value: Binding<Double>) -> some View {
        Slider(value: value, in: 0...1, step: 0.1) {
            Text(title)
        } minimumValueLabel: {
            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
        } maximumValueLabel: {
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
        }
        .accessibilityLabel(title)
    }

    @ViewBuilder private var pluginItems: some View {
        if plugins.isEmpty {
            Text("No instrument plugins installed")
        }
        ForEach(Array(plugins.enumerated()), id: \.offset) { _, component in
            Button("\(component.name) — \(component.manufacturerName)") {
                settings.source = .plugin(PluginID(component))
            }
        }
    }

    @ViewBuilder private func soundFontItems(current: String) -> some View {
        ForEach(settings.recentSoundFonts, id: \.self) { path in
            Toggle((path as NSString).lastPathComponent, isOn: Binding(
                get: { path == current },
                set: { _ in settings.source = .soundFont(path: path) }
            ))
        }
        Divider()
        Button("Choose…") { chooseSoundFont() }
        Button("Show in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: current)])
        }
        if settings.recentSoundFonts.count > 1 {
            Button("Clear Menu") { settings.clearRecentSoundFonts() }
        }
    }

    private func choose(_ kind: SoundSourceKind) {
        guard kind != self.kind else { return }
        switch kind {
        case .builtIn:
            settings.source = .builtIn
        case .soundFont:
            if let recent = settings.recentSoundFonts.first {
                settings.source = .soundFont(path: recent)
            } else {
                chooseSoundFont()
            }
        case .plugin:
            let installed = plugins.map(PluginID.init)
            if let last = settings.lastPlugin, let match = installed.first(where: { $0.isSameComponent(as: last) }) {
                settings.source = .plugin(match)
            } else if let first = installed.first {
                settings.source = .plugin(first)
            }
        }
    }

    private func chooseSoundFont() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["sf2", "dls"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = SoundFontLibrary.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            settings.source = .soundFont(path: try SoundFontLibrary.install(url).path)
        } catch {
            settings.reportProblem("Couldn't copy “\(url.lastPathComponent)” to ~/Library/SoundFonts: \(error.localizedDescription)")
        }
    }
}

private struct GeneralSettingsTab: View {
    @ObservedObject var updater: Updater
    @State private var reopenTabs = ReopenTabs().isEnabled

    var body: some View {
        Form {
            Toggle("Reopen tabs at launch", isOn: $reopenTabs)
                .onChange(of: reopenTabs) { ReopenTabs().isEnabled = $0 }
            Toggle("Check for updates automatically", isOn: Binding(
                get: { updater.automaticallyChecksForUpdates },
                set: { updater.automaticallyChecksForUpdates = $0 }
            ))
            .disabled(!updater.canCheckForUpdates && !updater.automaticallyChecksForUpdates)
            Divider()
            LabeledContent("Enjoying PipePlayer?") {
                Link("Buy me a coffee on Ko-fi", destination: Links.kofi)
            }
        }
        .padding(20)
    }
}
