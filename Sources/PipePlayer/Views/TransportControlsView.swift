import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers
import PipePlayerCore

private extension ClosedRange where Bound == Int {
    func clamp(_ value: Int) -> Int { Swift.min(upperBound, Swift.max(lowerBound, value)) }
}

struct TransportControlsView: View {
    /// The export's suggested file name, without extension.
    var exportName: String
    @ObservedObject var engine: PlaybackEngine
    @ObservedObject private var soundSettings = SoundSettings.shared
    @ObservedObject private var metronome = MetronomeSettings.shared
    @State private var isMetronomePopoverShown = false
    @State private var pluginWindowController: PluginWindowController?
    @State private var isScrubbing = false
    @State private var scrubberValue: TimeInterval = 0
    @FocusState private var isTempoFieldFocused: Bool
    @State private var tempoDraftText: String = ""
    /// What the tempo field showed when it gained focus — a commit applies
    /// only if the user changed it.
    @State private var tempoShownAtFocus: String = ""
    @State private var exportErrorMessage: String?

    private var loopHelp: String {
        let isSet = engine.segments.count > 1
        switch engine.loopMode {
        case .off: return isSet ? "Loop: off (click to loop the set)" : "Loop: off (click to loop the tune)"
        case .tune: return isSet ? "Looping the set (click to loop just this tune)" : "Looping the tune (click to loop just the current part)"
        case .tuneInSet: return "Looping this tune — click another tune to loop that one instead (click to loop just the current part)"
        case .part: return "Looping the current part — click a part to loop that one instead, or shift-click to loop a run of parts (click to turn looping off)"
        }
    }

