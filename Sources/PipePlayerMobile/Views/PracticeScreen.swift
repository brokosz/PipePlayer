#if os(iOS)
import PipePlayerCore
import SwiftUI
import UIKit

struct PracticeScreen: View {
    @ObservedObject var model: MobileModel
    @ObservedObject var state: AppState
    @ObservedObject var engine: PlaybackEngine
    let layout: PracticeLayout
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var sheet: Sheet?
    @State private var isRenaming = false
    @State private var newName = ""

    private enum Sheet: Identifiable {
        case tunes, metronome, sound, details, harmony, addTunes
        case export(AudioExportFormat)
        var id: String {
            if case .export(let format) = self { return "export-\(format.rawValue)" }
            return "\(self)"
        }
    }

    /// Too little room for it once the text is very large.
    private var showsInlineSetList: Bool { state.isSet && layout.showsInlineSetList && !textSize.isAccessibilitySize }
    private var showsTunesButton: Bool { state.isSet && !layout.showsSidebar && !showsInlineSetList }

    var body: some View {
        content
            .navigationTitle(state.isSet ? model.title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: $sheet, content: sheetView)
            .alert("Rename Set", isPresented: $isRenaming) {
                TextField("Name", text: $newName)
                Button("Cancel", role: .cancel) {}
                Button("Rename") { model.rename(to: newName) }
            }
            .onChange(of: model.isAddingTunes, initial: true) { _, adding in
                if adding { model.isAddingTunes = false; sheet = .addTunes }
            }
            .onChange(of: engine.state, initial: true) { _, new in UIApplication.shared.isIdleTimerDisabled = new == .playing }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    @ViewBuilder private var content: some View {
        switch layout.split {
        case .none:
            VStack(spacing: 0) {
                if showsInlineSetList {
                    SetTuneList(model: model, state: state, engine: engine)
                    Divider()
                    tuneArea.padding(.horizontal, 20).padding(.top, 14)
                } else {
                    ScrollView { tuneArea.padding(20) }
                }
                controls(withSlider: true).padding(.horizontal, 20).padding(.vertical, 12)
            }
            // Lines stay a readable length on a big iPad.
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        case .topAndBottom:
            SplitHalves(split: .topAndBottom) {
                VStack(spacing: 8) {
                    ScrollView { tuneArea.padding(20) }
                    TimeSlider(engine: engine).padding(.horizontal, 20).padding(.bottom, 12)
                }
            } second: {
                centred { controls(withSlider: false) }
            }
        case .sideBySide:
            SplitHalves(split: .sideBySide) {
                ScrollView { tuneArea.padding(20) }
            } second: {
                centred { controls(withSlider: true) }
            }
        }
    }

    /// In the middle when there's room, scrolling when there isn't.
    private func centred<Content: View>(@ViewBuilder _ view: () -> Content) -> some View {
        let view = view().padding(.horizontal, 20).padding(.vertical, 10).frame(maxWidth: 560)
        return ViewThatFits(in: .vertical) {
            view.frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView { view.frame(maxWidth: .infinity) }
        }
    }

    private var tuneArea: some View {
        VStack(alignment: .leading, spacing: 14) {
            if showsTunesButton {
                Button { sheet = .tunes } label: {
                    Label(engine.segments.isEmpty ? "Tunes" : "Tune \(engine.currentSegmentIndex + 1) of \(engine.segments.count)", systemImage: "music.note.list")
                        .frame(minHeight: 32)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Shows the set's tunes")
            }
            if let title = engine.currentTitle {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    details
                }
                PartsBar(engine: engine)
                if engine.currentVoices.count > 1 { VoiceMutes(state: state, engine: engine) }
            } else {
                Text("Add tunes to the set to play it.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Type, time signature, then composer: last, and the one to be cut off,
    /// since it can run long.
    @ViewBuilder private var details: some View {
        let tune = engine.currentVoices.first?.tune
        let meter = engine.currentMeter?.text
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            if let type = tune?.displayType { Text(type).fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: false) }
            if tune?.displayType != nil, meter != nil { dot }
            if let meter { Text(meter).fixedSize().accessibilityLabel("Time signature \(meter)") }
            if let composer = tune?.composer, !composer.isEmpty {
                if tune?.displayType != nil || meter != nil { dot }
                Text(composer).lineLimit(textSize.isAccessibilitySize ? nil : 1).accessibilityLabel("Composer \(composer)")
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private var dot: some View {
        if !textSize.isAccessibilitySize { Text("·").foregroundStyle(.tertiary).accessibilityHidden(true) }
    }

    private func controls(withSlider: Bool) -> some View {
        VStack(spacing: 14) {
            if withSlider { TimeSlider(engine: engine) }
            TempoControl(engine: engine)
            TransportRow(engine: engine)
            ModeToggles(engine: engine) { sheet = .metronome }
        }
        .disabled(engine.isExporting)
        // Larger than this they'd fill the screen; what they say is short.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if state.isSet {
            ToolbarItem(placement: .primaryAction) {
                Button { state.setSetLocked(!state.isSetLocked) } label: {
                    Image(systemName: state.isSetLocked ? "lock.fill" : "lock.open")
                }
                .accessibilityLabel(state.isSetLocked ? "Unlock Set" : "Lock Set")
            }
        }
        ToolbarItem(placement: .primaryAction) {
            Menu { menu } label: { Label("More", systemImage: "ellipsis.circle") }
        }
    }

    @ViewBuilder private var menu: some View {
        Section {
            Button("Sound…", systemImage: "speaker.wave.2") { sheet = .sound }
            Button("Metronome Options…", systemImage: "metronome") { sheet = .metronome }
            let parts = engine.partTimeline.enumerated().filter { $0.element.tuneIndex == engine.currentSegmentIndex }
            if parts.count > 1 {
                Menu("Loop up to Part", systemImage: "repeat") {
                    ForEach(parts, id: \.offset) { item in
                        Button("Part \(item.element.partIndex + 1)") { engine.extendPartLoop(to: item.offset) }
                    }
                }
            }
        }
        Section {
            if state.isSet {
                if !state.isSetLocked {
                    Button("Add Tunes…", systemImage: "plus") { sheet = .addTunes }
                    Button("Rename Set…", systemImage: "pencil") { newName = model.title; isRenaming = true }
                }
            } else {
                Button("Tune Details…", systemImage: "pencil") { sheet = .details }
                Button("Make a Set from This Tune", systemImage: "music.note.list") { model.makeSetFromTune() }
            }
            if !engine.segments.isEmpty, !state.isSetLocked {
                Button("Add Harmony…", systemImage: "plus") { sheet = .harmony }
                let harmonies = engine.currentVoices.filter { state.isHarmony($0.id) }
                if !harmonies.isEmpty {
                    Menu("Remove Harmony", systemImage: "minus") {
                        ForEach(harmonies) { voice in Button(voice.name) { state.removeHarmony(voiceID: voice.id) } }
                    }
                }
            }
        }
        Section {
            if !engine.segments.isEmpty {
                Menu("Export Audio", systemImage: "waveform") {
                    ForEach(AudioExportFormat.allCases) { format in
                        Button(format.displayName) { engine.pause(); sheet = .export(format) }
                    }
                }
            }
            if let url = state.currentURL { ShareLink(item: url) { Label(state.isSet ? "Share Set…" : "Share Tune…", systemImage: "square.and.arrow.up") } }
            Link(destination: userGuide) { Label("User Guide", systemImage: "questionmark.circle") }
        }
    }

    @ViewBuilder private func sheetView(_ sheet: Sheet) -> some View {
        switch sheet {
        case .tunes:
            NavigationStack {
                SetTuneList(model: model, state: state, engine: engine)
                    .navigationTitle(model.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { self.sheet = nil } } }
            }
            .presentationDetents([.medium, .large])
        case .metronome: MetronomeOptions(engine: engine)
        case .sound: SoundOptions(engine: engine).presentationDetents([.medium, .large])
        case .details: TuneDetailsForm(model: model).presentationDetents([.medium])
        case .harmony: TunePicker(title: "Add Harmony", model: model) { state.addHarmony(urls: $0) }
        case .addTunes: TunePicker(title: "Add Tunes", model: model) { state.addToSet(urls: $0) }
        case .export(let format): ExportSheet(format: format, name: state.exportName, engine: engine)
        }
    }
}
#endif
