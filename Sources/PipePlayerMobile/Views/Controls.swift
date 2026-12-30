#if os(iOS)
import PipePlayerCore
import SwiftUI

extension View {
    /// Liquid Glass on iOS 26 and later, bordered before.
    @ViewBuilder
    func controlButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
        #else
        if prominent { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        #endif
    }
}

struct TimeSlider: View {
    @ObservedObject var engine: PlaybackEngine
    @State private var dragged: TimeInterval?

    var body: some View {
        let time = dragged ?? engine.currentTime
        VStack(spacing: 0) {
            Slider(value: Binding(get: { time }, set: { dragged = $0 }), in: 0...max(engine.duration, 0.01)) { isEditing in
                guard !isEditing, let target = dragged else { return }
                engine.seek(to: target)
                dragged = nil
            }
            // The slider's own value is a bare number of seconds.
            .accessibilityRepresentation {
                Slider(value: Binding(get: { time }, set: { engine.seek(to: $0) }), in: 0...max(engine.duration, 0.01))
                    .accessibilityLabel("Time")
                    .accessibilityValue(SpokenText.time(time, of: engine.duration))
                    .accessibilityAdjustableAction { engine.seek(to: engine.currentTime + ($0 == .increment ? 5 : -5)) }
            }
            HStack {
                Text(Self.clock(time))
                Spacer()
                Text(Self.clock(engine.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        }
    }

    private static func clock(_ time: TimeInterval) -> String {
        let total = Int(time.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// − and + step by one, faster while held; the number takes a typed tempo.
struct TempoControl: View {
    @ObservedObject var engine: PlaybackEngine
    @State private var isTyping = false
    @State private var draft = ""

    private var tempo: Int { Int(engine.displayTempo.rounded()) }

    var body: some View {
        HStack(spacing: 16) {
            RepeatButton(name: "Slower", symbol: "minus") { step(-1) }
            Button {
                draft = "\(tempo)"
                isTyping = true
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(tempo)").font(.title.weight(.semibold).monospacedDigit())
                    Text("BPM").font(.caption).foregroundStyle(.secondary)
                }
                .frame(minWidth: 96, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tempo")
            .accessibilityValue("\(tempo) beats per minute")
            .accessibilityHint("Types a tempo")
            .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
            RepeatButton(name: "Faster", symbol: "plus") { step(1) }
        }
        .alert("Tempo", isPresented: $isTyping) {
            TextField("Beats per minute", text: $draft).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Set") { if let typed = TempoRange.parse(draft) { engine.displayTempo = Double(typed) } }
        } message: {
            Text("\(TempoRange.range.lowerBound) to \(TempoRange.range.upperBound) beats per minute")
        }
    }

    private func step(_ change: Int) {
        let new = TempoRange.clamp(tempo + change)
        if new != tempo { engine.displayTempo = Double(new) }
    }
}

private struct RepeatButton: View {
    let name: String
    let symbol: String
    let action: () -> Void
    @State private var holding: Task<Void, Never>?

    var body: some View {
        Image(systemName: symbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(.tint)
            .frame(width: 56, height: 44)
            .background(.tint.opacity(holding == nil ? 0.12 : 0.3), in: Capsule())
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in press() }.onEnded { _ in release() })
            // A gesture the system takes away never ends.
            .onDisappear(perform: release)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(name)
            .accessibilityAction(.default, action)
    }

    private func press() {
        guard holding == nil else { return }
        action()
        holding = Task { @MainActor in
            var step = 1
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(HoldRepeat.interval(afterStep: step) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                action()
                step += 1
            }
        }
    }

    private func release() {
        holding?.cancel()
        holding = nil
    }
}

struct TransportRow: View {
    @ObservedObject var engine: PlaybackEngine

    var body: some View {
        HStack(spacing: 24) {
            Button { engine.stop() } label: {
                Image(systemName: "stop.fill").font(.title3).frame(width: 44, height: 44)
            }
            .controlButton()
            .accessibilityLabel("Stop")
            .accessibilityHint("Goes back to the start")

            Button { engine.togglePlayPause() } label: {
                Image(systemName: engine.state == .playing ? "pause.fill" : "play.fill").font(.title).frame(width: 72, height: 52)
            }
            .controlButton(prominent: true)
            .accessibilityLabel(engine.state == .playing ? "Pause" : "Play")

            Button { engine.cycleLoopMode() } label: {
                VStack(spacing: 1) {
                    Image(systemName: engine.loopMode == .part && engine.loopedParts?.count == 1 ? "repeat.1" : "repeat").font(.title3)
                    if engine.loopMode != .off { Text(loopName).font(.caption2.weight(.semibold)).lineLimit(1).fixedSize() }
                }
                .frame(width: 44, height: 44)
            }
            .controlButton(prominent: engine.loopMode != .off)
            .accessibilityLabel("Loop")
            .accessibilityValue(SpokenText.loop(engine.loopMode, isSet: engine.segments.count > 1, partCount: engine.loopedParts?.count ?? 0))
            .accessibilityHint("Steps through looping everything, a tune, a part, and off")
        }
    }

    private var loopName: String {
        switch engine.loopMode {
        case .off: return ""
        case .tune: return engine.segments.count > 1 ? "Set" : "Tune"
        case .tuneInSet: return "Tune"
        case .part: return (engine.loopedParts?.count ?? 1) > 1 ? "Parts" : "Part"
        }
    }
}

/// Drone, lead-in and the metronome, with their names on.
struct ModeToggles: View {
    @ObservedObject var engine: PlaybackEngine
    @ObservedObject private var metronome = MetronomeSettings.shared
    let onMetronomeOptions: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            toggle("Drone", "waveform", isOn: engine.isDroneEnabled) { engine.isDroneEnabled.toggle() }
            toggle("Lead-in", "e.square", isOn: engine.isLeadInEnabled) { engine.isLeadInEnabled.toggle() }
            toggle("Click", "metronome", isOn: engine.isMetronomeOn, badge: metronome.countIn.badge) { engine.isMetronomeOn.toggle() }
                .onLongPressGesture(perform: onMetronomeOptions)
                .accessibilityAction(named: "Metronome Options", onMetronomeOptions)
        }
    }

    private func toggle(_ name: String, _ symbol: String, isOn: Bool, badge: String? = nil, action: @escaping () -> Void) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                Image(systemName: symbol)
                if let badge { Text(badge).font(.caption.bold()) }
            }
            Text(name).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(isOn ? AnyShapeStyle(.background) : AnyShapeStyle(.primary))
        .frame(maxWidth: .infinity, minHeight: 50)
        .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.6)), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel(name == "Click" ? "Metronome" : name)
        .accessibilityValue((isOn ? "on" : "off") + (badge.map { ", \($0) bar count-in" } ?? ""))
        .accessibilityAction(.default, action)
    }
}

