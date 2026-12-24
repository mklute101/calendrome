// Replaces src-tauri/src/main.rs (the window) and main.tsx: the app's
// scenes and its delegate. macos/Calendrome/CalendromeApp.swift is the
// only code outside the package, and it only names these two.

import SwiftUI
import AppKit
import CalendromeKit

/// Main window, Settings, menu bar extra, menus.
public struct CalendromeScenes: Scene {
    public static let mainWindowID = "main"
    let context: AppContext
    @State private var menuBarInserted: Bool

    public init(context: AppContext) {
        self.context = context
        // An automated launch leaves the user's menu bar alone.
        let automated = context.options.snapshotPath != nil || context.options.scriptPath != nil
        _menuBarInserted = State(initialValue: !automated)
    }

    public var body: some Scene {
        Window(Copy.TopBar.brand, id: Self.mainWindowID) {
            MainWindowView().appContext(context)
        }
        .defaultSize(context.options.windowSize ?? WindowLayout.defaultWindowSize)
        // Always open at launch, whatever state restoration remembers.
        .defaultLaunchBehavior(.presented)
        .commands { AppCommands(context: context) }

        Settings {
            SettingsView().appContext(context)
        }

        MenuBarExtra(isInserted: $menuBarInserted) {
            MenuBarContentView().appContext(context)
        } label: {
            MenuBarLabelView().appContext(context)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Owns the `AppContext` for the process and runs the launch flags.
@MainActor
public final class CalendromeAppDelegate: NSObject, NSApplicationDelegate {
    public let context: AppContext
    private var savedStandardDefaults: [String: Any]?
    private var hadStandardDefaults = false

    public override init() {
        let options = LaunchOptions.process()
        // A sandboxed launch must never reach the real server (3737).
        if options.isSandboxed, options.fixtureSet == nil {
            let endpoint = ServerEndpoint.resolve(environment: options.environment, prefs: Prefs(suiteName: options.defaultsSuite))
            if endpoint.isProductionPort {
                FileHandle.standardError.write(Data(
                    "calendrome: a sandboxed launch (--defaults-suite, --snapshot, --script) needs CALENDROME_GUI_PORT set to a sandbox server, not 3737.\n".utf8
                ))
                exit(64)
            }
        }
        var transport: (any HTTPTransport)?
        var clock: ClockSource?
        if let set = options.fixtureSet {
            do {
                transport = try FixtureTransport(set: set)
            } catch {
                FileHandle.standardError.write(Data("calendrome: \(error)\n".utf8))
                exit(66)
            }
            if options.environment[ClockSource.environmentKey] == nil { clock = .fixed(AppContext.demoNow) }
        }
        context = AppContext(options: options, transport: transport, clockSource: clock)
        super.init()
        rememberStandardDefaults()
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        let options = context.options
        AppLog.debug("launched: server \(context.endpoint.baseURL.absoluteString), suite \(options.defaultsSuite ?? "standard"), sandboxed \(options.isSandboxed)")
        if let appearance = options.appearance {
            NSApp.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
        }
        context.store.start()
        if !options.noSupervisor {
            Task { await context.supervisor.ensureRunning() }
        }
        if options.snapshotPath != nil || options.scriptPath != nil || options.windowSize != nil {
            Task { await automate() }
        }
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // The menu bar item keeps the app alive. An automated run exits
        // on its own once the script and the snapshot are done.
        false
    }

    /// The Dock menu is the Shell's (today's current and next block).
    public func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        ShellFeature.dockMenu(for: context)
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { context.router.open(url) }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        context.store.stop()
        restoreStandardDefaults()
    }

    /// The main window, once SwiftUI has made it.
    public var mainWindow: NSWindow? {
        let candidates = NSApp.windows.filter { !$0.isSheet && $0.canBecomeMain }
        return candidates.first { $0.identifier?.rawValue.hasPrefix(CalendromeScenes.mainWindowID) == true }
            ?? candidates.first { $0.isVisible }
    }

    // MARK: Automation (--size, --script, --snapshot)

    private func automate() async {
        let options = context.options
        for _ in 0..<50 where mainWindow == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        AppLog.debug("automation: main window \(mainWindow.map { "\($0.frame)" } ?? "missing"), windows \(NSApp.windows.map { "\(type(of: $0)) id=\($0.identifier?.rawValue ?? "-") visible=\($0.isVisible) main=\($0.canBecomeMain) \($0.frame)" })")
        if let size = options.windowSize, let window = mainWindow {
            window.setContentSize(size)
        }
        var failed = false
        if let path = options.scriptPath {
            let script = AppScript(context: context) { [weak self] in self?.mainWindow }
            failed = await !script.run(file: path)
        }
        if let path = options.snapshotPath {
            try? await Task.sleep(for: .milliseconds(Int(options.snapshotDelay * 1000)))
            failed = !AppScript.writeSnapshot(of: mainWindow, to: path) || failed
        }
        if options.snapshotPath != nil || options.scriptPath != nil {
            context.store.stop()
            restoreStandardDefaults()
            exit(failed ? 1 : 0)
        }
    }

    // MARK: Leaving the real preferences alone

    // SwiftUI and AppKit write window frames and toolbar state to the
    // bundle's own domain whatever suite the app uses. A sandboxed launch
    // puts that domain back exactly as it found it.
    private func rememberStandardDefaults() {
        guard context.options.isSandboxed, let bundleID = Bundle.main.bundleIdentifier else { return }
        savedStandardDefaults = UserDefaults.standard.persistentDomain(forName: bundleID)
        hadStandardDefaults = savedStandardDefaults != nil || FileManager.default.fileExists(atPath: Self.preferencesFile(bundleID).path)
    }

    private func restoreStandardDefaults() {
        guard context.options.isSandboxed, let bundleID = Bundle.main.bundleIdentifier else { return }
        if hadStandardDefaults {
            UserDefaults.standard.setPersistentDomain(savedStandardDefaults ?? [:], forName: bundleID)
            UserDefaults.standard.synchronize()
        } else {
            UserDefaults.standard.removePersistentDomain(forName: bundleID)
            UserDefaults.standard.synchronize()
            // There was no file before this launch: leave none behind.
            try? FileManager.default.removeItem(at: Self.preferencesFile(bundleID))
        }
    }

    private static func preferencesFile(_ bundleID: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Preferences/\(bundleID).plist")
    }
}
