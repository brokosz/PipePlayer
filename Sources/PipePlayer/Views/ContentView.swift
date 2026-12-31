import SwiftUI
import UniformTypeIdentifiers
import PipePlayerCore

struct ContentView: View {
    // Owned here, per window/tab — previously a single instance shared by
    // the whole app (declared once on `PipePlayerApp`), which meant every
    // tab showed and controlled the exact same tune; a second tab wasn't an
    // independent tune at all, just another view onto the same one (most
    // visibly, they all showed whichever tune was opened *last* in their
    // window title). Each window now gets its own `AppState`/`PlaybackEngine`;
    // `PlaybackCoordinator` (see `PlaybackEngine.play()`) is what still makes
    // sure only one of them is ever audibly playing at once.
    @StateObject private var appState: AppState
    @ObservedObject private var engine: PlaybackEngine
    @State private var isTargetedForDrop = false
    /// Which zone a drag over the window is in (see `DropZone`).
    @State private var dropZone: DropZone = .open
    /// The player's part of the window.
    @State private var playerSize: CGSize = .zero
    // Per-window, saved and restored by SwiftUI alongside the window itself
    // — the same mechanism that already brings tabs back on relaunch.
    // Without it, every restored tab came back with a fresh, empty AppState.
    // A bookmark rather than a path, so a tune moved or renamed in the
    // meantime still reopens.
    @SceneStorage("PipePlayer.tuneBookmark") private var tuneBookmark: Data?
    // Tempo (0 = the file's own) and muted voice IDs, newline-joined —
    // SceneStorage only takes plain scalar types.
    @SceneStorage("PipePlayer.tempoOverride") private var savedTempo: Double = 0
    @SceneStorage("PipePlayer.mutedVoices") private var savedMutes: String = ""
    /// This tab's instrument preset; -1 until one is picked or restored.
    @SceneStorage("PipePlayer.instrumentProgram") private var savedProgram: Int = -1
    // Bookmarks of files added as harmony, as a property-list [Data].
    @SceneStorage("PipePlayer.harmonyBookmarks") private var savedHarmonies: Data = Data()
    // An untitled set's contents (JSON) — it has no file to bookmark yet.
    @SceneStorage("PipePlayer.untitledSet") private var savedUntitledSet: Data = Data()
    @Environment(\.openWindow) private var openWindow

    @ObservedObject private var library: MacLibrary

    /// The player won't go narrower.
    private static let narrowest: CGFloat = 480

    init(state: AppState? = nil, library: MacLibrary = .shared) {
        self.library = library
        let state = state ?? AppState()
        _appState = StateObject(wrappedValue: state)
        engine = state.engine
    }