    @MainActor private func transportRow(isCompact: Bool) -> some View {
        HStack(spacing: isCompact ? 6 : 20) {
            Button(action: engine.stop) {
                Image(systemName: "stop.fill")
            }
            .glassButton(otherwise: .bordered)
            .accessibilityLabel("Stop")
            .help("Stop and go back to the start")

            Button(action: engine.togglePlayPause) {
                Image(systemName: engine.state == .playing ? "pause.fill" : "play.fill")
                    .font(.title2)
            }
            .glassButton(prominent: true, otherwise: .borderedProminent)
            .accessibilityLabel(engine.state == .playing ? "Pause" : "Play")
            .help("Play or pause (Space)")

            // Like Music's repeat / repeat-one: each tap moves on
            // (off → tune → part → off; a set adds "this tune" before part).
            Toggle(isOn: Binding(
                get: { engine.loopMode != .off },
                set: { _ in engine.cycleLoopMode() }
            )) {
                switch engine.loopMode {
                case .part: Image(systemName: "repeat.1")
                case .tuneInSet:
                    HStack(spacing: 2) {
                        Image(systemName: "repeat")
                        Image(systemName: "music.note").font(.caption2)
                    }
                default: Image(systemName: "repeat")
                }
            }
            .toggleStyle(.button)
            .glassToggle(isOn: engine.loopMode != .off)
            .help(loopHelp)
            // A button that steps through its settings, not an on/off one.
            .accessibilityRepresentation {
                Button("Loop", action: engine.cycleLoopMode)
                    .accessibilityValue(SpokenText.loop(
                        engine.loopMode, isSet: engine.segments.count > 1, partCount: engine.loopedParts?.count ?? 0
                    ))
                    .accessibilityHint(loopHelp)
            }

            Toggle(isOn: $engine.isDroneEnabled) {
                Image(systemName: "waveform")
            }
            .toggleStyle(.button)
            .glassToggle(isOn: engine.isDroneEnabled)
            .accessibilityLabel("Drone")
            .help("Drone — a continuous bagpipe drone underneath the melody (needs a soundfont with a drone sample, like the bundled Highland Bagpipe one)")

            // E for the note the lead-in plays. The click track is the
            // metronome, next to it.
            Toggle(isOn: $engine.isLeadInEnabled) {
                Image(systemName: "e.square")
            }
            .toggleStyle(.button)
            .glassToggle(isOn: engine.isLeadInEnabled)
            .accessibilityLabel("Lead-in")
            .help("Lead-in — E with the drones, making two beats with any pickup, before the tune or set starts. Included in exports.")

            HStack(spacing: 4) {
                Toggle(isOn: $engine.isMetronomeOn) {
                    // The bars counted in, whether or not the metronome is
                    // on. In the label, since glass covers an overlay.
                    HStack(spacing: 2) {
                        Image(systemName: "metronome")
                        if let badge = metronome.countIn.badge {
                            Text(badge).font(.caption.weight(.bold))
                        }
                    }
                }
                .toggleStyle(.button)
                .glassToggle(isOn: engine.isMetronomeOn)
                .accessibilityLabel("Metronome")
                .help(metronome.countIn.help(isMetronomeOn: engine.isMetronomeOn))

                Button { isMetronomePopoverShown.toggle() } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Metronome Options")
                .help("Metronome options: subdivision, accents, count-in and click volume")
                .popover(isPresented: $isMetronomePopoverShown, arrowEdge: .bottom) {
                    MetronomePopover(settings: metronome, meter: engine.currentMeter ?? .assumed)
                }
            }

            LevelSlider("Volume", value: $soundSettings.volume)
            .labelsHidden()
            .frame(minWidth: 70, idealWidth: isCompact ? 70 : 150, maxWidth: 150)

            Spacer(minLength: 0)

            Menu {
                ForEach(AudioExportFormat.allCases) { format in
                    Button(format.displayName) {
                        presentExportPanel(format: format)
                    }
                }
            } label: {
                // Named here: a label on the menu itself isn't passed on.
                Label("Export", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .glassMenu()
            .fixedSize()
            .help("Export this tune to an audio file, using the current instrument/volume/drone/lead-in/tempo settings")

            Toggle(isOn: $engine.isMIDIOutputEnabled) {
                if isCompact {
                    Image(systemName: "pianokeys")
                } else {
                    Label("MIDI Out", systemImage: "pianokeys")
                }
            }
            .toggleStyle(.button)
            .glassToggle(isOn: engine.isMIDIOutputEnabled)
            .accessibilityLabel("MIDI Out")
            .disabled(!engine.isMIDIOutputAvailable)
            .help(engine.isMIDIOutputAvailable
                  ? "Send this tune out the \"PipePlayer\" virtual MIDI port"
                  : "Virtual MIDI port unavailable")
        }
        // One glass surface for the row on macOS 26+.
        .glassGroup(spacing: isCompact ? 6 : 20)
    }

    var body: some View {
        VStack(spacing: 12) {
            if engine.isExporting {
                exportStatusBar
            }

            scrubber

            // In a narrow window the controls sit closer together and MIDI
            // Out is only its icon, so nothing runs off the edge.
            ViewThatFits(in: .horizontal) {
                transportRow(isCompact: false)
                transportRow(isCompact: true)
            }
            .disabled(engine.isExporting)

            Group {
            LabeledContent("Tempo") {
                HStack(spacing: 6) {
                    TextField("Tempo", text: $tempoDraftText)
                        .frame(width: 44)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.roundedBorder)
                        .focused($isTempoFieldFocused)
                        .accessibilityLabel("Tempo")
                        .onSubmit {
                            commitTempoDraft()
                            // So Space plays again, rather than typing here.
                            // Through the window: `isTempoFieldFocused = false`
                            // here leaves the cursor where it is.
                            let window = OpenTabs.shared.all.first { $0.engine === engine }?.window
                            DispatchQueue.main.async { window?.makeFirstResponder(nil) }
                        }
                    Stepper("Tempo", value: tempoBinding, in: Self.tempoRange)
                        .labelsHidden()
                    Text("BPM")
                        .foregroundStyle(.secondary)
                }
            }
            .onAppear { tempoDraftText = String(Int(engine.displayTempo.rounded())) }
            .onChange(of: engine.displayTempo) { newValue in
                guard !isTempoFieldFocused else { return }
                tempoDraftText = String(Int(newValue.rounded()))
            }
            .onChange(of: isTempoFieldFocused) { focused in
                if focused {
                    tempoShownAtFocus = tempoDraftText
                } else {
                    commitTempoDraft()
                }
            }
            .onChange(of: engine.currentSegmentIndex) { _ in
                // Crossing into the next tune of a set: show its tempo and
                // drop any untouched draft of the previous one.
                if tempoDraftText == tempoShownAtFocus || !isTempoFieldFocused {
                    tempoDraftText = String(Int(engine.displayTempo.rounded()))
                    tempoShownAtFocus = tempoDraftText
                }
            }

            LabeledContent("Instrument") {
                HStack(spacing: 6) {
                    if case .plugin = soundSettings.source {
                        // A plugin's sounds are chosen in its own window,
                        // separately for each tab.
                        Text(engine.hostedComponent?.name ?? "Loading plugin…")
                            .foregroundStyle(.secondary)
                        if engine.isLoadingAudioUnit {
                            ProgressView().controlSize(.small).accessibilityLabel("Loading plugin")
                        }
                        Button("Edit Plugin…") { showPluginWindow() }
                            .disabled(engine.hostedComponent == nil)
                    } else {
                        Picker("Instrument", selection: $engine.instrumentProgram) {
                            if !engine.customSoundFontPresets.isEmpty {
                                ForEach(engine.customSoundFontPresets, id: \.program) { preset in
                                    Text(preset.name).tag(preset.program)
                                }
                            } else {
                                ForEach(GeneralMIDI.names.indices, id: \.self) { program in
                                    Text(GeneralMIDI.names[program]).tag(program)
                                }
                            }
                        }
                        .labelsHidden()
                    }
                }
            }
            }
            .disabled(engine.isExporting)
        }
        .alert(
            "Export failed",
            isPresented: Binding(
                get: { exportErrorMessage != nil },
                set: { if !$0 { exportErrorMessage = nil } }
            )
        ) {
            Button("OK") { exportErrorMessage = nil }
        } message: {
            Text(exportErrorMessage ?? "")
        }
    }

    private func showPluginWindow() {
        engine.requestHostedInstrumentViewController { viewController in
            guard let viewController else { return }
            let controller = PluginWindowController(
                viewController: viewController,
                title: engine.hostedComponent?.name ?? "Plugin"
            )
            controller.showWindow(nil)
            controller.window?.makeKeyAndOrderFront(nil)
            pluginWindowController = controller
        }
    }

    private var exportStatusBar: some View {
        HStack(spacing: 10) {
            ProgressView(value: engine.exportProgress)
                .accessibilityLabel("Exporting")
            Text("Exporting…")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Cancel") { engine.cancelExport() }
                .font(.caption)
                .accessibilityLabel("Cancel Export")
        }
    }

    private func presentExportPanel(format: AudioExportFormat) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        panel.nameFieldStringValue = exportName + "." + format.fileExtension
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        engine.exportAudio(to: url, format: format) { result in
            if case .failure(let error) = result {
                exportErrorMessage = error.localizedDescription
            }
        }
    }

