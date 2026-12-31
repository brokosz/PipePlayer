#if os(iOS)
import PipePlayerCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: MobileModel
    /// What the sidebar button last chose.
    @AppStorage("sidebarHidden") private var sidebarHidden = false
    @Environment(\.scenePhase) private var scenePhase
    /// With nothing open, the library is all there is to look at.
    private var hidesLibrary: Bool { sidebarHidden && model.hasOpenItem }

    var body: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            let size = CGSize(
                width: geometry.size.width + insets.leading + insets.trailing,
                height: geometry.size.height + insets.top + insets.bottom
            )
            let fold = Fold(geometry)
            let layout = PracticeLayout.forSpace(size, fold: fold.axis, sidebarHidden: hidesLibrary)
            Group {
                if layout.canShowSidebar {
                    split(layout, sidebarWidth: fold.x.map { $0 + insets.leading } ?? min(380, size.width * 0.4))
                } else {
                    stack(layout)
                }
            }
        }
        .alert("PipePlayer", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message ?? "")
        }
        .alert("Keep your tunes in iCloud Drive?", isPresented: $model.offersICloud) {
            Button("Move to iCloud Drive") { model.moveToICloud() }
            Button("Not Now", role: .cancel) { model.declineICloud() }
        } message: {
            Text("They'll be in the PipePlayer folder on your Mac and your other devices, and changes will follow you.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.becameActive() } else { model.leftScreen() }
        }
    }

    /// Laid out by hand: `NavigationSplitView` floats its sidebar over the
    /// practice screen, or hides it, as a Duo unfolds, and won't be told
    /// otherwise.
    private func split(_ layout: PracticeLayout, sidebarWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            if layout.showsSidebar {
                NavigationStack(path: path(showsOpen: model.sidebarShowsSet && model.state.isSet) { model.sidebarShowsSet = $0 }) {
                    sidebarLibrary(nil)
                        .navigationDestination(for: LibraryPlace.self) { place in
                            switch place {
                            case .folder(let folder): sidebarLibrary(folder)
                            case .open:
                                SetTuneList(model: model, state: model.state, engine: model.state.engine)
                                    .navigationTitle(model.title)
                                    .navigationBarTitleDisplayMode(.inline)
                                    .toolbar { sidebarButton }
                            }
                        }
                }
                .frame(width: sidebarWidth)
                .overlay(alignment: .trailing) { Divider().ignoresSafeArea() }
                .transition(.move(edge: .leading))
            }
            NavigationStack {
                Group {
                    if model.hasOpenItem {
                        PracticeScreen(model: model, state: model.state, engine: model.state.engine, layout: layout)
                    } else {
                        ContentUnavailableView("No Tune Open", systemImage: "music.note", description: Text("Choose a tune or set from the library."))
                    }
                }
                .toolbar { if hidesLibrary { sidebarButton } }
            }
        }
    }

    private func sidebarLibrary(_ folder: URL?) -> some View {
        LibraryScreen(model: model, library: model.library, folder: folder)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { if model.hasOpenItem { sidebarButton } }
    }

    /// The folders gone into, then what's open, if that's showing.
    private func path(showsOpen: Bool, setShowsOpen: @escaping (Bool) -> Void) -> Binding<[LibraryPlace]> {
        Binding(
            get: { model.path.map(LibraryPlace.folder) + (showsOpen ? [.open] : []) },
            set: { places in
                model.path = places.compactMap { if case .folder(let url) = $0 { url } else { nil } }
                setShowsOpen(places.contains(.open))
            }
        )
    }

    private var sidebarButton: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                withAnimation { sidebarHidden.toggle() }
            } label: {
                Label(sidebarHidden ? "Show Library" : "Hide Library", systemImage: "sidebar.leading")
            }
        }
    }

    private func stack(_ layout: PracticeLayout) -> some View {
        NavigationStack(path: path(showsOpen: model.showsPractice && model.hasOpenItem) { model.showsPractice = $0 }) {
            stackLibrary(nil)
                .navigationDestination(for: LibraryPlace.self) { place in
                    switch place {
                    case .folder(let folder): stackLibrary(folder)
                    case .open: PracticeScreen(model: model, state: model.state, engine: model.state.engine, layout: layout)
                    }
                }
        }
    }

    private func stackLibrary(_ folder: URL?) -> some View {
        LibraryScreen(model: model, library: model.library, folder: folder)
            .safeAreaInset(edge: .bottom) {
                if model.hasOpenItem { OpenTuneBar(model: model, engine: model.state.engine) }
            }
    }
}

/// The way back to the open tune from the library.
private struct OpenTuneBar: View {
    @ObservedObject var model: MobileModel
    @ObservedObject var engine: PlaybackEngine

    var body: some View {
        HStack(spacing: 12) {
            Button { model.showsPractice = true } label: {
                HStack {
                    Image(systemName: "music.note").foregroundStyle(.tint)
                    Text(model.title).lineLimit(1)
                    Spacer()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(model.title)")
            Button { engine.togglePlayPause() } label: {
                Image(systemName: engine.state == .playing ? "pause.fill" : "play.fill")
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel(engine.state == .playing ? "Pause" : "Play")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }
}
#endif
