import PipePlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// The library, down the left of the player: one folder at a time, as on the
/// iPad. Every tab has one, all showing the same thing.
struct LibraryPane: View {
    @ObservedObject var model: MacLibrary
    /// Where what's chosen opens.
    let tab: AppState
    let newTab: () -> Void
    @State private var message: String?

    var body: some View {
        Group {
            switch model.status {
            case .looking: ProgressView("Looking for your library…").frame(maxWidth: .infinity, maxHeight: .infinity)
            case .iCloudOff: iCloudOff
            case .ready(let library): LibraryBrowser(model: model, library: library, tab: tab, newTab: newTab)
            }
        }
        .background(SidebarBackground().ignoresSafeArea())
        .onAppear { model.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // iCloud Drive may have been turned on since.
            model.start()
            model.refresh()
        }
        // Every tab hears of a problem; only the one in front says so.
        .onReceive(model.$message) { _ in DispatchQueue.main.async(execute: takeMessage) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { _ in takeMessage() }
        .alert("Library", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") {}
        } message: {
            Text(message ?? "")
        }
    }

    private func takeMessage() {
        guard let told = model.message, tab.window?.isMainWindow == true else { return }
        message = told
        model.message = nil
    }

    private var iCloudOff: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "icloud.slash").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
                Text("iCloud Drive Is Off").font(.headline)
                Text(MacLibrary.iCloudOffAdvice).foregroundStyle(.secondary)
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings") { NSWorkspace.shared.open(url) }
                }
                Button("Try Again") { model.start() }
            }
            .multilineTextAlignment(.center)
            .padding()
        }
    }

    // MARK: - The window around it

    /// The window with the pane shown or hidden. It grows to the left, so the
    /// player stays where it is, as far as the screen allows.
    static func frame(_ window: CGRect, showing: Bool, paneWidth: CGFloat, screen: CGRect) -> CGRect {
        var frame = window
        frame.size.width = showing ? min(max(screen.width, window.width), window.width + paneWidth) : window.width - paneWidth
        frame.origin.x = window.maxX - frame.width
        if showing, window.minX >= screen.minX { frame.origin.x = max(frame.origin.x, screen.minX) }
        return frame
    }
}

/// The sidebar look, behind the heading and search as well as the list.
private struct SidebarBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

extension MacLibrary {
    /// Opens or closes the pane in every tab, and makes room for it.
    func show(_ shows: Bool) {
        guard shows != isShown else { return }
        var windows: [NSWindow] = []
        for tab in OpenTabs.shared.all {
            // Tabs share a frame, but it's the one in front that sets it.
            guard let own = tab.window else { continue }
            let window = own.tabGroup?.selectedWindow ?? own
            if !window.styleMask.contains(.fullScreen), !windows.contains(window) { windows.append(window) }
        }
        let paneWidth = width
        let resize: @MainActor @Sendable () -> Void = {
            for window in windows {
                guard let screen = window.screen?.visibleFrame else { continue }
                window.setFrame(LibraryPane.frame(window.frame, showing: shows, paneWidth: paneWidth, screen: screen), display: true)
            }
        }
        if shows {
            resize()
            isShown = true
        } else {
            isShown = false
            // Once the pane is gone: until then the window can't be narrower.
            DispatchQueue.main.async(execute: resize)
        }
    }
}

/// The pane's right edge, which drags to make it wider.
struct LibraryPaneEdge: View {
    @ObservedObject var model: MacLibrary
    /// As wide as the player can spare.
    let widest: CGFloat
    @State private var start: (width: CGFloat, widest: CGFloat)?

    var body: some View {
        Divider()
            .ignoresSafeArea()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(Rectangle())
                    .onHover { $0 ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let from = start ?? (model.width, widest)
                            start = from
                            model.width = min(max(from.width + drag.translation.width, MacLibrary.widths.lowerBound), max(from.width, min(from.widest, MacLibrary.widths.upperBound)))
                        }
                        .onEnded { _ in start = nil })
                    .accessibilityHidden(true)
            }
            .zIndex(1)
    }
}

