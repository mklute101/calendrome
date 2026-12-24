// No React source: how a session's process is described and launched.
// Shell quoting, the user's login shell, the pty environment, and the
// login-shell probe that finds `claude` (a GUI app does not inherit the
// PATH a terminal has).

import Foundation

/// Single-quote escaping for a shell line, in the grammar of the shell
/// that will read it.
public enum ShellQuote {
    /// Characters that never need quoting.
    private static let safe = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-+=:,./@%")

    /// - Parameter flavor: the shell the line runs under. POSIX shells
    ///   close the quote around an escaped apostrophe (`'\''`). fish
    ///   reads `\'` and `\\` *inside* single quotes, so the POSIX idiom
    ///   there ends the string early and lets `(...)` in a title run.
    public static func quote(_ word: String, for flavor: LoginShell.Flavor = .zsh) -> String {
        guard !word.isEmpty else { return "''" }
        if word.unicodeScalars.allSatisfy(safe.contains) { return word }
        switch flavor {
        case .fish:
            let escaped = word
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "'", with: "\\'")
            return "'" + escaped + "'"
        case .zsh, .bash, .other:
            return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
    }

    public static func join(_ words: [String], for flavor: LoginShell.Flavor = .zsh) -> String {
        words.map { quote($0, for: flavor) }.joined(separator: " ")
    }
}

/// The shell sessions run under.
public struct LoginShell: Sendable, Hashable {
    public enum Flavor: String, Sendable, Hashable {
        case zsh, bash, fish, other
    }

    public var path: String

    public init(path: String) {
        self.path = path
    }

    public var name: String { (path as NSString).lastPathComponent }

    public var flavor: Flavor {
        Flavor(rawValue: name) ?? .other
    }

    /// The program that runs a command line. zsh, bash and fish run
    /// their own; any other login shell (tcsh rejects `-l -c`, nushell
    /// has its own quoting) hands the line to `/bin/sh`, whose grammar
    /// is the one the line is quoted for.
    public func executable(running line: String?) -> String {
        guard let line, !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, flavor == .other else { return path }
        return "/bin/sh"
    }

    /// The account's shell (the password database), then `$SHELL`, then zsh.
    public static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> LoginShell {
        if let entry = getpwuid(getuid()), let raw = entry.pointee.pw_shell {
            let path = String(cString: raw)
            if FileManager.default.isExecutableFile(atPath: path) { return LoginShell(path: path) }
        }
        return resolve(shellVariable: environment["SHELL"])
    }

    /// `$SHELL` when it is an executable, else `/bin/zsh`.
    public static func resolve(shellVariable: String?, isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)) -> LoginShell {
        if let shellVariable, !shellVariable.isEmpty, isExecutable(shellVariable) {
            return LoginShell(path: shellVariable)
        }
        return LoginShell(path: "/bin/zsh")
    }

    /// The arguments for a pty session. No line: an interactive login
    /// shell. A line: a login, interactive shell that replaces itself
    /// with it, so the user's profile and rc files set PATH first.
    public func arguments(running line: String?) -> [String] {
        guard let line, !line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return ["-l"] }
        switch flavor {
        case .zsh, .bash, .fish: return ["-l", "-i", "-c", line]
        case .other: return ["-l", "-c", line]
        }
    }

    /// The arguments for the non-interactive environment probe.
    public func probeArguments(script: String) -> [String] {
        switch flavor {
        case .zsh, .bash, .fish: ["-l", "-i", "-c", script]
        case .other: ["-l", "-c", script]
        }
    }
}

/// The environment a session's pty starts with.
public enum TerminalEnvironment {
    public static let termName = "xterm-256color"
    public static let programName = "Calendrome"

    /// Marks of an enclosing Claude Code session. A `claude` started in
    /// the pane is its own session, never a child of whatever launched
    /// the app.
    static let inheritedSessionKeys: Set<String> = [
        "CLAUDECODE", "CLAUDE_PID", "CLAUDE_EFFORT",
        "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_SSE_PORT", "CLAUDE_CODE_SESSION_ID",
        "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_CHILD_NOTES_DIR", "CLAUDE_CODE_EXECPATH",
        "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN",
        "CLAUDE_CODE_SESSION_ATTENDED", "CLAUDE_CODE_STARTER_READS_FOLDER_SETTINGS",
    ]

    /// The app's own switches: they configure this process, not the shell.
    static let appKeys: Set<String> = [
        "CALENDROME_APP_NOW", "CALENDROME_DEBUG", "CALENDROME_TERMINAL_AUTORUN", "CALENDROME_FIXTURES",
    ]

