import SwiftUI
import PipePlayerCore

/// A set's tunes, in play order — shown only in a tab holding a set.
/// Selecting a row jumps to that tune; rows drag to reorder; + adds tunes;
/// −, Delete or the context menu removes one.
struct SetListView: View {
    @ObservedObject var appState: AppState
    @ObservedObject var engine: PlaybackEngine
    @State private var selection: UUID?

    var body: some View {
        let entries = appState.setList?.entries ?? []
        let locked = appState.isSetLocked
        VStack(alignment: .leading, spacing: 0) {
            List(selection: $selection) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { number, entry in
                    row(number: number + 1, entry: entry)
                        .tag(entry.id)
                        .contextMenu {
                            if !locked {
                                Button("Move Up") { appState.moveSetEntry(entry.id, by: -1) }
                                    .disabled(!appState.canMoveSetEntry(entry.id, by: -1))
                                Button("Move Down") { appState.moveSetEntry(entry.id, by: 1) }
                                    .disabled(!appState.canMoveSetEntry(entry.id, by: 1))
                                Divider()
                                Button("Remove from Set") { remove(entry.id) }
                                Divider()
                                Button("Add Harmony…") {
                                    appState.addHarmony(urls: AppState.chooseSetTuneFiles(), toEntry: entry.id)
                                }
                                let names = appState.harmonyNames(ofEntry: entry.id)
                                if !names.isEmpty {
                                    Divider()
                                    ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                                        Button("Remove \(name)") {
                                            appState.removeHarmony(at: index, fromEntry: entry.id)
                                        }
                                    }
                                }
                            }
                        }
                }
                // nil turns dragging off while locked.
                .onMove(perform: locked ? nil : { appState.moveSetEntries(from: $0, to: $1) })
            }
            .listStyle(.bordered(alternatesRowBackgrounds: true))
            .accessibilityLabel("Tunes")
            // Selecting a row jumps to that tune. No tap gesture on the rows:
            // on macOS one stops the List from selecting, which killed the
            // highlight, − and Delete.
            .onChange(of: selection) { id in
                if let id { jump(to: id) }
            }
            .onDeleteCommand { if let selection, !locked { remove(selection) } }
            // At least a few rows; grows with the window.
            .frame(minHeight: min(max(CGFloat(entries.count), 2) * 24 + 8, 128), maxHeight: .infinity)
            .overlay {
                if entries.isEmpty {
                    Text(locked ? "The set is locked" : "Add tunes with + or drop them here")
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 0) {
                Button {
                    appState.addToSet(urls: AppState.chooseSetTuneFiles())
                } label: {
                    Image(systemName: "plus").frame(width: 24, height: 20)
                }
                .disabled(locked)
                .help("Add tunes to the set")
                .accessibilityLabel("Add Tunes")
                Divider().frame(height: 16)
                Button {
                    if let selection { remove(selection) }
                } label: {
                    Image(systemName: "minus").frame(width: 24, height: 20)
                }
                .disabled(selection == nil || locked)
                .help("Remove the selected tune")
                .accessibilityLabel("Remove Tune")
                Spacer()
                if !appState.blockedFiles.isEmpty {
                    Button("Allow Access…") { appState.allowAccess() }
                        .help("Choose the folder these tunes are in, so PipePlayer can open them")
                }
            }
            .glassButton(otherwise: .borderless)
            .padding(.top, 4)
        }
    }

    private func remove(_ id: UUID) {
        if selection == id { selection = nil }
        appState.removeFromSet(id: id)
    }

    private func jump(to id: UUID) {
        guard let segment = appState.segmentIndex(ofEntry: id),
              engine.segmentStarts.indices.contains(segment) else { return }
        engine.seek(to: engine.segmentStarts[segment])
    }

    private func row(number: Int, entry: SetList.Entry) -> some View {
        let segment = appState.segmentIndex(ofEntry: entry.id)
        let problem = appState.entryProblems[entry.id]
        let isPlaying = segment != nil && segment == engine.currentSegmentIndex && !engine.segments.isEmpty
        let tempo = segment.flatMap { index -> Int? in
            guard engine.segments.indices.contains(index) else { return nil }
            let tune = engine.segments[index]
            return Int((tune.tempo / tune.displayTempoScaleFactor).rounded())
        }
        return HStack(spacing: 8) {
            Text("\(number)")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .trailing)
            Image(systemName: "speaker.wave.2.fill")
                .foregroundStyle(Color.accentColor)
                .opacity(isPlaying && engine.state == .playing ? 1 : 0)
            VStack(alignment: .leading, spacing: 0) {
                Text(title(of: entry, segment: segment))
                    .fontWeight(isPlaying ? .semibold : .regular)
                ForEach(appState.harmonyNames(ofEntry: entry.id), id: \.self) { name in
                    Text("+ \(name)").font(.caption).foregroundStyle(.secondary)
                }
                if let problem {
                    Text(problem).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let tempo {
                Text("\(tempo)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(problem == nil ? 1 : 0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(SpokenText.setRow(
            number, title: title(of: entry, segment: segment),
            harmonies: appState.harmonyNames(ofEntry: entry.id), problem: problem, tempo: tempo,
            // Not a value: a plain row's isn't passed on.
            state: isPlaying ? (engine.state == .playing ? "playing" : "current") : nil
        ))
        .accessibilityAction(named: "Move Up") { appState.moveSetEntry(entry.id, by: -1) }
        .accessibilityAction(named: "Move Down") { appState.moveSetEntry(entry.id, by: 1) }
    }

    private func title(of entry: SetList.Entry, segment: Int?) -> String {
        if let segment, appState.segmentTitles.indices.contains(segment) {
            return appState.segmentTitles[segment]
        }
        let file = entry.relativePath.map { ($0 as NSString).lastPathComponent } ?? "Tune"
        return (file as NSString).deletingPathExtension
    }
}
