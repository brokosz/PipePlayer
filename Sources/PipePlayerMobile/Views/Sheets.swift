#if os(iOS)
import PipePlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// A form in a sheet, with Done.
struct SheetForm<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form { content }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct MetronomeOptions: View {
    @ObservedObject private var settings = MetronomeSettings.shared
    @ObservedObject var engine: PlaybackEngine

    var body: some View {
        SheetForm(title: "Metronome") {
            Toggle("Metronome", isOn: $engine.isMetronomeOn)
            Picker("Subdivision", selection: $settings.pattern.subdivision) {
                Text("Beat").tag(Subdivision.beat)
                Text("Halves").tag(Subdivision.halves)
                Text("Triplets").tag(Subdivision.triplets)
                Text("Quarters").tag(Subdivision.quarters)
            }
            Picker("Accents", selection: $settings.pattern.accents) {
                Text("First beat").tag(AccentMode.firstBeat)
                Text("All equal").tag(AccentMode.allEqual)
                Text("Strong-weak").tag(AccentMode.strongWeak)
                Text("Custom").tag(AccentMode.custom)
            }
            let meter = engine.currentMeter ?? .assumed
            Section {
                HStack {
                    ForEach(Array(settings.pattern.beatSounds(for: meter).enumerated()), id: \.offset) { index, sound in
                        Button { settings.pattern.tapBeat(index + 1, in: meter) } label: {
                            Image(systemName: Self.symbol(sound))
                                .font(.title2)
                                .foregroundStyle(sound == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Beat \(index + 1), \(Self.name(sound))")
                    }
                }
            } header: {
                Text("Beats in \(meter.text)")
            } footer: {
                Text("Tap a beat to make it normal, accented or off.")
            }
            Picker("Count-in", selection: $settings.countIn) {
                Text("Off").tag(CountIn.off)
                Text("1 bar").tag(CountIn.oneBar)
                Text("2 bars").tag(CountIn.twoBars)
            }
            Picker("Sound", selection: $settings.voice) {
                Text("Click").tag(ClickVoice.click)
                Text("Beep").tag(ClickVoice.beep)
            }
            LevelRow(title: "Click volume", value: $settings.volume)
        }
    }

    private static func symbol(_ sound: ClickSound?) -> String {
        switch sound {
        case .strong: return "circle.fill"
        case .medium: return "circle.lefthalf.filled"
        case .weak, .subdivision: return "circle"
        case nil: return "circle.dashed"
        }
    }

    private static func name(_ sound: ClickSound?) -> String {
        switch sound {
        case .strong: return "accent"
        case .medium: return "medium"
        case .weak, .subdivision: return "normal"
        case nil: return "off"
        }
    }
}

struct SoundOptions: View {
    @ObservedObject private var settings = SoundSettings.shared
    @ObservedObject var engine: PlaybackEngine
    @State private var added = SoundFontLibrary.all()
    @State private var isChoosing = false
    @State private var isAdding = false
    @State private var problem: String?

    var body: some View {
        SheetForm(title: "Sound") {
            LevelRow(title: "Volume", value: $settings.volume)
            LevelRow(title: "Drone level", value: $settings.droneLevel)
            LevelRow(title: "Harmony level", value: $settings.harmonyLevel)
            if engine.customSoundFontPresets.count > 1 {
                Picker("Instrument", selection: $engine.instrumentProgram) {
                    ForEach(engine.customSoundFontPresets, id: \.program) { Text($0.name).tag($0.program) }
                }
            }
            Section {
                if let path = settings.bundledSoundFontPath { row("Highland Bagpipe", path: path) }
                ForEach(added, id: \.path) { url in
                    row(url.deletingPathExtension().lastPathComponent, path: url.path)
                        .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { remove(url) } }
                }
                Button { isChoosing = true } label: {
                    HStack {
                        Label("Add SoundFont…", systemImage: "plus")
                        if isAdding { Spacer(); ProgressView() }
                    }
                }
                .disabled(isAdding)
            } header: {
                Text("SoundFont")
            } footer: {
                Text(settings.problem ?? "Any .sf2 file. It's copied to this device, and every tune plays through it. Swipe one to delete it.")
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [UTType(filenameExtension: "sf2")].compactMap { $0 }) { result in
            switch result {
            case .success(let url): add(url)
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .alert("PipePlayer", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: {
            Text(problem ?? "")
        }
    }

    private func row(_ name: String, path: String) -> some View {
        let isCurrent = settings.source == .soundFont(path: path)
        return Button { if !isCurrent { settings.source = .soundFont(path: path) } } label: {
            HStack {
                Text(name).foregroundStyle(Color.primary)
                Spacer()
                if isCurrent { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// Off the main thread: SoundFonts can be hundreds of megabytes.
    private func add(_ url: URL) {
        isAdding = true
        Task {
            let result = await Task.detached { Result { try SoundFontLibrary.add(url) } }.value
            isAdding = false
            added = SoundFontLibrary.all()
            switch result {
            case .success(let copy): settings.source = .soundFont(path: copy.path)
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }

    private func remove(_ url: URL) {
        do { try settings.removeSoundFont(at: url) } catch { problem = error.localizedDescription }
        added = SoundFontLibrary.all()
    }
}

/// Title, type and composer, saved in the tune's file.
struct TuneDetailsForm: View {
    @ObservedObject var model: MobileModel
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var type = ""
    @State private var composer = ""

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("Title") { TextField("Title", text: $title).multilineTextAlignment(.trailing) }
                LabeledContent("Type") { TextField("March, reel…", text: $type).multilineTextAlignment(.trailing) }
                LabeledContent("Composer") { TextField("Composer", text: $composer).multilineTextAlignment(.trailing) }
            }
            .navigationTitle("Tune Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .onAppear {
            title = model.state.tune?.title ?? ""
            type = model.state.tune?.typeText ?? ""
            composer = model.state.tune?.composer ?? ""
        }
    }

    private func save() {
        dismiss()
        model.attempt {
            try model.state.setTuneInfo(.title, to: title)
            try model.state.setTuneInfo(.type, to: type)
            try model.state.setTuneInfo(.composer, to: composer)
        }
        model.library.refresh()
    }
}

/// Renders the tune or set to a file, then offers to share it.
struct ExportSheet: View {
    let format: AudioExportFormat
    let name: String
    @ObservedObject var engine: PlaybackEngine
    @Environment(\.dismiss) private var dismiss
    @State private var file: URL?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let file {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
                    Text(file.lastPathComponent).font(.headline)
                    ShareLink("Share or Save…", item: file).buttonStyle(.borderedProminent)
                } else if let problem {
                    Text(problem).multilineTextAlignment(.center)
                } else {
                    ProgressView("Exporting…", value: engine.exportProgress)
                }
            }
            .padding(24)
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(file == nil && problem == nil ? "Cancel" : "Done") {
                        if engine.isExporting { engine.cancelExport() }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .interactiveDismissDisabled(engine.isExporting)
        .onAppear(perform: start)
        .onDisappear { if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
    }

    private func start() {
        guard file == nil, !engine.isExporting else { return }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "[/:]", with: "-", options: .regularExpression)
        let url = folder.appendingPathComponent("\(safe).\(format.fileExtension)")
        engine.exportAudio(to: url, format: format) { result in
            switch result {
            case .success: file = url
            case .failure(let error): problem = error.localizedDescription
            }
        }
    }
}
#endif