    var body: some View {
        // Side by side by hand, as on the iPad: a split view keeps its own
        // idea of whether the pane is open, tab by tab.
        HStack(spacing: 0) {
            if library.isShown {
                LibraryPane(model: library, tab: appState) { openWindow(id: "main") }
                    .frame(width: library.width)
                LibraryPaneEdge(model: library, widest: library.width + playerSize.width - Self.narrowest)
            }
            player
        }
        .navigationTitle(displayTitle)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { library.show(!library.isShown) } label: {
                    Label(library.isShown ? "Hide Library" : "Show Library", systemImage: "sidebar.leading")
                }
                .help(library.isShown ? "Hide the library" : "Show the library")
            }
        }
        .background(
            WindowAccessor { appState.window = $0 }
                .onReceive(engine.$state) { PlayingTabMark.show($0 == .playing, in: appState.window) }
        )
        .onDisappear {
            // Closing the window (the red button) tears down this view
            // without quitting the app — playback should stop right along
            // with it rather than keep running with no window to control it.
            engine.stop()
            appState.flushPendingSave()
            OpenTabs.shared.unregister(appState)
            NowPlayingController.shared.unregister(engine)
        }
        .onAppear {
            // A window opened from File → Open with nothing else open is
            // here to show that file; otherwise it may be a restored tab.
            if let url = PendingTuneOpens.shared.takeNext() {
                appState.open(url: url)
            } else if PendingTuneOpens.shared.takeNewSet() {
                appState.newSet()
            } else {
                restoreTuneIfNeeded()
            }
        }
        .onChange(of: tuneBookmark) { _ in
            // SwiftUI delivers a restored tab's scene storage a beat *after*
            // `onAppear` (observed ~200ms on relaunch), so the check there
            // alone always saw nil. This is where restoration actually lands.
            restoreTuneIfNeeded()
        }
        .onChange(of: savedTempo) { _ in applySavedPlaybackSettings() }
        .onChange(of: savedMutes) { _ in applySavedPlaybackSettings() }
        // Restored scene storage arrives after onAppear, like the tune's.
        .onChange(of: savedProgram) { program in
            if program >= 0 && program != engine.instrumentProgram { engine.restoreInstrument(program: program) }
        }
        .onChange(of: engine.instrumentProgram) { program in
            if savedProgram != program { savedProgram = program }
        }
        .onChange(of: appState.currentURL) { url in
            tuneBookmark = url.flatMap { try? FilePermissions.shared.bookmark(for: $0) }
            if url == nil {
                savedTempo = 0
                savedMutes = ""
            }
        }
        .onChange(of: engine.tempo) { _ in savePlaybackSettings() }
        .onChange(of: engine.mutedVoiceIDs) { _ in savePlaybackSettings() }
        .onChange(of: appState.setList) { set in
            // Kept only while the set is untitled; once saved, the tune
            // bookmark (the set file) brings it back.
            let untitled = appState.currentURL == nil ? set : nil
            savedUntitledSet = untitled.flatMap { try? JSONEncoder().encode($0) } ?? Data()
        }
        .onChange(of: savedUntitledSet) { _ in restoreUntitledSetIfNeeded() }
        .onChange(of: appState.harmonyURLs) { urls in
            let bookmarks = urls.compactMap { try? FilePermissions.shared.bookmark(for: $0) }
            savedHarmonies = (try? PropertyListEncoder().encode(bookmarks)) ?? Data()
        }
        .focusedSceneObject(appState)
        .alert(
            "Couldn't open file",
            isPresented: Binding(
                get: { appState.errorMessage != nil },
                set: { if !$0 { appState.errorMessage = nil } }
            )
        ) {
            Button("OK") { appState.errorMessage = nil }
        } message: {
            Text(appState.errorMessage ?? "")
        }
    }

    private var player: some View {
        // Fixed pieces are pinned to their natural height (`natural()`), so
        // the stack's minimum is exactly what it needs and the window can't
        // clip them; the set list and the progress bar take any extra.
        VStack(spacing: 16) {
            header.natural()
            Divider()
            if appState.isSet {
                SetListView(appState: appState, engine: engine)
                if !engine.segments.isEmpty {
                    PartProgressView(
                        timeline: engine.partTimeline,
                        currentTime: engine.currentTime,
                        loopedParts: engine.loopedParts,
                        tuneTitles: appState.segmentTitles,
                        onSeek: { engine.seek(to: $0) },
                        onExtendLoop: { engine.extendPartLoop(to: $0) }
                    )
                    if engine.currentVoices.count > 1 {
                        voiceRow
                    }
                    TransportControlsView(exportName: appState.exportName, engine: engine).natural()
                }
            } else if appState.tune != nil {
                PartProgressView(
                    timeline: engine.partTimeline,
                    currentTime: engine.currentTime,
                    loopedParts: engine.loopedParts,
                    onSeek: { engine.seek(to: $0) },
                    onExtendLoop: { engine.extendPartLoop(to: $0) }
                )
                if engine.currentVoices.count > 1 {
                    voiceRow
                }
                TransportControlsView(exportName: appState.exportName, engine: engine).natural()
                Spacer(minLength: 0)
            } else {
                emptyState
            }
        }
        .padding()
        .frame(minWidth: Self.narrowest, minHeight: 460, maxHeight: .infinity, alignment: .top)
        .background(dropHighlightOverlay)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { playerSize = geo.size }
                .onChange(of: geo.size) { playerSize = $0 }
        })
        .onDrop(of: [.fileURL], delegate: TuneDropDelegate(
            isTargeted: $isTargetedForDrop,
            zone: $dropZone,
            // A locked set takes nothing in: a drop just opens the file.
            hasZones: canAddHarmony && !appState.isSetLocked,
            isSet: appState.isSet && !appState.isSetLocked,
            size: playerSize,
            perform: handleDrop
        ))
    }

    private var displayTitle: String {
        appState.setList?.name ?? appState.tune?.title ?? "PipePlayer"
    }

    /// In a set, the tune at the playhead.
    private var setTuneTitle: String? {
        guard appState.isSet, !engine.segments.isEmpty,
              appState.segmentTitles.indices.contains(engine.currentSegmentIndex) else { return nil }
        return appState.segmentTitles[engine.currentSegmentIndex]
    }

    /// The time signature at the playhead, after what's already on the line.
    /// Nothing when the file doesn't state one.
    @ViewBuilder private var meterLabel: some View {
        if let meter = engine.currentMeter {
            Text("·").foregroundStyle(.tertiary).accessibilityHidden(true)
            Text(meter.text)
                .fixedSize()
                .help("Time signature")
                .accessibilityLabel("Time signature \(meter.text)")
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading) {
                if appState.isSet {
                    HStack(spacing: 6) {
                        InlineEditableText(
                            name: "Set Name",
                            text: appState.setList?.name ?? "",
                            font: .title2.bold(),
                            isEditable: !appState.isSetLocked,
                            help: "Click to rename the set",
                            commit: { try appState.renameSet(to: $0) },
                            onError: { appState.errorMessage = $0 }
                        )
                        Button {
                            appState.setSetLocked(!appState.isSetLocked)
                        } label: {
                            Image(systemName: appState.isSetLocked ? "lock.fill" : "lock.open")
                                .foregroundStyle(appState.isSetLocked ? Color.primary : Color.secondary)
                        }
                        .buttonStyle(.borderless)
                        .help(appState.isSetLocked
                              ? "Locked: tunes, order, harmonies and name can't change, and tempo changes aren't saved. Click to unlock."
                              : "Lock the set against changes")
                        .accessibilityLabel(appState.isSetLocked ? "Unlock Set" : "Lock Set")
                    }
                    if let setTuneTitle {
                        HStack(spacing: 6) {
                            Text(setTuneTitle)
                            meterLabel
                        }
                        .foregroundStyle(.secondary)
                    }
                } else if let tune = appState.tune {
                    // Click any of them to change it in the tune's file.
                    InlineEditableText(
                        name: "Title",
                        text: tune.title,
                        font: .title2.bold(),
                        help: "Click to change the title in the tune's file",
                        commit: {
                            try appState.setTuneInfo(.title, to: $0)
                            library.refresh()
                        },
                        onError: { appState.errorMessage = $0 }
                    )
                    HStack(spacing: 6) {
                        InlineEditableText(
                            name: "Type",
                            text: tune.displayType ?? "",
                            placeholder: "Add type",
                            editingText: tune.typeText ?? "",
                            help: "Tune type (march, reel…) — click to change it in the tune's file",
                            commit: { try appState.setTuneInfo(.type, to: $0) },
                            onError: { appState.errorMessage = $0 }
                        )
                        meterLabel
                        Text("·").foregroundStyle(.tertiary).accessibilityHidden(true)
                        InlineEditableText(
                            name: "Composer",
                            text: tune.composer ?? "",
                            placeholder: "Add composer",
                            help: "Composer — click to change it in the tune's file",
                            commit: { try appState.setTuneInfo(.composer, to: $0) },
                            onError: { appState.errorMessage = $0 }
                        )
                        // Last, and the one to be cut off: a composer can run long.
                        .lineLimit(1)
                        .layoutPriority(-1)
                    }
                    .foregroundStyle(.secondary)
                } else {
                    Text(displayTitle)
                        .font(.title2).bold()
                }
            }
            Spacer()
            Button("Open…") {
                AppState.chooseTuneFiles().forEach(openTune)
            }
            .glassButton()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "music.note")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Open or drop an .abc, .bww, .bmw, .musicxml, or .mxl file to play it.")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }

    private var voiceRow: some View {
        VoiceMuteControlsView(
            engine: engine,
            // A locked set's harmonies can't be removed.
            isHarmony: { !appState.isSetLocked && appState.isHarmony($0) },
            onRemoveHarmony: { appState.removeHarmony(voiceID: $0) }
        )
        .natural()
    }

    /// A tune is open, or a set with a tune to attach the harmony to.
    private var canAddHarmony: Bool {
        appState.tune != nil || (appState.isSet && !engine.segments.isEmpty)
    }

    @ViewBuilder
    private var dropHighlightOverlay: some View {
        if isTargetedForDrop {
            if !canAddHarmony || appState.isSetLocked {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.accentColor, lineWidth: 3)
            } else if appState.isSet {
                HStack(spacing: 8) {
                    dropHalf("Add to Set", systemImage: "text.badge.plus", isActive: dropZone == .addToSet)
                    dropHalf("Add as Harmony", systemImage: "plus.square.on.square", isActive: dropZone == .harmony)
                }
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        dropHalf("Open", systemImage: "doc", isActive: dropZone == .open)
                        dropHalf("Add as Harmony", systemImage: "plus.square.on.square", isActive: dropZone == .harmony)
                    }
                    dropHalf("Start a Set with Both", systemImage: "text.badge.plus", isActive: dropZone == .startSet)
                }
            }
        }
    }

    private func dropHalf(_ title: String, systemImage: String, isActive: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(Color.accentColor.opacity(isActive ? 0.15 : 0.04))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(Color.accentColor.opacity(isActive ? 1 : 0.35), lineWidth: isActive ? 3 : 1.5)
            )
            .overlay(
                Label(title, systemImage: systemImage)
                    .font(.headline)
                    .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            )
    }

    private func openTune(_ url: URL) {
        TuneOpener.open(url, from: appState) { openWindow(id: "main") }
    }

    /// A bookmark that no longer resolves means the file is gone — the tab
    /// just comes back empty rather than greeting a relaunch with an error.
    /// One that resolves but fails to parse still alerts, since that's a
    /// real problem with the file, not a missing one. A stale bookmark gets
    /// refreshed automatically once `open` updates `currentURL`.
    ///
    /// If a file already landed in this tab before the restored value
    /// arrived (a Finder double-click that launches the app races the
    /// restore), the tab keeps that file and its restored tune moves to a
    /// tab of its own rather than being dropped.
    private func restoreTuneIfNeeded() {
        guard let bookmark = tuneBookmark else {
            restoreUntitledSetIfNeeded()
            return
        }
        let url = FilePermissions.shared.resolve(bookmark)
        if let current = appState.currentURL {
            guard let url, !url.isSameFile(as: current) else {
                if url == nil { tuneBookmark = try? FilePermissions.shared.bookmark(for: current) }
                return
            }
            tuneBookmark = try? FilePermissions.shared.bookmark(for: current)
            if OpenTabs.shared.tab(showing: url) == nil {
                PendingTuneOpens.shared.enqueue(url)
                openWindow(id: "main")
            }
            return
        }
        guard appState.tune == nil else { return }
        guard let url else {
            tuneBookmark = nil
            return
        }
        appState.open(url: url, addToRecents: false)
        restoreHarmonies()
        applySavedPlaybackSettings()
    }

    private func restoreUntitledSetIfNeeded() {
        guard appState.isEmptyTab, tuneBookmark == nil, !savedUntitledSet.isEmpty,
              let set = try? JSONDecoder().decode(SetList.self, from: savedUntitledSet) else { return }
        appState.restoreUntitledSet(set)
    }

    /// Re-adds the tab's harmony files; ones that no longer resolve are
    /// skipped quietly, like a missing tune.
    private func restoreHarmonies() {
        guard let bookmarks = try? PropertyListDecoder().decode([Data].self, from: savedHarmonies) else { return }
        let urls = bookmarks.compactMap { FilePermissions.shared.resolve($0) }
        if !urls.isEmpty { appState.addHarmony(urls: urls) }
    }

    private func applySavedPlaybackSettings() {
        appState.applyPlaybackSettings(
            tempoOverride: savedTempo > 0 ? savedTempo : nil,
            mutedVoiceIDs: Set(savedMutes.split(separator: "\n").map(String.init))
        )
    }

    private func savePlaybackSettings() {
        guard appState.tune != nil else { return }
        let tempo = appState.tempoOverride ?? 0
        let mutes = engine.mutedVoiceIDs.sorted().joined(separator: "\n")
        if savedTempo != tempo { savedTempo = tempo }
        if savedMutes != mutes { savedMutes = mutes }
    }

    private func handleDrop(_ providers: [NSItemProvider], zone: DropZone) -> Bool {
        let fileProviders = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !fileProviders.isEmpty else { return false }
        for provider in fileProviders {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    let isSetFile = [SetList.fileExtension, SetPackage.fileExtension].contains(url.pathExtension.lowercased())
                    switch zone {
                    case .harmony where !isSetFile:
                        appState.addHarmony(urls: [url])
                    case .startSet where !isSetFile:
                        // Several files: the first starts the set, the rest join it.
                        if appState.isSet { appState.addToSet(urls: [url]) } else { appState.makeSet(adding: [url]) }
                    case .addToSet where !isSetFile:
                        appState.addToSet(urls: [url])
                    default:
                        openTune(url)
                    }
                }
            }
        }
        return true
    }
}

