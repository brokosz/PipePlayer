#if os(iOS)
import PipePlayerCore
import SwiftUI
import UniformTypeIdentifiers

let userGuide = URL(string: "https://pipeplayer.app/guide.html")!

extension UTType {
    /// Everything the app opens, or only what goes in a set.
    static func pipePlayer(tunesOnly: Bool) -> [UTType] {
        let sets = tunesOnly ? [] : [SetPackage.fileExtension, SetList.fileExtension]
        return (TuneFileLoader.supportedExtensions + sets).compactMap { UTType(filenameExtension: $0) }
    }
}

/// One folder of the library: the top one, or one gone into.
struct LibraryScreen: View {
    @ObservedObject var model: MobileModel
    @ObservedObject var library: Library
    /// Nil for the top one.
    var folder: URL?
    @ObservedObject private var recents = RecentTunes.shared
    @State private var search = ""
    @State private var isImporting = false
    @State private var deleting: LibraryTarget?
    @State private var moving: LibraryTarget?
    @State private var renaming: LibraryTarget?
    @State private var isNamingFolder = false
    @State private var name = ""
    @ScaledMetric private var iconWidth = 24.0

    private var here: URL { folder ?? library.root }

    private var recentItems: [LibraryEntry] {
        recents.urls.prefix(5).compactMap { url in library.items.first { $0.url.isSameFile(as: url) } }
    }

