#if os(iOS)
import PipePlayerCore
import SwiftUI

/// The parts of the tune at the playhead, sized by their written length and
/// filling as they play. Tap to jump; touch and hold to loop up to one. (The
/// Mac's bar shows the whole set: there isn't the width here.)
struct PartsBar: View {
    @ObservedObject var engine: PlaybackEngine

    private var tune: Int { engine.currentSegmentIndex }
    private var parts: [(position: Int, part: PlayOrder.PartTiming)] {
        engine.partTimeline.enumerated().filter { $0.element.tuneIndex == tune }.map { ($0.offset, $0.element) }
    }

    var body: some View {
        let parts = parts
        let total = max(parts.reduce(0) { $0 + $1.part.writtenBeats }, 1)
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                let width = geometry.size.width - 4 * CGFloat(max(parts.count - 1, 0))
                HStack(spacing: 4) {
                    ForEach(parts, id: \.position) { item in
                        segment(item.part, at: item.position, of: parts.count)
                            .frame(width: max(0, width * item.part.writtenBeats / total))
                    }
                }
            }
            .frame(height: 48)
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
        }
    }

    private func segment(_ part: PlayOrder.PartTiming, at position: Int, of count: Int) -> some View {
        let isCurrent = engine.currentTime >= part.start && engine.currentTime < part.end
        let isLooped = engine.loopedParts?.contains(position) == true
        let progress = part.passProgress(at: engine.currentTime).fraction
        return ZStack {
            GeometryReader { geometry in
                Rectangle().fill(isCurrent ? AnyShapeStyle(.tint.opacity(0.45)) : AnyShapeStyle(.secondary.opacity(0.3)))
                    .frame(width: geometry.size.width * progress)
            }
            HStack(spacing: 2) {
                Text("\(part.partIndex + 1)")
                if isLooped { Image(systemName: "repeat").font(.caption2) }
            }
            .font(.subheadline.weight(isCurrent ? .bold : .regular))
            .minimumScaleFactor(0.6)
            .lineLimit(1)
        }
        .background(.quaternary.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay {
            if isLooped { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 2) }
            else if isCurrent { RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 1) }
        }
        .contentShape(Rectangle())
        .onTapGesture { engine.seek(to: part.start) }
        .onLongPressGesture { engine.extendPartLoop(to: position) }
        .sensoryFeedback(.selection, trigger: isLooped)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(SpokenText.part(part.partIndex + 1, of: count, isRepeated: part.hasRepeat))
        .accessibilityValue(SpokenText.partState(isCurrent: isCurrent, isLooping: isLooped))
        .accessibilityHint("Jumps to this part")
        .accessibilityAction { engine.seek(to: part.start) }
        .accessibilityAction(named: "Loop up to here") { engine.extendPartLoop(to: position) }
    }

    private var caption: String? {
        let parts = parts
        guard let current = parts.first(where: { engine.currentTime >= $0.part.start && engine.currentTime < $0.part.end }) ?? parts.last else { return nil }
        var text = "Part \(current.part.partIndex + 1) of \(parts.count)"
        if current.part.hasRepeat {
            text += current.part.passProgress(at: engine.currentTime).pass == 0 ? " · 1st time" : " · 2nd time"
        }
        if let looped = engine.loopedParts, looped.count > 1 { text += " · looping \(looped.count) parts" }
        return text
    }
}
#endif