/// Where a file dropped on the window goes. With a tune open: top left
/// opens it, top right adds it as harmony, the bottom starts a set with both
/// tunes. In a set: left adds it to the set, right adds it as harmony to the
/// tune at the playhead. Kept off the view so it can be tested.
enum DropZone: Equatable {
    case open, harmony, startSet, addToSet

    static func at(_ point: CGPoint, in size: CGSize, isSet: Bool) -> DropZone {
        let right = point.x > size.width / 2
        if isSet { return right ? .harmony : .addToSet }
        if point.y > size.height / 2 { return .startSet }
        return right ? .harmony : .open
    }
}

/// Tracks which zone a drag is over (`DropZone`).
private struct TuneDropDelegate: DropDelegate {
    @Binding var isTargeted: Bool
    @Binding var zone: DropZone
    /// False when there's nothing to add a harmony to: the whole window
    /// then opens the file (or adds it to an empty set).
    let hasZones: Bool
    let isSet: Bool
    let size: CGSize
    let perform: ([NSItemProvider], DropZone) -> Bool

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.fileURL]) }

    func dropEntered(info: DropInfo) {
        isTargeted = true
        update(info)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) { isTargeted = false }

    func performDrop(info: DropInfo) -> Bool {
        isTargeted = false
        update(info)
        return perform(info.itemProviders(for: [.fileURL]), zone)
    }

    private func update(_ info: DropInfo) {
        zone = hasZones ? DropZone.at(info.location, in: size, isSet: isSet) : (isSet ? .addToSet : .open)
    }
}


