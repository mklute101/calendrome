// No React source: one tab of the terminal pane. Owns a SwiftTerm view
// and the pty process behind it, and tracks the process's life.

import AppKit
import Observation
import SwiftTerm
import CalendromeKit

@MainActor
@Observable
public final class TerminalSession: Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        /// The configured Claude command: takes prompts.
        case claude
        /// The login shell.
        case shell
        /// Any other command line.
        case command
    }

    public enum State: Sendable, Hashable {
        /// Never started, or not allowed to start (a sandboxed launch).
        case idle
        case running
        /// The exit status; nil when a signal ended it.
        case exited(Int32?)
        case failed(String)

        public var isRunning: Bool { self == .running }
    }

    /// What the pty runs.
    public struct Launch: Sendable, Hashable {
        public var kind: Kind
        /// A shell line the login shell replaces itself with; nil is the
        /// login shell itself.
        public var commandLine: String?
        public var directory: String
        public var shell: LoginShell
        public var environment: [String: String]

        public init(
            kind: Kind, commandLine: String? = nil, directory: String,
            shell: LoginShell = .current(), environment: [String: String]
        ) {
            self.kind = kind
            self.commandLine = commandLine
            self.directory = directory
            self.shell = shell
            self.environment = environment
        }

        /// A Claude session replaces the shell (`exec`), so the tab ends
        /// when Claude does; any other line runs as written.
        public var arguments: [String] {
            shell.arguments(running: commandLine.map { kind == .claude ? "exec \($0)" : $0 })
        }

        /// The program the pty starts: the login shell, or `/bin/sh` for
        /// a command line under a shell this app cannot quote for.
        public var executable: String {
            shell.executable(running: commandLine)
        }

        /// The directory to start in: the configured one when it exists,
        /// else the home directory.
        public var resolvedDirectory: String {
            var isDirectory: ObjCBool = false
            let path = (directory as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return path
            }
            return NSHomeDirectory()
        }
    }

    public nonisolated let id: UUID
    public private(set) var launch: Launch
    /// The user's name for the tab; nil follows the terminal's title.
    public var customTitle: String?
    /// The title the process set (OSC 0/2).
    public private(set) var reportedTitle: String?
    public private(set) var state: State = .idle
    /// The process's working directory, when it reports one (OSC 7).
    public private(set) var currentDirectory: String?
    /// Why an idle session did not start: shown in place of the terminal's output.
    public private(set) var idleNote: String?
    /// Continue the conversation when this restored tab is first shown.
    public var startsWhenShown = false

    /// False keeps the process from ever starting: tests, snapshots, and
    /// Claude sessions of a sandboxed launch.
    @ObservationIgnored public let spawns: Bool
    @ObservationIgnored public let view: LocalProcessTerminalView
    @ObservationIgnored private var restartWhenExited = false
    @ObservationIgnored private var pendingSubmit: Task<Void, Never>?
    /// Called on every state change, after the state is set.
    @ObservationIgnored public var onStateChange: (@MainActor (TerminalSession) -> Void)?

    public init(id: UUID = UUID(), launch: Launch, title: String? = nil, spawns: Bool = true, scrollback: Int = TerminalSettings.defaultScrollback) {
        self.id = id
        self.launch = launch
        self.customTitle = title
        self.spawns = spawns
        var options = TerminalOptions.default
        options.termName = TerminalEnvironment.termName
        options.scrollback = scrollback
        view = LocalProcessTerminalView(frame: CGRect(x: 0, y: 0, width: 640, height: 400), font: nil, options: options)
        view.processDelegate = self
        view.setAccessibilityIdentifier("terminal.session")
        view.setAccessibilityLabel("Terminal")
    }

    // MARK: Naming

    public var defaultTitle: String {
        switch launch.kind {
        case .claude: "Claude"
        case .shell: launch.shell.name
        case .command: launch.commandLine.flatMap(ShellProbe.executableWord(of:)).map { ($0 as NSString).lastPathComponent } ?? "Command"
        }
    }

    public var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if let reportedTitle, !reportedTitle.isEmpty { return reportedTitle }
        return defaultTitle
    }

    public var info: TerminalSessionInfo {
        TerminalSessionInfo(
            id: id, title: title,
            workingDirectory: URL(fileURLWithPath: currentDirectory ?? launch.resolvedDirectory, isDirectory: true),
            isRunning: state.isRunning
        )
    }

    /// The child's pid while it runs.
    public var processID: pid_t? {
        guard state.isRunning else { return nil }
        let pid = view.process.shellPid
        return pid > 0 ? pid : nil
    }

    // MARK: Life cycle

    /// Starts the process. Does nothing while one runs.
    public func start() {
        guard !state.isRunning else { return }
        startsWhenShown = false
        guard spawns else {
            idleNote = launch.commandLine.map { "Not started in this sandboxed launch: \($0)" } ?? "Not started in this sandboxed launch."
            setState(.idle)
            return
        }
        idleNote = nil
        reportedTitle = nil
        view.startProcess(
            executable: launch.executable,
            args: launch.arguments,
            environment: TerminalEnvironment.list(launch.environment),
            execName: nil,
            currentDirectory: launch.resolvedDirectory
        )
        setState(.running)
    }

    /// Ends the process: hang-up to its process group, as a closing
    /// terminal does, then SIGTERM to the child.
    public func terminate() {
        pendingSubmit?.cancel()
        restartWhenExited = false
        guard let pid = processID else { return }
        killpg(pid, SIGHUP)
        view.terminate()
    }

    /// SIGKILL to the group: a process that ignored the hang-up.
    public func kill() {
        guard let pid = processID else { return }
        killpg(pid, SIGKILL)
    }

    /// Runs the launch again, ending the current process first.
    public func restart(with launch: Launch? = nil) {
        if let launch { self.launch = launch }
        if state.isRunning {
            restartWhenExited = true
            if let pid = processID { killpg(pid, SIGHUP) }
            view.terminate()
        } else {
            if state != .idle { view.feed(text: "\r\n") }
            start()
        }
    }

    private func setState(_ new: State) {
        state = new
        onStateChange?(self)
    }

    // MARK: Input

    /// Types `text` as written.
    public func send(_ text: String) {
        guard state.isRunning else { return }
        view.send(txt: text)
    }

    /// What `paste` writes to the pty: the prompt as one bracketed paste,
    /// and nothing else. Nil when the program has not turned bracketed
    /// paste on: typing the text raw would make every character a
    /// keystroke for whatever is on screen.
    ///
    /// There is never a Return. Bracketed-paste mode does not mean Claude
    /// is at its input box: a permission dialog, a plan approval or the
    /// folder-trust question is a list where Return accepts the
    /// highlighted answer. The user reads what was pasted and presses
    /// Return themselves.
    public static func pasteBytes(_ prompt: String, bracketedPaste: Bool) -> String? {
        guard bracketedPaste else { return nil }
        // The paste cannot be closed from inside: no ESC survives.
        let body = prompt.unicodeScalars.filter { $0 != "\u{1b}" && $0 != "\r" && $0 != "\n" }
            .reduce(into: "") { $0.unicodeScalars.append($1) }
        return "\u{1b}[200~\(body)\u{1b}[201~"
    }

    /// Puts one prompt into a running full-screen program (Claude) and
    /// leaves sending it to the user: waits until the program accepts
    /// pasted input, then pastes. `completion` gets false when it never
    /// did, and nothing was written.
    public func paste(
        _ prompt: String, readyTimeout: Duration = .seconds(20),
        completion: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard state.isRunning else {
            completion?(false)
            return
        }
        pendingSubmit?.cancel()
        pendingSubmit = Task { [weak self] in
            let deadline = ContinuousClock.now + readyTimeout
            while ContinuousClock.now < deadline {
                guard let self, !Task.isCancelled, self.state.isRunning else { return }
                if self.view.terminalInputStateSnapshot()?.bracketedPasteMode == true { break }
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard let self, !Task.isCancelled, self.state.isRunning else { return }
            let bracketed = self.view.terminalInputStateSnapshot()?.bracketedPasteMode == true
            guard let bytes = Self.pasteBytes(prompt, bracketedPaste: bracketed) else {
                completion?(false)
                return
            }
            self.view.send(txt: bytes)
            completion?(true)
        }
    }

    /// Drops the scrollback and asks the program to redraw (Ctrl-L).
    public func clear() {
        view.clearScrollback()
        if state.isRunning { view.send(txt: "\u{0C}") } else { view.feed(text: "\u{1b}[2J\u{1b}[H") }
    }

    /// Shows SwiftTerm's find bar.
    public func showFind() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        view.performTextFinderAction(item)
    }

    public func focus() {
        guard let window = view.window else { return }
        window.makeFirstResponder(view)
    }

    // MARK: Appearance

    public func apply(palette: TerminalPalette, font: NSFont, scrollback: Int) {
        if view.font != font { view.font = font }
        view.installColors(palette.ansi.map(\.terminalColor))
        view.nativeBackgroundColor = palette.background.nsColor
        view.nativeForegroundColor = palette.foreground.nsColor
        view.caretColor = palette.cursor.nsColor
        view.caretTextColor = palette.cursorText.nsColor
        view.selectedTextBackgroundColor = palette.selection.nsColor
        view.linkColor = palette.link.nsColor
        view.changeScrollback(scrollback)
        view.needsDisplay = true
    }

    // MARK: Reading (tests, snapshots)

    /// Everything in the buffer, scrollback included.
    public var transcript: String {
        String(data: view.getBufferAsData(), encoding: .utf8) ?? ""
    }

    /// Writes to the screen without a process: snapshot content.
    public func feed(_ text: String) {
        view.feed(text: text)
    }

    /// Sets the state without a process: snapshot content.
    func setPreviewState(_ state: State, note: String? = nil) {
        idleNote = note
        self.state = state
    }

    /// True for a canned tab of a snapshot: drawn as a picture, because
    /// an offscreen render composites a hosted AppKit view over white.
    private(set) var isPreview = false
    func markPreview() { isPreview = true }

    /// The terminal drawn at `size` over `background`.
    func previewImage(size: CGSize, background: NSColor, scale: CGFloat = 2) -> NSImage? {
        guard size.width > 1, size.height > 1,
              let rep = NSBitmapImageRep(
                  bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
              )
        else { return nil }
        rep.size = size
        view.frame = CGRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        if let context = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            background.setFill()
            CGRect(origin: .zero, size: size).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }
}

extension TerminalSession: LocalProcessTerminalViewDelegate {
    public func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    public func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        reportedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        guard let directory else { return }
        currentDirectory = URL(string: directory).flatMap { $0.isFileURL ? $0.path : nil } ?? directory
    }

    public func processTerminated(source: TerminalView, exitCode: Int32?) {
        pendingSubmit?.cancel()
        if restartWhenExited {
            restartWhenExited = false
            setState(.exited(exitCode))
            view.feed(text: "\r\n")
            start()
        } else {
            setState(.exited(exitCode))
        }
    }

    public func processFailedToStart(source: TerminalView, error: LocalProcessError) {
        setState(.failed(String(describing: error)))
    }
}
