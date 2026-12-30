import AppKit
import PipePlayerCore
import UniformTypeIdentifiers

/// The parts of `AppState` that need a Mac: its window, and the panels that
/// ask for files.
extension AppState {
    /// The window (or tab) showing this state, set by `ContentView` — what
    /// `TuneOpener` brings forward when a file that's already open here is
    /// opened again.
    var window: NSWindow? {
        get { host as? NSWindow }
        set { host = newValue }
    }

    /// Static so File → Open works with no window open at all — there's no
    /// AppState to call it on until a window exists. Several files at once
    /// open one per tab (see `TuneOpener`).
    static func chooseTuneFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = (TuneFileLoader.supportedExtensions + [SetList.fileExtension, SetPackage.fileExtension]).compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }

    /// Tunes only — what a set's + button offers.
    static func chooseSetTuneFiles() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = TuneFileLoader.supportedExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK else { return [] }
        return panel.urls
    }

    /// Asks for a folder the sandbox is keeping PipePlayer out of.
    static func askForFolder(_ folder: URL, reason: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        panel.message = reason
        panel.prompt = "Allow"
        return panel.runModal() == .OK ? panel.url : nil
    }

    func bringToFront() {
        // Deferred a turn: when the request came from Finder, SwiftUI
        // re-fronts whichever tab received the event right after this
        // returns, undoing an immediate switch.
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.window else { return }
            NSApp?.activate(ignoringOtherApps: true)
            // A background tab ignores makeKeyAndOrderFront on its own — it
            // has to be selected in its tab group first.
            window.tabGroup?.selectedWindow = window
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Asks where to save this tune and its harmonies as a set.
    func chooseLocationAndSaveTuneAsSet() {
        guard let name = currentURL?.deletingPathExtension().lastPathComponent else { return }
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: SetList.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.nameFieldStringValue = "\(name).\(SetList.fileExtension)"
        panel.directoryURL = currentURL?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try saveTuneAsSet(to: url) } catch { errorMessage = error.localizedDescription }
    }

    /// Asks where to save an untitled set, then saves it there.
    func chooseLocationAndSaveSet() {
        guard let set = setList else { return }
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: SetList.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.nameFieldStringValue = "\(set.name).\(SetList.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try saveSet(to: url) } catch { errorMessage = error.localizedDescription }
    }

    /// Asks where to save the pack, then exports the set there.
    func chooseLocationAndExportSetPackage() {
        guard let set = setList else { return }
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: SetPackage.fileExtension) {
            panel.allowedContentTypes = [type]
        }
        panel.nameFieldStringValue = "\(set.name).\(SetPackage.fileExtension)"
        panel.directoryURL = currentURL?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try exportSetPackage(to: url) } catch { errorMessage = error.localizedDescription }
    }
}