    var body: some View {
        List {
            if !search.isEmpty {
                let found = library.matching(search)
                if found.isEmpty { ContentUnavailableView.search(text: search) }
                ForEach(found) { row($0, showsFolder: true) }
            } else if library.items.isEmpty, library.folders.isEmpty {
                ContentUnavailableView {
                    Label("No Tunes Yet", systemImage: "music.note.list")
                } description: {
                    Text("Add .bww, .bmw, .abc, .musicxml or .mxl tunes, or a set exported from PipePlayer on your Mac.")
                } actions: {
                    Button("Add Files…") { isImporting = true }.buttonStyle(.borderedProminent)
                }
                .listRowSeparator(.hidden)
            } else {
                contents
            }
        }
        .listStyle(.plain)
        .navigationTitle(folder?.lastPathComponent ?? "Library")
        .searchable(text: $search, prompt: "Tunes and sets")
        .refreshable { model.becameActive() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Files…", systemImage: "doc.badge.plus") { isImporting = true }
                    Button("New Set", systemImage: "music.note.list") { model.newSet() }
                    Button("New Folder…", systemImage: "folder.badge.plus") {
                        name = ""
                        isNamingFolder = true
                    }
                    if model.canMoveToICloud {
                        Button("Move to iCloud Drive…", systemImage: "icloud") { model.offersICloud = true }
                    }
                    Link(destination: userGuide) { Label("User Guide", systemImage: "questionmark.circle") }
                } label: {
                    Label("Add", systemImage: "plus")
                }
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: UTType.pipePlayer(tunesOnly: false), allowsMultipleSelection: true) { result in
            model.attempt { model.importAndOpen(try result.get(), into: here) }
        }
        .confirmationDialog(
            deleting.map { SpokenText.deleteQuestion($0.name, itemCount: $0.itemCount) } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { target in
            Button("Delete", role: .destructive) { model.delete(target.url) }
        } message: { target in
            Text(SpokenText.deleteWarning(
                itemCount: target.itemCount,
                otherFileCount: target.itemCount == nil ? 0 : library.otherFileCount(in: target.url),
                isInICloud: model.isInICloud
            ))
        }
        .sheet(item: $moving) { MoveToSheet(target: $0, model: model, library: library) }
        .modifier(NameAlert(title: "New Folder", action: "Create", isPresented: $isNamingFolder, name: $name) {
            _ = model.createFolder(named: $0, in: here)
        })
        .modifier(NameAlert(
            title: "Rename", action: "Rename",
            isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), name: $name
        ) { [renaming] in
            if let renaming { model.rename(renaming.url, to: $0) }
        })
    }

    @ViewBuilder private var contents: some View {
        let folders = library.subfolders(of: here), items = library.items(in: here)
        if folder == nil, library.items.count > 5, !recentItems.isEmpty {
            Section("Recent") { ForEach(recentItems) { row($0, showsFolder: true) } }
        }
        if !folders.isEmpty {
            Section("Folders") { ForEach(folders) { row($0) } }
        }
        if !items.isEmpty {
            Section("Tunes and Sets") { ForEach(items) { row($0, showsFolder: false) } }
        }
        if folders.isEmpty, items.isEmpty {
            ContentUnavailableView(SpokenText.emptyFolder(otherFileCount: library.otherFileCount(in: here)), systemImage: "folder", description: Text("Touch and hold a tune or set anywhere in the library to move it here, or add files with +."))
                .listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private func menu(_ target: LibraryTarget) -> some View {
        Button("Rename…", systemImage: "pencil") {
            name = target.name
            renaming = target
        }
        Button("Move to…", systemImage: "folder") { moving = target }
        Button("Delete…", systemImage: "trash", role: .destructive) { deleting = target }
    }

    private func row(_ folder: LibrarySubfolder) -> some View {
        let target = LibraryTarget(folder, itemCount: library.itemCount(in: folder.url))
        return NavigationLink(value: LibraryPlace.folder(folder.url)) { FolderRow(folder: folder, itemCount: target.itemCount ?? 0) }
            .swipeActions { Button("Delete", systemImage: "trash") { deleting = target }.tint(.red) }
            .contextMenu { menu(target) }
    }

    private func row(_ item: LibraryEntry, showsFolder: Bool) -> some View {
        let isOpen = model.state.currentURL?.path == item.url.path
        let folder = showsFolder ? item.folder : nil
        return Button { model.open(item) } label: {
            HStack(spacing: 12) {
                Image(systemName: item.kind == .set ? "music.note.list" : "music.note")
                    .foregroundStyle(.tint)
                    .frame(width: iconWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).fontWeight(isOpen ? .semibold : .regular)
                    if let folder {
                        Text(folder).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !item.isDownloaded {
                    Image(systemName: "icloud.and.arrow.down").foregroundStyle(.secondary)
                } else if isOpen {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(isOpen ? [.isButton, .isSelected] : .isButton)
        .accessibilityLabel([item.name, item.kind == .set ? "set" : "tune", folder.map { "in \($0)" }, item.isDownloaded ? nil : "waiting for iCloud"]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAction { model.open(item) }
        .swipeActions {
            // Not the destructive role: that takes the row away before the
            // question's answered.
            Button("Delete", systemImage: "trash") { deleting = LibraryTarget(item) }.tint(.red)
        }
        .contextMenu { menu(LibraryTarget(item)) }
    }
}

/// Somewhere the library's navigation goes: a folder, or what's open.
enum LibraryPlace: Hashable {
    case folder(URL), open
}

/// Chooses tunes for a set, or harmonies: from the library, or other files,
/// which are copied into it.
struct TunePicker: View {
    let title: String
    @ObservedObject var model: MobileModel
    let onAdd: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: [URL] = []

    var body: some View {
        NavigationStack {
            folder(nil).navigationDestination(for: URL.self) { folder($0) }
        }
    }

    private func folder(_ url: URL?) -> some View {
        TunePickerFolder(title: title, folder: url, model: model, library: model.library, chosen: $chosen)
            .toolbar {
                if url == nil { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(chosen.isEmpty ? "Add" : "Add \(chosen.count)") { onAdd(chosen); dismiss() }.disabled(chosen.isEmpty)
                }
            }
    }
}

/// One folder's tunes to choose from. What's chosen stays so in the others.
private struct TunePickerFolder: View {
    let title: String
    let folder: URL?
    @ObservedObject var model: MobileModel
    @ObservedObject var library: Library
    @Binding var chosen: [URL]
    @State private var search = ""
    @State private var isImporting = false

    private var here: URL { folder ?? library.root }

    var body: some View {
        List {
            Button("Choose Other Files…", systemImage: "doc.badge.plus") { isImporting = true }
            if search.isEmpty {
                ForEach(library.subfolders(of: here)) { folder in
                    NavigationLink(value: folder.url) { FolderRow(folder: folder, itemCount: library.itemCount(in: folder.url)) }
                }
            }
            ForEach((search.isEmpty ? library.items(in: here) : library.matching(search)).filter { $0.kind == .tune && $0.isDownloaded }) { row($0) }
        }
        .searchable(text: $search, prompt: "Tunes")
        .navigationTitle(folder?.lastPathComponent ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: UTType.pipePlayer(tunesOnly: true), allowsMultipleSelection: true) { result in
            model.attempt {
                let added = model.bringIn(try result.get(), into: here)
                chosen += added.filter { !chosen.contains($0) }
            }
        }
    }

    private func row(_ item: LibraryEntry) -> some View {
        let place = chosen.firstIndex(of: item.url)
        return Button {
            if let place { chosen.remove(at: place) } else { chosen.append(item.url) }
        } label: {
            HStack {
                VStack(alignment: .leading) {
                    Text(item.name)
                    if !search.isEmpty, let folder = item.folder { Text(folder).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                // Numbered: they're added in this order.
                Image(systemName: place.map { "\($0 + 1).circle.fill" } ?? "circle").foregroundStyle(.tint)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(place == nil ? .isButton : [.isButton, .isSelected])
    }
}
#endif
