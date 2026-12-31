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

struct LibraryScreen: View {
    @ObservedObject var model: MobileModel
    @ObservedObject var library: Library
    @ObservedObject private var recents = RecentTunes.shared
    @State private var search = ""
    @State private var isImporting = false
    @State private var deleting: LibraryEntry?
    @ScaledMetric private var iconWidth = 24.0

    private var recentItems: [LibraryEntry] {
        recents.urls.prefix(5).compactMap { url in library.items.first { $0.url.isSameFile(as: url) } }
    }

    var body: some View {
        List {
            if library.items.isEmpty {
                ContentUnavailableView {
                    Label("No Tunes Yet", systemImage: "music.note.list")
                } description: {
                    Text("Add .bww, .bmw, .abc, .musicxml or .mxl tunes, or a set exported from PipePlayer on your Mac.")
                } actions: {
                    Button("Add Files…") { isImporting = true }.buttonStyle(.borderedProminent)
                }
                .listRowSeparator(.hidden)
            } else if search.isEmpty {
                if library.items.count > 5, !recentItems.isEmpty {
                    Section("Recent") { ForEach(recentItems) { row($0) } }
                }
                Section("All Tunes and Sets") { ForEach(library.items) { row($0) } }
            } else {
                let found = library.matching(search)
                if found.isEmpty { ContentUnavailableView.search(text: search) }
                ForEach(found) { row($0) }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Library")
        .searchable(text: $search, prompt: "Tunes and sets")
        .refreshable { model.becameActive() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Files…", systemImage: "doc.badge.plus") { isImporting = true }
                    Button("New Set", systemImage: "music.note.list") { model.newSet() }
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
            model.attempt { model.importAndOpen(try result.get()) }
        }
        .confirmationDialog(
            "Delete “\(deleting?.name ?? "")”?",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible, presenting: deleting
        ) { item in
            Button("Delete", role: .destructive) { model.delete(item) }
        } message: { _ in
            Text(model.isInICloud ? "This removes it from all your devices." : "This removes it from this device.")
        }
    }

    private func row(_ item: LibraryEntry) -> some View {
        let isOpen = model.state.currentURL?.path == item.url.path
        return Button { model.open(item) } label: {
            HStack(spacing: 12) {
                Image(systemName: item.kind == .set ? "music.note.list" : "music.note")
                    .foregroundStyle(.tint)
                    .frame(width: iconWidth)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).fontWeight(isOpen ? .semibold : .regular)
                    if let folder = item.folder {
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
        .accessibilityLabel([item.name, item.kind == .set ? "set" : "tune", item.folder.map { "in \($0)" }, item.isDownloaded ? nil : "waiting for iCloud"]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAction { model.open(item) }
        .swipeActions {
            // Not the destructive role: that takes the row away before the
            // question's answered.
            Button("Delete", systemImage: "trash") { deleting = item }.tint(.red)
        }
        .contextMenu {
            Button("Delete…", systemImage: "trash", role: .destructive) { deleting = item }
        }
    }
}

/// Chooses tunes for a set, or harmonies: from the library, or other files,
/// which are copied into it.
struct TunePicker: View {
    let title: String
    @ObservedObject var model: MobileModel
    let onAdd: ([URL]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var chosen: [URL] = []
    @State private var isImporting = false

    var body: some View {
        NavigationStack {
            List {
                Button("Choose Other Files…", systemImage: "folder") { isImporting = true }
                ForEach(model.library.matching(search).filter { $0.kind == .tune && $0.isDownloaded }) { item in
                    let place = chosen.firstIndex(of: item.url)
                    Button {
                        if let place { chosen.remove(at: place) } else { chosen.append(item.url) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.name)
                                if let folder = item.folder { Text(folder).font(.caption).foregroundStyle(.secondary) }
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
            .searchable(text: $search, prompt: "Tunes")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { onAdd(chosen); dismiss() }.disabled(chosen.isEmpty)
                }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: UTType.pipePlayer(tunesOnly: true), allowsMultipleSelection: true) { result in
                model.attempt {
                    let added = model.bringIn(try result.get())
                    chosen += added.filter { !chosen.contains($0) }
                }
            }
        }
    }
}
#endif
