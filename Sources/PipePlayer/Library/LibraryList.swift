import PipePlayerCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryList: View {
    @ObservedObject var model: MacLibrary
    @ObservedObject var library: Library
    let actions: LibraryActions
    @ObservedObject private var recents = RecentTunes.shared
    /// Which files are open changes with tabs, which announce nothing.
    @State private var openPaths: Set<String> = []

    var body: some View {
        let groups = model.groups
        List(selection: $model.selection) {
            ForEach(groups) { group in
                if group.title.isEmpty { rows(group) } else { Section(group.title) { rows(group) } }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { ids in
            actions.menu(model.rows(ids))
        } primaryAction: { ids in
            actions.open(model.rows(ids))
        }
        .onDeleteCommand {
            let chosen = model.rows(model.selection)
            if !chosen.isEmpty { actions.delete(chosen) }
        }
        .overlay { if groups.isEmpty { empty } }
        .onDrop(of: [.fileURL], isTargeted: nil) { actions.drop($0, on: nil) }
        .onAppear(perform: noteOpenFiles)
        .onReceive(recents.objectWillChange) { DispatchQueue.main.async(execute: noteOpenFiles) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in noteOpenFiles() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in DispatchQueue.main.async(execute: noteOpenFiles) }
    }

    private func rows(_ group: MacLibrary.Group) -> some View {
        ForEach(group.rows) { row in
            LibraryRow(row: row, isOpen: openPaths.contains(row.url.path)) { actions.open([row]) }
                .modifier(FolderDrop(folder: row.isFolder ? row.url : nil, actions: actions))
                .itemProvider { NSItemProvider(object: row.url as NSURL) }
        }
    }

    private func noteOpenFiles() {
        let open = Set(OpenTabs.shared.all.compactMap { $0.currentURL.map { LibraryFolder.respelled($0, under: library.root).path } })
        if open != openPaths { openPaths = open }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text(emptyTitle).font(.headline)
            if !model.isSearching { Text("Drag tunes, sets or folders here to copy them in, or choose + above.") }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.secondary)
        .padding()
        .allowsHitTesting(false)
    }

    private var emptyTitle: String {
        if model.isSearching { return "Nothing Called “\(model.search)”" }
        guard let path = model.folderPath else { return "No Tunes Yet" }
        return SpokenText.emptyFolder(otherFileCount: library.otherFileCount(in: URL(fileURLWithPath: path)))
    }
}

private struct LibraryRow: View {
    let row: MacLibrary.Row
    let isOpen: Bool
    let onEnter: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: row.isFolder ? "folder" : row.kind == .set ? "music.note.list" : "music.note")
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).lineLimit(1).truncationMode(.middle)
                if let place = row.place { Text(place).font(.caption).lineLimit(1).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            if row.isFolder {
                Text("\(row.itemCount)").foregroundStyle(.secondary)
                Button(action: onEnter) {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary).padding(4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if !row.isDownloaded {
                Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary)
            } else if isOpen {
                Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .help(note.map { "\(row.name) (\($0))" } ?? row.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    /// What the mark at the end says.
    private var note: String? {
        if row.isFolder { return nil }
        if !row.isDownloaded { return "waiting for iCloud" }
        return isOpen ? "open" : nil
    }

    private var spoken: String {
        guard let kind = row.kind else { return SpokenText.folderRow(row.name, itemCount: row.itemCount) }
        return [row.name, kind == .set ? "set" : "tune", row.place.map { "in \($0)" }, note]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

/// Takes files dropped on a folder, and shows it's about to.
struct FolderDrop: ViewModifier {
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