    /// - Parameters:
    ///   - base: the app's environment.
    ///   - localeIdentifier: `en_US`; gives `LANG` when the base has none.
    public static func build(
        base: [String: String],
        shell: LoginShell,
        localeIdentifier: String = Locale.current.identifier,
        version: String? = nil
    ) -> [String: String] {
        var env = base.filter { key, _ in
            !inheritedSessionKeys.contains(key) && !appKeys.contains(key)
        }
        env["TERM"] = termName
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = programName
        if let version { env["TERM_PROGRAM_VERSION"] = version } else { env["TERM_PROGRAM_VERSION"] = nil }
        env["SHELL"] = shell.path
        if env["HOME"] == nil { env["HOME"] = NSHomeDirectory() }
        if env["USER"] == nil { env["USER"] = NSUserName() }
        if env["LOGNAME"] == nil { env["LOGNAME"] = env["USER"] }
        if env["PATH"] == nil { env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin" }
        // A UTF-8 locale, or every non-ASCII glyph Claude draws is mangled.
        let hasUTF8 = [env["LC_ALL"], env["LC_CTYPE"], env["LANG"]]
            .compactMap { $0 }
            .first { !$0.isEmpty }
            .map { $0.uppercased().contains("UTF-8") || $0.uppercased().contains("UTF8") } ?? false
        if !hasUTF8 {
            env["LANG"] = lang(for: localeIdentifier)
            env["LC_ALL"] = nil
            env["LC_CTYPE"] = nil
        }
        return env
    }

    /// `en_US` to `en_US.UTF-8`; anything that is not `ll_CC` is `en_US.UTF-8`.
    public static func lang(for localeIdentifier: String) -> String {
        let head = localeIdentifier.split(separator: "@").first.map(String.init) ?? ""
        let parts = head.replacingOccurrences(of: "-", with: "_").split(separator: "_").map(String.init)
        guard parts.count >= 2,
              let language = parts.first, (2...3).contains(language.count), language.allSatisfy(\.isLetter),
              let region = parts.last, region.count == 2, region.allSatisfy(\.isLetter)
        else { return "en_US.UTF-8" }
        return "\(language.lowercased())_\(region.uppercased()).UTF-8"
    }

    /// `KEY=value` strings, sorted: what `forkpty` takes.
    public static func list(_ environment: [String: String]) -> [String] {
        environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
    }
}

/// What the user's login shell knows: its environment, and where a
/// command lives on its PATH.
public struct ShellProbe: Sendable, Hashable {
    public var environment: [String: String]

    public init(environment: [String: String]) {
        self.environment = environment
    }

    public var path: [String] {
        (environment["PATH"] ?? "").split(separator: ":").map(String.init)
    }

    static let marker = "__CALENDROME_ENV__"

    /// Prints the environment, NUL-separated, between two markers, so
    /// whatever the rc files echo is ignored.
    static var script: String {
        "printf '%s' '\(marker)'; /usr/bin/env -0; printf '%s' '\(marker)'"
    }

    /// The environment between the markers; nil when they are missing.
    public static func parse(_ output: Data) -> ShellProbe? {
        let mark = Data(marker.utf8)
        guard let first = output.range(of: mark),
              let last = output.range(of: mark, options: .backwards),
              first.upperBound <= last.lowerBound
        else { return nil }
        var environment: [String: String] = [:]
        for entry in output[first.upperBound..<last.lowerBound].split(separator: 0) {
            guard let text = String(data: Data(entry), encoding: .utf8),
                  let equals = text.firstIndex(of: "=")
            else { continue }
            environment[String(text[..<equals])] = String(text[text.index(after: equals)...])
        }
        return environment.isEmpty ? nil : ShellProbe(environment: environment)
    }

    /// The first word of a command line: `claude --model x` is `claude`.
    public static func executableWord(of commandLine: String) -> String? {
        var word = ""
        var quote: Character?
        for character in commandLine.trimmingCharacters(in: .whitespaces) {
            if let open = quote {
                if character == open { quote = nil } else { word.append(character) }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if character == " " || character == "\t" {
                break
            } else {
                word.append(character)
            }
        }
        return word.isEmpty ? nil : word
    }

    /// Where `command` resolves: itself when it is a path, else the first
    /// PATH directory holding an executable of that name.
    public func resolve(
        _ command: String,
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        if command.contains("/") {
            let expanded = (command as NSString).expandingTildeInPath
            return isExecutable(expanded) ? expanded : nil
        }
        for directory in path where !directory.isEmpty {
            let candidate = (directory as NSString).appendingPathComponent(command)
            if isExecutable(candidate) { return candidate }
        }
        return nil
    }

    /// Runs the login shell once, off the main thread, and reads its
    /// environment. Nil when the shell does not answer in `timeout`.
    public static func capture(
        shell: LoginShell,
        base: [String: String] = ProcessInfo.processInfo.environment,
        timeout: TimeInterval = 6
    ) async -> ShellProbe? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: captureBlocking(shell: shell, base: base, timeout: timeout))
            }
        }
    }

    static func captureBlocking(shell: LoginShell, base: [String: String], timeout: TimeInterval) -> ShellProbe? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell.executable(running: script))
        process.arguments = shell.probeArguments(script: script)
        process.environment = TerminalEnvironment.build(base: base, shell: shell)
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { return nil }

        let done = DispatchSemaphore(value: 0)
        let collected = Collected()
        DispatchQueue.global(qos: .userInitiated).async {
            collected.set(pipe.fileHandleForReading.readDataToEndOfFile())
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 1)
            return nil
        }
        process.waitUntilExit()
        return parse(collected.get())
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }
}