private struct LibraryBrowser: View {
    @ObservedObject var model: MacLibrary
    @ObservedObject var library: Library
    let tab: AppState
    let newTab: () -> Void
    @State private var naming: Naming?
    @State private var deleting: [MacLibrary.Row] = []

    var body: some View {
        VStack(spacing: 8) {
            header.padding(.horizontal, 12)
            searchField.padding(.horizontal, 12)
            LibraryList(model: model, library: library, actions: actions)
        }
        .padding(.top, 12)
        .sheet(item: $naming) { naming in
            switch naming {
            case .newFolder:
                NameSheet(title: "New Folder", name: "", action: "Create") {
                    if let folder = model.currentFolder { _ = model.createFolder(named: $0, in: folder) }
                }
            case .rename(let row):
                NameSheet(title: "Rename “\(row.name)”", name: row.name, action: "Rename") { model.rename(row.url, to: $0) }
            }
        }
        .alert(deleteQuestion, isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }), presenting: deleting) { rows in
            Button("Delete", role: .destructive) { model.delete(rows.map(\.url)) }
            Button("Cancel", role: .cancel) {}
        } message: { rows in
            Text(SpokenText.deleteWarning(
                itemCount: rows.count == 1 && !rows[0].isFolder ? nil : rows.reduce(0) { $0 + ($1.isFolder ? $1.itemCount : 1) },
                otherFileCount: rows.reduce(0) { $0 + ($1.isFolder ? library.otherFileCount(in: $1.url) : 0) },
                isInICloud: true, toTrash: true
            ))
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let path = model.folderPath, let parent = model.parentFolder {
                let name = parent.path == library.root.path ? "Library" : parent.lastPathComponent
                Button { model.goBack() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").foregroundStyle(.tint)
                        Text((path as NSString).lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Back to \(name). Drop things here to move them there.")
                .accessibilityLabel("Back to \(name)")
                .modifier(FolderDrop(folder: parent, actions: actions))
            } else {
                Text("Library").font(.headline).accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            if model.isAdding { ProgressView().controlSize(.small).accessibilityLabel("Adding files") }
            Menu {
                Button("Add Files or Folders…") { chooseFiles() }
                Button("New Set") { if let set = model.newSet() { model.open(set, in: tab, newTab: newTab) } }
                Button("New Folder…") { actions.nameFolder() }
            } label: {
                Label("Add to the library", systemImage: "plus").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add tunes, a set or a folder")
        }
        .frame(minHeight: 22)
    }

    private var searchField: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search", text: $model.search)
                .textFieldStyle(.plain)
                .accessibilityLabel("Search the library")
                .onExitCommand { model.search = "" }
            if !model.search.isEmpty {
                Button { model.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
    }

    private var deleteQuestion: String {
        guard deleting.count == 1, let row = deleting.first else { return "Delete \(deleting.count) things?" }
        return SpokenText.deleteQuestion(row.name, itemCount: row.isFolder ? row.itemCount : nil)
    }

    private var actions: LibraryActions {
        LibraryActions(
            model: model, library: library, tab: tab, newTab: newTab,
            rename: { naming = .rename($0) },
            delete: { deleting = $0 },
            nameFolder: { naming = .newFolder }
        )
    }

    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Library.fileExtensions.sorted().compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "They're copied into the library. The originals stay where they are."
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let folder = model.currentFolder else { return }
        let urls = panel.urls
        Task { await model.add(urls, to: folder) }
    }
}

private enum Naming: Identifiable {
    case newFolder, rename(MacLibrary.Row)

    var id: String {
        switch self {
        case .newFolder: return ""
        case .rename(let row): return row.id
        }
    }
}

/// Asks for a name. An alert would do, but with Keyboard Navigation on it
/// starts on Cancel, not in the field.
private struct NameSheet: View {
    let title: String
    @State var name: String
    let action: String
    let onDone: (String) -> Void
    @State private var isDone = false
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline).lineLimit(2)
            TextField("Name", text: $name).focused($isFocused).onSubmit(finish)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action, action: finish).keyboardShortcut(.defaultAction).disabled(isBlank)
            }
        }
        .padding(20)
        .frame(width: 320)
        .onAppear { isFocused = true }
    }

    private var isBlank: Bool { name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Once: Return may both submit the field and press the button.
    private func finish() {
        guard !isBlank, !isDone else { return }
        isDone = true
        dismiss()
        onDone(name)
    }
}

