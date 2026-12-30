#if os(iOS)
import PipePlayerCore
import SwiftUI

/// A set's tunes, in play order: in the sidebar, on a tall iPhone's practice
/// screen, or in a sheet. Tap to jump, drag to reorder, swipe to remove.
struct SetTuneList: View {
    @ObservedObject var model: MobileModel
    @ObservedObject var state: AppState
    @ObservedObject var engine: PlaybackEngine
    @State private var isAdding = false
    @State private var harmonyFor: UUID?

    var body: some View {
        let entries = state.setList?.entries ?? []
        let locked = state.isSetLocked
        List {
            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                row(index + 1, entry)
                    .swipeActions {
                        if !locked { Button("Remove", systemImage: "minus.circle", role: .destructive) { state.removeFromSet(id: entry.id) } }
                    }
                    .contextMenu { if !locked { menu(entry) } }
            }
            // nil turns dragging off while locked.
            .onMove(perform: locked ? nil : { state.moveSetEntries(from: $0, to: $1) })
            if !locked {
                Button("Add Tunes…", systemImage: "plus") { isAdding = true }.frame(minHeight: 32)
            }
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty, locked { ContentUnavailableView("The set is locked", systemImage: "lock") }
        }
        .sheet(isPresented: $isAdding) {
            TunePicker(title: "Add Tunes", model: model) { state.addToSet(urls: $0) }
        }
        .sheet(isPresented: Binding(get: { harmonyFor != nil }, set: { if !$0 { harmonyFor = nil } })) {
            let entry = harmonyFor
            TunePicker(title: "Add Harmony", model: model) { urls in
                if let entry { state.addHarmony(urls: urls, toEntry: entry) }
            }
        }
    }

    @ViewBuilder private func menu(_ entry: SetList.Entry) -> some View {
        Button("Move Up", systemImage: "arrow.up") { state.moveSetEntry(entry.id, by: -1) }
            .disabled(!state.canMoveSetEntry(entry.id, by: -1))
        Button("Move Down", systemImage: "arrow.down") { state.moveSetEntry(entry.id, by: 1) }
            .disabled(!state.canMoveSetEntry(entry.id, by: 1))
        Button("Add Harmony…", systemImage: "plus") { harmonyFor = entry.id }
        ForEach(Array(state.harmonyNames(ofEntry: entry.id).enumerated()), id: \.offset) { index, name in
            Button("Remove \(name)", systemImage: "minus") { state.removeHarmony(at: index, fromEntry: entry.id) }
        }
        Button("Remove from Set", systemImage: "trash", role: .destructive) { state.removeFromSet(id: entry.id) }
    }

    private func jump(to id: UUID) {
        guard let segment = state.segmentIndex(ofEntry: id), engine.segmentStarts.indices.contains(segment) else { return }
        engine.seek(to: engine.segmentStarts[segment])
    }

    private func row(_ number: Int, _ entry: SetList.Entry) -> some View {
        let segment = state.segmentIndex(ofEntry: entry.id)
        let problem = state.entryProblems[entry.id]
        let isCurrent = segment != nil && segment == engine.currentSegmentIndex
        let isPlaying = isCurrent && engine.state == .playing
        let harmonies = state.harmonyNames(ofEntry: entry.id)
        let tempo = segment.flatMap { index -> Int? in
            guard engine.segments.indices.contains(index) else { return nil }
            return Int((engine.segments[index].tempo / engine.segments[index].displayTempoScaleFactor).rounded())
        }
        let title = title(of: entry, segment: segment)
        return Button { jump(to: entry.id) } label: {
            HStack(spacing: 10) {
                Text("\(number)").monospacedDigit().foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(isCurrent ? .semibold : .regular)
                    ForEach(Array(harmonies.enumerated()), id: \.offset) { Text("+ \($0.element)").font(.caption).foregroundStyle(.secondary) }
                    if let problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if isCurrent {
                    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(.tint)
                }
                if let tempo { Text("\(tempo)").monospacedDigit().foregroundStyle(.secondary) }
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(problem == nil ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(SpokenText.setRow(
            number, title: title, harmonies: harmonies, problem: problem, tempo: tempo,
            state: isCurrent ? (isPlaying ? "playing" : "current") : nil
        ))
        .accessibilityAction { jump(to: entry.id) }
        .accessibilityActions {
            if !state.isSetLocked {
                if state.canMoveSetEntry(entry.id, by: -1) { Button("Move Up") { state.moveSetEntry(entry.id, by: -1) } }
                if state.canMoveSetEntry(entry.id, by: 1) { Button("Move Down") { state.moveSetEntry(entry.id, by: 1) } }
            }
        }
    }

    private func title(of entry: SetList.Entry, segment: Int?) -> String {
        if let segment, state.segmentTitles.indices.contains(segment) { return state.segmentTitles[segment] }
        let file = entry.relativePath.map { ($0 as NSString).lastPathComponent } ?? "Tune"
        return (file as NSString).deletingPathExtension
    }
}
#endif
