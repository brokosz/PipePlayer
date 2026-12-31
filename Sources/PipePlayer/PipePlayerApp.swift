import SwiftUI
import PipePlayerCore

/// The Mac app. Each build's `main.swift` sets what differs, then runs it.
public struct PipePlayerApp: App {
    /// What updates this build; nil when the App Store does.
    @MainActor public static var makeUpdates: (() -> UpdateControls)?
    /// The App Store doesn't take kindly to tips paid outside it.
    @MainActor public static var showsTipLink = true

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var updates = UpdatesHolder(make: PipePlayerApp.makeUpdates)

    public init() {
        ExternalOpens.markLaunched()
        FilePermissions.shared.askForFolder = { AppState.askForFolder($0, reason: $1) }
        // Unpacked .pipepacks from last time; tabs that reopen one unpack
        // it again.
        SetPackage.clearCache()
        // Before any tab's engine reads it: a missing plugin or SoundFont
        // falls back to the built-in sound, and Settings says why.
        SoundSettings.shared.validateAtLaunch()
        FrontTabObserver.shared.start()
    }

    public var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
        }
        .windowResizability(.contentSize)
        // Files from Finder go to `AppDelegate` and are routed by
        // `ExternalOpens`; matching nothing here stops SwiftUI from also
        // making a window of its own for each one.
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(after: .appInfo) {
                if let updater = updates.controls { CheckForUpdatesCommand(updater: updater) }
            }
            CommandGroup(replacing: .newItem) {
                AppMenuCommands()
            }
            CommandGroup(after: .newItem) {
                Divider()
                CloseTuneMenuCommand()
            }
            CommandGroup(before: .sidebar) {
                LibraryMenuCommand()
                Divider()
            }
            // Replaces the stock "PipePlayer Help", which only says there's
            // no help book.
            CommandGroup(replacing: .help) {
                Button("PipePlayer User Guide") { NSWorkspace.shared.open(Links.guide) }
                    .keyboardShortcut("?", modifiers: .command)
                Link("PipePlayer Website", destination: Links.website)
            }
        }

        Settings {
            SettingsView(updater: updates.controls)
        }
    }
}

/// Where the Help menu and Settings send people.
enum Links {
    static let website = URL(string: "https://pipeplayer.app/")!
    static let guide = URL(string: "https://pipeplayer.app/guide.html")!
    static let kofi = URL(string: "https://ko-fi.com/brokosz")!
}

/// Commands live at the `Scene` level, outside any single window's view
/// hierarchy, so they can't just hold a reference to "the" `AppState` now
/// that every window/tab owns its own — `@FocusedObject` (published by
/// `ContentView`'s `.focusedSceneObject(appState)`) is what tells a menu
/// command which window's state to act on.
private struct AppMenuCommands: View {
    @FocusedObject private var appState: AppState?
    @ObservedObject private var recents = RecentTunes.shared
    @ObservedObject private var library = MacLibrary.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Hands the window opener to `ExternalOpens`, which runs outside any
        // view and needs it when a file arrives with no window open.
        let _ = (ExternalOpens.openWindow = { [openWindow] in openWindow(id: "main") })

        Button("New Window") {
            openWindow(id: "main")
        }
        .keyboardShortcut("n", modifiers: .command)