/// Which voices of the tune are heard.
struct VoiceMutes: View {
    @ObservedObject var state: AppState
    @ObservedObject var engine: PlaybackEngine

    private struct Row: Equatable, Sendable, Identifiable {
        let id: String, name: String
        let isMuted: Bool, isRemovable: Bool
    }

    var body: some View {
        let rows = engine.currentVoices.map { voice in
            Row(id: voice.id, name: voice.name, isMuted: engine.mutedVoiceIDs.contains(voice.id),
                isRemovable: state.isHarmony(voice.id) && !state.isSetLocked)
        }
        Steady(rows) { list($0) }
    }

    private func list(_ rows: [Row]) -> some View {
        VStack(spacing: 4) {
            ForEach(rows) { voice in
                Toggle(voice.name, isOn: Binding(
                    get: { !voice.isMuted },
                    set: { engine.setVoiceMuted(id: voice.id, muted: !$0) }
                ))
                .frame(minHeight: 44)
                .contextMenu {
                    if voice.isRemovable {
                        Button("Remove Harmony", systemImage: "trash", role: .destructive) { state.removeHarmony(voiceID: voice.id) }
                    }
                }
            }
        }
    }
}

struct LevelRow: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading) {
            Text(title).accessibilityHidden(true)
            Slider(value: $value, in: 0...1, step: 0.1) { Text(title) }
                .accessibilityLabel(title)
                .accessibilityValue("\(Int((value * 100).rounded()))%")
        }
    }
}
#endif
