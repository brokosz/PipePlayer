import AppKit
import SwiftUI
import PipePlayerCore

/// A segmented playback-progress view: one segment per part as the file
/// writes it, sized by that part's written length (both endings included)
/// and filling once per pass as it plays, with the current part highlighted.
///
/// All timing comes from `PlayOrder.timeline` — the same play order
/// `MIDIEventBuilder` schedules audio from — so repeats and first/second
/// endings land exactly where they're heard. An earlier version did its
/// own arithmetic, counted every measure on every pass (endings included),
/// and drifted further from the audio after each part with endings.
struct PartProgressView: View {
    @Environment(\.colorScheme) private var colorScheme
    /// Every part in play order, timed as heard (`PlaybackEngine.partTimeline`).
    let timeline: [PlayOrder.PartTiming]
    let currentTime: TimeInterval
    /// Positions in `timeline` of the parts being looped, in part loop mode.
    var loopedParts: ClosedRange<Int>? = nil
    /// A set's tune titles, in order; empty for a single tune.
    var tuneTitles: [String] = []
    /// Called with a part's start time when the user clicks its segment —
    /// lets the transport seek straight to the beginning of that part.
    var onSeek: (TimeInterval) -> Void = { _ in }
    /// Called with a part's position when the user shift-clicks it — loops
    /// every part from the looping one to that one.
    var onExtendLoop: (Int) -> Void = { _ in }

