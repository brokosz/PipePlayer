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

    private struct Row: Equatable, Sendable, Identifiable {
        let id: UUID
        let number: Int
        let title: String
        let harmonies: [String]
        let problem: String?
        let tempo: Int?
        let isCurrent: Bool, isPlaying: Bool, canMoveUp: Bool, canMoveDown: Bool
    }

    private struct Contents: Equatable, Sendable {
        let rows: [Row]
        let isLocked: Bool
    }

    var body: some View {
        Steady(Contents(rows: rows, isLocked: state.isSetLocked)) { contents in
            let locked = contents.isLocked
            List {
                ForEach(contents.rows) { row in
                    view(of: row, locked: locked)
                        .swipeActions {
                            if !locked { Button("Remove", systemImage: "minus.circle", role: .destructive) { state.removeFromSet(id: row.id) } }
                        }
                        .contextMenu { if !locked { menu(row) } }
                }
                // nil turns dragging off while locked.
                .onMove(perform: locked ? nil : { state.moveSetEntries(from: $0, to: $1) })
                if !locked {
                    Button("Add Tunes…", systemImage: "plus") { isAdding = true }.frame(minHeight: 32)
                }
            }
            .listStyle(.plain)
            .overlay {
                if contents.rows.isEmpty, locked { ContentUnavailableView("The set is locked", systemImage: "lock") }
            }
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

    @ViewBuilder private func menu(_ row: Row) -> some View {
        Button("Move Up", systemImage: "arrow.up") { state.moveSetEntry(row.id, by: -1) }.disabled(!row.canMoveUp)
        Button("Move Down", systemImage: "arrow.down") { state.moveSetEntry(row.id, by: 1) }.disabled(!row.canMoveDown)
        Button("Add Harmony…", systemImage: "plus") { harmonyFor = row.id }
        ForEach(Array(row.harmonies.enumerated()), id: \.offset) { index, name in
            Button("Remove \(name)", systemImage: "minus") { state.removeHarmony(at: index, fromEntry: row.id) }
        }
        Button("Remove from Set", systemImage: "trash", role: .destructive) { state.removeFromSet(id: row.id) }
    }

    private func jump(to id: UUID) {
        guard let segment = state.segmentIndex(ofEntry: id), engine.segmentStarts.indices.contains(segment) else { return }
        engine.seek(to: engine.segmentStarts[segment])
    }

    private var rows: [Row] {
        (state.setList?.entries ?? []).enumerated().map { index, entry in
            let segment = state.segmentIndex(ofEntry: entry.id)
            let isCurrent = segment != nil && segment == engine.currentSegmentIndex
            return Row(
                id: entry.id, number: index + 1, title: title(of: entry, segment: segment),
                harmonies: state.harmonyNames(ofEntry: entry.id), problem: state.entryProblems[entry.id],
                tempo: segment.flatMap { index -> Int? in
                    guard engine.segments.indices.contains(index) else { return nil }
                    return Int((engine.segments[index].tempo / engine.segments[index].displayTempoScaleFactor).rounded())
                },
                isCurrent: isCurrent, isPlaying: isCurrent && engine.state == .playing,
                canMoveUp: state.canMoveSetEntry(entry.id, by: -1), canMoveDown: state.canMoveSetEntry(entry.id, by: 1)
            )
        }
    }

    private func view(of row: Row, locked: Bool) -> some View {
        Button { jump(to: row.id) } label: {
            HStack(spacing: 10) {
                Text("\(row.number)").monospacedDigit().foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title).fontWeight(row.isCurrent ? .semibold : .regular)
                    ForEach(Array(row.harmonies.enumerated()), id: \.offset) { Text("+ \($0.element)").font(.caption).foregroundStyle(.secondary) }
                    if let problem = row.problem { Text(problem).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if row.isCurrent {
                    Image(systemName: row.isPlaying ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(.tint)
                }
                if let tempo = row.tempo { Text("\(tempo)").monospacedDigit().foregroundStyle(.secondary) }
            }
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(row.problem == nil ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(SpokenText.setRow(
            row.number, title: row.title, harmonies: row.harmonies, problem: row.problem, tempo: row.tempo,
            state: row.isCurrent ? (row.isPlaying ? "playing" : "current") : nil
        ))
        .accessibilityAction { jump(to: row.id) }
        .accessibilityActions {
            if !locked {
                if row.canMoveUp { Button("Move Up") { state.moveSetEntry(row.id, by: -1) } }
                if row.canMoveDown { Button("Move Down") { state.moveSetEntry(row.id, by: 1) } }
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