        Button("New Set") {
            if let appState, appState.isEmptyTab {
                appState.newSet()
            } else {
                PendingTuneOpens.shared.enqueueNewSet()
                openWindow(id: "main")
            }
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])

        Button("Open…") {
            AppState.chooseTuneFiles().forEach(open)
        }
        .keyboardShortcut("o", modifiers: .command)

        Button("Add to Library") {
            guard let appState else { return }
            library.show(true)
            Task { await library.add(appState) }
        }
        .disabled(!library.canAdd(appState))

        Button("Add Harmony…") {
            guard let appState else { return }
            appState.addHarmony(urls: AppState.chooseTuneFiles())
        }
        .keyboardShortcut("o", modifiers: [.command, .option])
        .disabled(appState.map { ($0.tune == nil && !($0.isSet && !$0.engine.segments.isEmpty)) || $0.isSetLocked } ?? true)

        Button("Save Set…") {
            appState?.chooseLocationAndSaveSet()
        }
        .keyboardShortcut("s", modifiers: .command)
        .disabled(appState?.isSet != true || appState?.currentURL != nil)

        Button("Export Set…") {
            appState?.chooseLocationAndExportSetPackage()
        }
        .disabled(appState.map { $0.setList?.entries.isEmpty ?? true } ?? true)

        Button("Make Set") {
            appState?.makeSet()
        }
        .disabled(appState?.tune == nil || appState?.isSet == true)

        Button("Save as Set…") {
            appState?.chooseLocationAndSaveTuneAsSet()
        }
        .disabled(appState?.tune == nil || appState?.isSet == true)

        Menu("Open Recent") {
            if recents.urls.isEmpty {
                Button("No Recent Files") {}
                    .disabled(true)
            } else {
                ForEach(recents.urls, id: \.self) { url in
                    Button(url.lastPathComponent) { open(url) }
                }
                Divider()
                Button("Clear Menu") { recents.clear() }
            }
        }
    }

    /// With no window open there's no AppState to load into, so
    /// `TuneOpener` opens a window for the file — it picks the URL up on
    /// appear.
    private func open(_ url: URL) {
        TuneOpener.open(url, from: appState) { openWindow(id: "main") }
    }
}

private struct LibraryMenuCommand: View {
    @ObservedObject private var library = MacLibrary.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(library.isShown ? "Hide Library" : "Show Library") {
            if OpenTabs.shared.hasTabs {
                library.show(!library.isShown)
            } else {
                // No window to show it in, so it's a window that's wanted.
                library.show(true)
                openWindow(id: "main")
            }
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
    }
}

private struct CloseTuneMenuCommand: View {
    @FocusedObject private var appState: AppState?

    var body: some View {
        Button("Close Tune") {
            appState?.closeTune()
        }
        .disabled(appState?.tune == nil)
    }
}

/// Receives files opened from Finder (double-click, Open With, drag onto
/// the Dock icon). SwiftUI's own routing of these raced tab restoration on
/// launch and, with every window closed, delivered them to no window at all.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { TransportKeys.install() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated { ExternalOpens.receive(urls) }
    }

    /// A pack's tempo change waiting for the slider to settle is saved now.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { OpenTabs.shared.all.forEach { $0.flushPendingSave() } }
    }
}

/// Routes files from Finder the same way File → Open does (`TuneOpener`):
/// the tab already showing it, else an empty tab, else a new tab — opening
/// a window when none is open.
@MainActor
enum ExternalOpens {
    static var openWindow: (() -> Void)?
    private static var launchedAt = Date()

    static func markLaunched() { launchedAt = Date() }

    static func receive(_ urls: [URL]) {
        whenTabsRestored {
            NSApp?.activate(ignoringOtherApps: true)
            for url in urls {
                TuneOpener.open(url, from: OpenTabs.shared.firstEmptyTab) { openWindow?() }
            }
        }
    }

    /// At launch, waits until restored tabs have their tunes back before
    /// routing: SceneStorage delivers them a beat after the window appears
    /// (measured at over a second for a tab group), and a file routed sooner
    /// can land in a restored tab and replace its tune. Ready once every tab
    /// holds something, or after 3 seconds (a fresh, empty window never
    /// fills on its own). Later opens go straight through.
    private static func whenTabsRestored(_ action: @escaping @MainActor () -> Void) {
        let elapsed = Date().timeIntervalSince(launchedAt)
        let settled = elapsed > 0.3 && OpenTabs.shared.hasTabs && OpenTabs.shared.firstEmptyTab == nil
        if elapsed >= 3 || settled {
            action()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                MainActor.assumeIsolated { whenTabsRestored(action) }
            }
        }
    }
}
