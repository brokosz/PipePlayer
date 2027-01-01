#if os(iOS)
import PipePlayerCore
import SwiftUI

/// A folder in the library: tap to look inside.
struct FolderRow: View {
    let folder: LibrarySubfolder
    let itemCount: Int
    @ScaledMetric private var iconWidth = 24.0

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder").foregroundStyle(.tint).frame(width: iconWidth)
            Text(folder.name)
            Spacer()
            Text("\(itemCount)").foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SpokenText.folderRow(folder.name, itemCount: itemCount))
    }
}

/// What a rename, move or delete is about.
struct LibraryTarget: Identifiable, Equatable {
    var url: URL
    var name: String
    /// What's in it, for a folder.
    var itemCount: Int?
    var id: String { url.path }

    init(_ entry: LibraryEntry) {
        url = entry.url
        name = entry.name
    }

    init(_ folder: LibrarySubfolder, itemCount: Int) {
        url = folder.url
        name = folder.name
        self.itemCount = itemCount
    }
}

/// Asks for a name.
struct NameAlert: ViewModifier {
    let title: String
    let action: String
    @Binding var isPresented: Bool
    @Binding var name: String
    let onDone: (String) -> Void

    func body(content: Content) -> some View {
        content.alert(title, isPresented: $isPresented) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button(action) { onDone(name) }
        }
    }
}

/// Chooses the folder something moves to.
struct MoveToSheet: View {
    let target: LibraryTarget
    @ObservedObject var model: MobileModel
    @ObservedObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var isNaming = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            List {
                row("Library", library.root, depth: 0, icon: "music.note.house")
                ForEach(library.folderTree, id: \.folder.id) { item in
                    row(item.folder.name, item.folder.url, depth: item.depth + 1, icon: "folder")
                }
                Button("New Folder…", systemImage: "folder.badge.plus") {
                    newName = ""
                    isNaming = true
                }
            }
            .navigationTitle("Move “\(target.name)”")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .modifier(NameAlert(title: "New Folder", action: "Create and Move", isPresented: $isNaming, name: $newName) { name in
                if let folder = model.createFolder(named: name, in: library.root) { move(to: folder) } else { dismiss() }
            })
        }
    }

    private func row(_ name: String, _ folder: URL, depth: Int, icon: String) -> some View {
        let isHere = target.url.deletingLastPathComponent().path == folder.path
        let canMove = !isHere && !LibraryFolder.isInside(folder, target.url)
        return Button { move(to: folder) } label: {
            HStack {
                Label(name, systemImage: icon)
                    .foregroundStyle(canMove ? .primary : .tertiary)
                    .padding(.leading, CGFloat(depth) * 20)
                Spacer()
                if isHere { Text("Here now").font(.caption).foregroundStyle(.secondary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canMove)
    }

    /// The sheet goes first: a problem is told in an alert behind it.
    private func move(to folder: URL) {
        dismiss()
        model.move(target.url, to: folder)
    }
}
#endif