/// Hands back the `NSWindow` hosting a SwiftUI view — SwiftUI has no
/// public way to reach it, and `TuneOpener` needs it to bring an
/// already-open tab forward.
struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ReportingView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class ReportingView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}

private extension View {
    /// Never shorter or taller than the view's natural height. The window's
    /// minimum size is the sum of its pieces' minimums; without this some
    /// controls reported less than they draw, and a short window (or the
    /// tab bar appearing) clipped the heading and bottom controls.
    func natural() -> some View {
        fixedSize(horizontal: false, vertical: true)
    }
}


/// Header text you click to edit in place: Return or clicking away saves,
/// Escape cancels. The set name, and a single tune's title, type and
/// composer. Empty, it shows `placeholder` faintly, so there's something
/// to click.
private struct InlineEditableText: View {
    /// What it is, for VoiceOver: "Composer".
    let name: String
    let text: String
    var placeholder = ""
    var font: Font = .body
    /// What editing starts from, when it isn't what's shown (a BWW type's
    /// "Reel." shows as "Reel").
    var editingText: String?
    var isEditable = true
    var help = ""
    let commit: (String) throws -> Void
    let onError: (String) -> Void

    @State private var isEditing = false
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        if isEditing {
            TextField(placeholder, text: $draft)
                .textFieldStyle(.plain)
                .font(font)
                .focused($isFocused)
                .accessibilityLabel(name)
                .onSubmit(save)
                .onExitCommand { isEditing = false }
                .onChange(of: isFocused) { focused in
                    if !focused && isEditing { save() }
                }
                .onAppear { isFocused = true }
                .frame(minWidth: 120, alignment: .leading)
        } else if !isEditable {
            Text(text).font(font)
                .accessibilityLabel("\(name), \(text)")
        } else {
            Button {
                draft = editingText ?? text
                isEditing = true
            } label: {
                Group {
                    if text.isEmpty {
                        Text(placeholder).foregroundStyle(.tertiary)
                    } else {
                        Text(text)
                    }
                }
                .font(font)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(name)
            .accessibilityValue(text.isEmpty ? "none" : text)
            .accessibilityHint("Edits it")
        }
    }

    private func save() {
        isEditing = false
        guard draft != (editingText ?? text) else { return }
        do { try commit(draft) } catch { onError(error.localizedDescription) }
    }
}
