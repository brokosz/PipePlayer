import PipePlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LibrarySidebar: View {
    @ObservedObject var model: MacLibrary
    @ObservedObject var library: Library
    let actions: LibraryActions

    var body: some View {
        List(selection: Binding(get: { model.shown }, set: { shown in
            model.search = ""
            model.selection = []
            model.shown = shown ?? .all
        })) {
            Label("All Tunes and Sets", systemImage: "music.note.house")
                .tag(MacLibrary.Shown.all)
                .modifier(FolderDrop(folder: library.root, actions: actions))
            Label("Recent", systemImage: "clock").tag(MacLibrary.Shown.recent)
            Section("Folders") {
                OutlineGroup(model.sidebar, children: \.children) { folder in
                    Label(folder.name, systemImage: "folder")
                        .modifier(FolderDrop(folder: folder.folder.url, actions: actions))
                        .contextMenu { actions.menu([MacLibrary.Row(folder.folder, in: library)]) }
                }
            }
        }
        .contextMenu { Button("New Folder…", action: actions.nameFolder) }
    }
}

struct LibraryList: View {
    @ObservedObject var model: MacLibrary
    @ObservedObject var library: Library
    let actions: LibraryActions
    @ObservedObject private var recents = RecentTunes.shared
    /// Which files are open changes with tabs, which announce nothing.
    @State private var openPaths: Set<String> = []

    var body: some View {
        let rows = model.rows
        List(selection: $model.selection) {
            ForEach(rows) { row in
                LibraryRow(row: row, isOpen: openPaths.contains(row.id), isSelected: model.selection.contains(row.id))
                    .modifier(FolderDrop(folder: row.isFolder ? row.url : nil, actions: actions))
                    .itemProvider { NSItemProvider(object: row.url as NSURL) }
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            actions.menu(rows.filter { ids.contains($0.id) })
        } primaryAction: { ids in
            actions.open(rows.filter { ids.contains($0.id) })
        }
        .onDeleteCommand {
            let chosen = rows.filter { model.selection.contains($0.id) }
            if !chosen.isEmpty { actions.delete(chosen) }
        }
        .overlay { if rows.isEmpty { empty } }
        .onDrop(of: [.fileURL], isTargeted: nil) { actions.drop($0, on: nil) }
        .onAppear(perform: noteOpenFiles)
        .onReceive(recents.objectWillChange) { DispatchQueue.main.async(execute: noteOpenFiles) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in noteOpenFiles() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in DispatchQueue.main.async(execute: noteOpenFiles) }
    }

    private func noteOpenFiles() {
        let open = Set(OpenTabs.shared.all.compactMap { $0.currentURL.map { LibraryFolder.respelled($0, under: library.root).path } })
        if open != openPaths { openPaths = open }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text(emptyTitle).font(.title3)
            if model.search.isEmpty, model.shown != .recent {
                Text("Drag tunes, sets or folders here to copy them in, or choose + above.")
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
        .padding()
    }

    private var emptyTitle: String {
        if !model.search.isEmpty { return "Nothing Called “\(model.search)”" }
        switch model.shown {
        case .all: return "No Tunes Yet"
        case .recent: return "Nothing Opened Lately"
        case .folder(let path):
            return SpokenText.emptyFolder(otherFileCount: library.otherFileCount(in: URL(fileURLWithPath: path)))
        }
    }
}

private struct LibraryRow: View {
    let row: MacLibrary.Row
    let isOpen: Bool
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: row.isFolder ? "folder" : row.kind == .set ? "music.note.list" : "music.note")
                // The accent color can't be seen on a selected row, which is it.
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                .frame(width: 18)
            Text(row.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            if let place = row.place { Text(place).lineLimit(1).foregroundStyle(.secondary) }
            if let note { Text(note).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var note: String? {
        if row.isFolder { return "\(row.itemCount)" }
        if !row.isDownloaded { return "Waiting for iCloud" }
        return isOpen ? "Open" : nil
    }

    private var spoken: String {
        guard let kind = row.kind else { return SpokenText.folderRow(row.name, itemCount: row.itemCount) }
        return [row.name, kind == .set ? "set" : "tune", row.place.map { "in \($0)" }, note?.lowercased().replacingOccurrences(of: "icloud", with: "iCloud")]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// Takes files dropped on a folder, and shows it's about to.
private struct FolderDrop: ViewModifier {
    /// Nil for a row that isn't a folder.
    let folder: URL?
    let actions: LibraryActions
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        if let folder {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], isTargeted: $isTargeted) { actions.drop($0, on: folder) }
                .background { if isTargeted { RoundedRectangle(cornerRadius: 5).fill(.tint.opacity(0.3)).padding(-3) } }
        } else {
            content
        }
    }
}