/// What can be done to what's listed.
@MainActor
struct LibraryActions {
    let model: MacLibrary
    let library: Library
    let tab: AppState
    let newTab: () -> Void
    let rename: (MacLibrary.Row) -> Void
    let delete: ([MacLibrary.Row]) -> Void
    let nameFolder: () -> Void

    /// Goes into a folder. Of several tunes, the first opens here and the
    /// rest in tabs of their own.
    func open(_ rows: [MacLibrary.Row], inNewTabs: Bool = false) {
        if let folder = rows.first(where: \.isFolder) {
            model.enter(folder.url)
            return
        }
        let ready = rows.filter(\.isDownloaded)
        if let waiting = rows.first(where: { !$0.isDownloaded }) { model.message = "“\(waiting.name)” is still coming from iCloud." }
        for (index, row) in ready.enumerated() {
            if index == 0, !inNewTabs { model.open(row.url, in: tab, newTab: newTab) } else { TuneOpener.open(row.url, from: nil, newTab: newTab) }
        }
    }

    @ViewBuilder func menu(_ rows: [MacLibrary.Row]) -> some View {
        if rows.isEmpty {
            Button("New Folder…", action: nameFolder)
        } else {
            Button("Open") { open(rows) }
            if !rows.contains(where: \.isFolder) { Button("Open in New Tab") { open(rows, inNewTabs: true) } }
            Divider()
            if rows.count == 1 { Button("Rename…") { rename(rows[0]) } }
            Menu("Move To") {
                moveButton(rows, "Library", library.root, depth: 0)
                ForEach(library.folderTree, id: \.folder.id) { moveButton(rows, $0.folder.name, $0.folder.url, depth: $0.depth + 1) }
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(rows.map { LibraryFolder.onDisk($0.url) }) }
            Divider()
            Button("Delete…", role: .destructive) { delete(rows) }
        }
    }

    private func moveButton(_ rows: [MacLibrary.Row], _ name: String, _ folder: URL, depth: Int) -> some View {
        Button(String(repeating: "    ", count: depth) + name) { model.move(rows.map(\.url), to: folder) }
            .disabled(rows.allSatisfy { $0.url.deletingLastPathComponent().path == folder.path }
                || rows.contains { LibraryFolder.isInside(folder, $0.url) })
    }

    /// What's dropped on `folder`, or on the list, when it's nil.
    func drop(_ providers: [NSItemProvider], on folder: URL?) -> Bool {
        let files = providers.filter { $0.canLoadObject(ofClass: URL.self) }
        guard !files.isEmpty else { return false }
        let found = DroppedURLs(), group = DispatchGroup()
        for (index, file) in files.enumerated() {
            group.enter()
            _ = file.loadObject(ofClass: URL.self) { url, _ in
                if let url { found.add(url, at: index) }
                group.leave()
            }
        }
        let model = model
        group.notify(queue: .main) {
            Task { @MainActor in await model.take(found.inOrder, into: folder) }
        }
        return true
    }
}

/// Filled in from whichever threads the files arrive on.
private final class DroppedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [Int: URL] = [:]

    func add(_ url: URL, at index: Int) { lock.withLock { urls[index] = url } }
    var inOrder: [URL] { lock.withLock { urls.sorted { $0.key < $1.key }.map(\.value) } }
}
