import PipePlayerCore
import SwiftUI
import UniformTypeIdentifiers

/// File → Library: folders on the left, what's in them on the right.
struct LibraryWindow: View {
    static let id = "library"
    @ObservedObject var model: MacLibrary

    var body: some View {
        Group {
            switch model.status {
            case .looking: ProgressView("Looking for your library…")
            case .iCloudOff: iCloudOff
            case .ready(let library): LibraryBrowser(model: model, library: library)
            }
        }
        .frame(minWidth: 520, minHeight: 320)
        .background(WindowAccessor {
            // Else Prefer Tabs makes this a tab beside the tunes.
            $0?.tabbingMode = .disallowed
        })
        .onAppear { model.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // iCloud Drive may have been turned on since.
            model.start()
            model.refresh()
        }
        .alert("Library", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.message ?? "")
        }
    }

    private var iCloudOff: some View {
        VStack(spacing: 12) {
            Image(systemName: "icloud.slash").font(.largeTitle).foregroundStyle(.secondary).accessibilityHidden(true)
            Text("iCloud Drive Is Off").font(.title2)
            Text(MacLibrary.iCloudOffAdvice)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 380)
            HStack {
                Button("Open System Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings") { NSWorkspace.shared.open(url) }
                }
                Button("Try Again") { model.start() }
            }
        }
        .padding()
    }
}

private struct LibraryBrowser: View {
    @ObservedObject var model: MacLibrary
    @ObservedObject var library: Library
    @State private var naming: Naming?
    @State private var deleting: [MacLibrary.Row] = []

    var body: some View {
        NavigationSplitView {
            LibrarySidebar(model: model, library: library, actions: actions)
                .navigationSplitViewColumnWidth(min: 150, ideal: 190, max: 320)
        } detail: {
            LibraryList(model: model, library: library, actions: actions)
        }
        .navigationTitle(title)
        .searchable(text: $model.search, prompt: "Tunes and Sets")
        .toolbar {
            ToolbarItem {
                if model.isAdding { ProgressView().controlSize(.small).accessibilityLabel("Adding files") }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Files or Folders…") { chooseFiles() }
                    Button("New Set") { if let set = model.newSet() { LibraryActions.open(set) } }
                    Button("New Folder…") { actions.nameFolder() }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .help("Add tunes, a set or a folder")
            }
        }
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

    private var title: String {
        switch model.shown {
        case .all: return "Library"
        case .recent: return "Recent"
        case .folder(let path): return (path as NSString).lastPathComponent
        }
    }

    private var deleteQuestion: String {
        guard deleting.count == 1, let row = deleting.first else { return "Delete \(deleting.count) things?" }
        return SpokenText.deleteQuestion(row.name, itemCount: row.isFolder ? row.itemCount : nil)
    }

    private var actions: LibraryActions {
        LibraryActions(
            model: model, library: library,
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

/// What can be done to what's listed, from either side of the window.
@MainActor
struct LibraryActions {
    let model: MacLibrary
    let library: Library
    let rename: (MacLibrary.Row) -> Void
    let delete: ([MacLibrary.Row]) -> Void
    let nameFolder: () -> Void

    /// By File → Open's rules. The tab it lands in comes forward.
    static func open(_ url: URL) {
        let empty = OpenTabs.shared.firstEmptyTab
        TuneOpener.open(url, from: empty) { ExternalOpens.openWindow?() }
        if let empty, empty.currentURL != nil { empty.bringToFront() }
    }

    func open(_ rows: [MacLibrary.Row]) {
        if let folder = rows.first(where: \.isFolder) {
            model.selection = []
            model.search = ""
            model.shown = .folder(folder.url)
            return
        }
        for row in rows {
            if row.isDownloaded { Self.open(row.url) } else { model.message = "“\(row.name)” is still coming from iCloud." }
        }
    }

    @ViewBuilder func menu(_ rows: [MacLibrary.Row]) -> some View {
        if rows.isEmpty {
            Button("New Folder…", action: nameFolder)
        } else {
            Button("Open") { open(rows) }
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