    // A densely-ornamented slow air can genuinely need a much slower feel
    // than the same BPM number gives a plainer tune of the same nominal
    // type — 40 was too high a floor to dial some of those down to.
    private static let tempoRange = 20...248

    private var tempoBinding: Binding<Int> {
        Binding(
            get: { Int(engine.displayTempo.rounded()) },
            set: { engine.displayTempo = Double(Self.tempoRange.clamp($0)) }
        )
    }

    /// The tempo field commits only when the user finishes editing (Return
    /// key or focus loss), not on every keystroke — typing directly into a
    /// `TextField(value:format:)` bound live to `engine.displayTempo` meant
    /// each intermediate digit (e.g. the "8" in "82") briefly set a real,
    /// wildly different tempo, which rebuilds the playback schedule and
    /// silences/restarts mid-note if a tune is playing. A plain `String`
    /// draft that's only parsed and applied here avoids that entirely.
    private func commitTempoDraft() {
        if let parsed = TempoDraft.valueToCommit(draft: tempoDraftText, original: tempoShownAtFocus) {
            engine.displayTempo = Double(Self.tempoRange.clamp(parsed))
        }
        tempoDraftText = String(Int(engine.displayTempo.rounded()))
        tempoShownAtFocus = tempoDraftText
    }

    /// macOS 15 steps a slider by 5% of its range, a big jump in a long
    /// set: make that 5 seconds. Any other value was asked for.
    private func spokenSeek(to time: TimeInterval) -> TimeInterval {
        let change = time - engine.currentTime
        guard abs(abs(change) - engine.duration * 0.05) < 0.01 else { return time }
        return engine.currentTime + (change > 0 ? 5 : -5)
    }

    private var scrubber: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { isScrubbing ? scrubberValue : engine.currentTime },
                    set: { scrubberValue = $0 }
                ),
                in: 0...max(engine.duration, 0.01),
                onEditingChanged: { editing in
                    isScrubbing = editing
                    // Committing on every intermediate drag value (rather
                    // than just on release) meant dozens of full stop/
                    // silence-all-notes/restart cycles per second while
                    // dragging — real audio-engine churn, not just a UI
                    // nicety. Only seek once, when the drag actually ends.
                    if !editing { engine.seek(to: scrubberValue) }
                }
            )
            // 5 seconds a step. macOS 15 ignores the action on a slider and
            // sets the value instead: spokenSeek turns that into the same.
            .accessibilityRepresentation {
                Slider(value: Binding(get: { engine.currentTime }, set: { engine.seek(to: spokenSeek(to: $0)) }),
                       in: 0...max(engine.duration, 0.01))
                    .accessibilityLabel("Time")
                    .accessibilityValue(SpokenText.time(engine.currentTime, of: engine.duration))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: engine.seek(to: engine.currentTime + 5)
                        case .decrement: engine.seek(to: engine.currentTime - 5)
                        @unknown default: break
                        }
                    }
            }
            HStack {
                Text(formatted(isScrubbing ? scrubberValue : engine.currentTime))
                Spacer()
                Text(formatted(engine.duration))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            // The slider says both.
            .accessibilityHidden(true)
        }
    }

    private func formatted(_ time: TimeInterval) -> String {
        let total = Int(time.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The tempo field's commit rule, kept off the view (main-actor under CI).
enum TempoDraft {
    /// The tempo to apply when the field loses focus or is submitted: only
    /// when the user changed what it showed, so a value left over from the
    /// previous tune in a set is never written onto the next one.
    static func valueToCommit(draft: String, original: String) -> Int? {
        guard draft != original else { return nil }
        return Int(draft)
    }
}