    var body: some View {
        let totalBeats = timeline.reduce(0) { $0 + $1.writtenBeats }
        let spacing: CGFloat = 3
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                let available = max(0, geo.size.width - spacing * CGFloat(max(timeline.count - 1, 0)))
                let width: (PlayOrder.PartTiming) -> CGFloat = { part in
                    available * (totalBeats > 0 ? part.writtenBeats / totalBeats : 1.0 / Double(max(timeline.count, 1)))
                }
                VStack(alignment: .leading, spacing: 4) {
                    if !tuneTitles.isEmpty {
                        tuneTitleRow(width: width, spacing: spacing)
                    }
                    HStack(spacing: spacing) {
                        ForEach(Array(timeline.enumerated()), id: \.offset) { position, part in
                            segment(for: part, at: position, width: width(part))
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            // Taller with the window, up to a point.
            .frame(minHeight: tuneTitles.isEmpty ? 32 : 52, maxHeight: tuneTitles.isEmpty ? 72 : 92)

            HStack(spacing: 4) {
                if let active = activePosition, loopedParts?.contains(active) == true {
                    Image(systemName: "repeat")
                }
                Text(currentPartDescription)
                if let loopDescription {
                    Text("· " + loopDescription)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isStaticText)
            .accessibilityLabel([currentPartDescription, loopDescription].compactMap { $0 }
                .joined(separator: ", ").replacingOccurrences(of: " ·", with: ","))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    /// Position in `timeline` of the part at the playhead.
    private var activePosition: Int? {
        guard !timeline.isEmpty else { return nil }
        return timeline.firstIndex { currentTime >= $0.start && currentTime < $0.end } ?? timeline.count - 1
    }

    private var activeTuneIndex: Int? {
        activePosition.map { timeline[$0].tuneIndex }
    }

    /// One title per tune, spanning that tune's part segments.
    private func tuneTitleRow(width: @escaping (PlayOrder.PartTiming) -> CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(Array(tuneTitles.enumerated()), id: \.offset) { tuneIndex, title in
                let parts = timeline.filter { $0.tuneIndex == tuneIndex }
                let span = parts.reduce(0) { $0 + width($1) } + spacing * CGFloat(max(parts.count - 1, 0))
                if !parts.isEmpty {
                    Button { onSeek(parts[0].start) } label: {
                        Text(title)
                            .font(.caption.weight(tuneIndex == activeTuneIndex ? .semibold : .regular))
                            .foregroundStyle(tuneIndex == activeTuneIndex ? Color.accentColor : Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(width: max(0, span), alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Jump to \(title)")
                    .accessibilityValue(tuneIndex == activeTuneIndex ? "current" : "")
                }
            }
        }
        .frame(height: 16)
    }

    /// Small text on the accent color. Dark mode's accent is too light for
    /// white (3.4:1 on the app's green).
    private var onAccent: Color { colorScheme == .dark ? .black : .white }

    private func segment(for part: PlayOrder.PartTiming, at position: Int, width: CGFloat) -> some View {
        let isActive = currentTime >= part.start && currentTime < part.end
        // A repeated part fills, resets, and fills again — once per pass —
        // each pass measured against its own length, since a first and
        // second ending needn't be the same length.
        let progress = part.passProgress(at: currentTime).fraction
        let isLooped = loopedParts?.contains(position) == true
        // One repeat sign for the run, on its first part.
        let showsLoopIcon = isLooped && position == loopedParts?.lowerBound

        let help = isLooped
            ? "Part \(part.partIndex + 1) is looping — shift-click another part to loop up to it"
            : "Jump to Part \(part.partIndex + 1) — shift-click to loop up to here"

        return Button {
            if NSEvent.modifierFlags.contains(.shift) {
                onExtendLoop(position)
            } else {
                onSeek(part.start)
            }
        } label: {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.secondary.opacity(0.15))
                GeometryReader { inner in
                    RoundedRectangle(cornerRadius: 5)
                        .fill(isActive ? Color.accentColor : Color.secondary.opacity(0.45))
                        .frame(width: inner.size.width * progress)
                }
                // `onAccent` only once the fill has reached the label — before
                // that it sits on the empty track.
                HStack(spacing: 3) {
                    Text("\(part.partIndex + 1)")
                    if showsLoopIcon {
                        Image(systemName: "repeat")
                    }
                }
                .font(.caption2.bold())
                .foregroundStyle(isActive && progress * width > (showsLoopIcon ? 36 : 24) ? onAccent : isActive ? Color.primary : Color.secondary)
                .padding(.leading, 6)
                if isLooped {
                    RoundedRectangle(cornerRadius: 5)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .frame(width: max(0, width))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(SpokenText.part(
            part.partIndex + 1,
            of: timeline.filter { $0.tuneIndex == part.tuneIndex }.count,
            isRepeated: part.hasRepeat,
            tune: tuneTitles.indices.contains(part.tuneIndex) ? tuneTitles[part.tuneIndex] : nil
        ))
        .accessibilityValue(SpokenText.partState(isCurrent: position == activePosition, isLooping: isLooped))
        .accessibilityHint("Jumps to this part")
        .accessibilityAction(named: "Loop up to here") { onExtendLoop(position) }
    }

    /// "Looping Parts 2–4" for a run of parts; nil for one part or none.
    private var loopDescription: String? {
        guard let parts = loopedParts, parts.count > 1,
              timeline.indices.contains(parts.lowerBound), timeline.indices.contains(parts.upperBound) else { return nil }
        let first = timeline[parts.lowerBound], last = timeline[parts.upperBound]
        if first.tuneIndex == last.tuneIndex {
            return "Looping Parts \(first.partIndex + 1)–\(last.partIndex + 1)"
        }
        return "Looping Tune \(first.tuneIndex + 1) Part \(first.partIndex + 1) – Tune \(last.tuneIndex + 1) Part \(last.partIndex + 1)"
    }

    private var currentPartDescription: String {
        guard let position = activePosition else { return "" }
        let active = timeline[position]
        let partCount = timeline.filter { $0.tuneIndex == active.tuneIndex }.count
        var description = "Part \(active.partIndex + 1) of \(partCount)"
        if active.hasRepeat {
            let pass = active.passProgress(at: currentTime).pass
            description += pass == 0 ? " (repeat, 1st time)" : " (repeat, 2nd time)"
        }
        if !tuneTitles.isEmpty {
            description = "Tune \(active.tuneIndex + 1) of \(tuneTitles.count) · " + description
        }
        return description
    }
}
