// "Report a Problem" (the app sends nothing, and says only what it is
// allowed to) and the developer's local bug capture.

import Testing
import Foundation
import SwiftUI
@testable import CalendromeUI
import CalendromeKit

@MainActor
@Suite struct ReportTests {
    private static let facts = ReportFacts(
        appVersion: "0.4.2", build: "731", commit: "abc123def456", macOS: "26.1.0", machine: "Apple Silicon",
        screen: .budget, windowSize: CGSize(width: 1440, height: 900)
    )

    private func temporarySupport() throws -> AppSupport {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "calendrome-report-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return AppSupport(directory: directory)
    }

    private func mode(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    // MARK: The public report

    /// A store full of personal titles, a database and a Claude folder
    /// under the home directory: none of it reaches the text or the link.
    @Test func thePublicReportCarriesNothingPersonal() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.currentWeek, .tasks, .projects, .envelopes])
        await context.store.refetch()
        let home = NSHomeDirectory()
        context.endpoint.databasePath = "\(home)/Private/quince-family.db"
        context.endpoint.claudeDirectory = URL(fileURLWithPath: "\(home)/Private/planning")
        var tasks = try #require(context.store.tasks.value)
        #expect(!tasks.isEmpty)
        let secrets = ["Dentist for Marigold Quince", "Call Barnaby Thistlewood about the divorce", "Quince Family Trust"]
        for index in tasks.indices { tasks[index].title = secrets[index % 2] }
        context.store.tasks.value = tasks
        var projects = try #require(context.store.projects.value)
        for index in projects.indices { projects[index].name = secrets[2] }
        context.store.projects.value = projects
        context.toasts.error("Could not move Dentist for Marigold Quince")

        var forbidden = secrets + [home, NSUserName(), ProcessInfo.processInfo.hostName, context.store.weekStart, "quince-family", "Private"]
        if let week = context.store.week.value ?? context.store.currentWeek.value {
            forbidden += week.tasks.map(\.title) + week.goals.map(\.title) + week.calendarEvents.map(\.summary)
                + week.envelopes.map(\.title) + [week.start, week.end]
        }
        forbidden += projects.map(\.id)
        forbidden = forbidden.filter { $0.count > 2 }
        #expect(forbidden.count > 12)

        let reports = ShellServices.of(context).reports!
        let facts = reports.facts(windowSize: CGSize(width: 1280, height: 800))
        let text = ProblemReport.title(note: "") + "\n" + ProblemReport.body(note: "", facts: facts)
        let url = ProblemReport.issueURL(note: "", facts: facts).absoluteString
        let decoded = try #require(url.removingPercentEncoding)
        for word in forbidden {
            #expect(!text.contains(word), "the report names \(word)")
            #expect(!decoded.contains(word), "the link names \(word)")
        }
        #expect(!text.contains("/Users/"))
        #expect(text.contains("Screen: timeline, window 1280 x 800"))
        #expect(text.contains("macOS \(ReportFacts.macOSVersion())"))
        #expect(reports.preview(note: "") == ProblemReport.body(note: "", facts: reports.facts()))
    }

    /// A fact is a version string or a fixed word: a path or a sentence
    /// that got into one is cut down to version characters.
    @Test func factsHoldOnlyVersionCharacters() {
        let facts = ReportFacts(
            appVersion: "/Users/sam/Library 1.0", build: "12\n; rm", commit: "abc/../secret def", macOS: "26.0", machine: "Apple Silicon",
            screen: .tasks, windowSize: nil
        )
        #expect(facts.appVersion == "UserssamLibrary1.0")
        #expect(facts.build == "12rm")
        #expect(facts.commit == "abc..secretdef")
        #expect(facts.window == nil)
        #expect(ReportFacts(appVersion: nil, build: "", commit: nil, macOS: "26.0", machine: "Intel", screen: .tasks, windowSize: nil).commit == "unknown")
        #expect(ReportFacts.commit(inVersionFile: "app=0.4.2\nnode=24.24.0\ncommit=abc123def456") == "abc123def456")
        #expect(ReportFacts.commit(inVersionFile: "dev") == nil)
        #expect(facts.lines.last == "Screen: tasks")
    }

    @Test func theReportTextIsTheNoteThenTheFacts() {
        let body = ProblemReport.body(note: "  The week header overlaps.\n", facts: Self.facts)
        #expect(body == """
        The week header overlaps.

        ---
        Calendrome 0.4.2 (731), commit abc123def456
        macOS 26.1.0, Apple Silicon
        Screen: budget, window 1440 x 900
        """)
        #expect(ProblemReport.title(note: "The week header overlaps.\nMore") == "Mac app: The week header overlaps.")
        #expect(ProblemReport.title(note: "  \n") == "Mac app: problem report")
        #expect(ProblemReport.title(note: String(repeating: "a", count: 200)).count == ProblemReport.titlePrefix.count + 70)
    }

    @Test func theIssueLinkIsEncodedAndPrefilled() throws {
        let note = "Budget & plan: 50% + \"quotes\" #1 / ünïcode?\nsecond line = x"
        let url = ProblemReport.issueURL(note: note, facts: Self.facts)
        let text = url.absoluteString
        #expect(text.hasPrefix("https://github.com/mklute101/calendrome/issues/new?title=Mac%20app%3A%20"))
        let query = try #require(text.split(separator: "?", maxSplits: 1).last)
        // Nothing but unreserved characters and escapes between the separators.
        #expect(query.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-._~%&=".contains($0)) })
        #expect(query.filter { $0 == "&" }.count == 1)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.first { $0.name == "title" }?.value == ProblemReport.title(note: note))
        #expect(items.first { $0.name == "body" }?.value == ProblemReport.body(note: note, facts: Self.facts))
    }

    @Test func aLongNoteIsCutToFitTheLinkAndTheFactsStay() throws {
        let note = String(repeating: "The drag lands late — again. ", count: 2000)
        let url = ProblemReport.issueURL(note: note, facts: Self.facts)
        #expect(url.absoluteString.utf8.count <= ProblemReport.maxURLLength)
        #expect(url.absoluteString.utf8.count > ProblemReport.maxURLLength - 200)
        let body = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "body" }?.value)
        #expect(body.contains(ProblemReport.cutMarker))
        for line in Self.facts.lines { #expect(body.contains(line)) }
        // A short note is not touched.
        let short = ProblemReport.issueURL(note: "short", facts: Self.facts).absoluteString
        #expect(!short.contains("cut%20to%20fit"))
    }

    /// Both buttons hand the same text to the machine; nothing else leaves.
    @Test func theSheetOpensTheBrowserOrFillsThePasteboard() throws {
        let context = try AppContext.fixtures()
        let reports = ShellServices.of(context).reports!
        var opened: [URL] = []
        var copied: [String] = []
        var revealed: [URL] = []
        reports.io = ReportIO(open: { opened.append($0) }, copy: { copied.append($0) }, reveal: { revealed += $0 })
        #expect(context.commands.perform("help.report"))
        #expect(reports.sheetPresented)
        reports.openIssue(note: "It broke", screenshot: false)
        #expect(!reports.sheetPresented)
        #expect(opened.count == 1)
        #expect(opened[0].absoluteString.hasPrefix(ProblemReport.newIssueURL + "?title=Mac%20app%3A%20It%20broke&body=It%20broke"))
        #expect(revealed.isEmpty)
        reports.openSheet()
        reports.copyReport(note: "It broke")
        #expect(copied == ["Mac app: It broke\n\n\(reports.preview(note: "It broke"))\n"])
        #expect(opened.count == 1)
    }

    // MARK: Developer mode

    @Test func developerModeIsOffByDefaultAndItsCommandsDoNotExist() throws {
        let context = try AppContext.fixtures()
        let reports = ShellServices.of(context).reports!
        #expect(!reports.developerMode)
        #expect(!reports.developerForced)
        for id in ShellFeature.developerCommandIDs { #expect(context.commands.command(id) == nil) }
        #expect(!context.commands.commands(in: .help).contains { $0.id.hasPrefix("developer.") })
        #expect(context.commands.search("capture bug").isEmpty)
        #expect(context.commands.search("reports folder").isEmpty)
        #expect(!context.commands.perform("developer.capture"))

        // Off: asking anyway opens nothing and writes nothing.
        let support = try temporarySupport()
        reports.support = support
        reports.beginCapture()
        #expect(!reports.capturePromptOpen)
        #expect(reports.saveCapture(note: "nope") == nil)
        #expect(!FileManager.default.fileExists(atPath: BugReportWriter.directory(in: support).path))
    }

    @Test func turningDeveloperModeOnAddsTheCommandsAndOffRemovesThem() throws {
        let context = try AppContext.fixtures()
        let reports = ShellServices.of(context).reports!
        reports.setDeveloperMode(true)
        #expect(context.prefs.bool(DeveloperMode.prefKey))
        #expect(context.commands.commands(in: .help).suffix(2).map(\.id) == ShellFeature.developerCommandIDs)
        #expect(context.commands.search("capture bug").map(\.id) == ["developer.capture"])
        #expect(context.commands.perform("developer.capture"))
        #expect(reports.capturePromptOpen)
        reports.cancelCapture()
        #expect(!reports.capturePromptOpen)
        // The shortcuts stay unique with the developer commands in.
        var seen: Set<String> = []
        for command in context.commands.commands {
            guard let shortcut = command.shortcut else { continue }
            #expect(seen.insert("\(shortcut.modifiers.rawValue) \(shortcut.key.character)").inserted, "\(command.id)")
        }
        reports.setDeveloperMode(false)
        #expect(!context.prefs.bool(DeveloperMode.prefKey))
        for id in ShellFeature.developerCommandIDs { #expect(context.commands.command(id) == nil) }
    }

    @Test func theEnvironmentSwitchesDeveloperModeOnForOneLaunch() throws {
        let options = LaunchOptions(environment: [DeveloperMode.environmentKey: "1"])
        let context = try AppContext.fixtures(options: options)
        let reports = ShellServices.of(context).reports!
        #expect(reports.developerMode && reports.developerForced)
        #expect(context.commands.command("developer.capture") != nil)
        reports.setDeveloperMode(false)
        #expect(reports.developerMode)
        #expect(!context.prefs.bool(DeveloperMode.prefKey))
        #expect(!DeveloperMode.forced(by: [DeveloperMode.environmentKey: "0"]))
    }

    /// The folder: four files, 0700/0600, and one index line per report.
    @Test func aCaptureWritesTheFolderAndTheIndexLine() async throws {
        let context = try AppContext.fixtures()
        await context.store.load([.currentWeek, .tasks])
        await context.store.refetch()
        let support = try temporarySupport()
        defer { try? FileManager.default.removeItem(at: support.directory) }
        let reports = ShellServices.of(context).reports!
        reports.support = support
        var revealed: [URL] = []
        reports.io = ReportIO(open: { _ in }, copy: { _ in }, reveal: { revealed += $0 })
        reports.setDeveloperMode(true)
        context.toasts.error("Could not reach the server")
        AppLog.debug("report test: a line for recent.log")

        let at = Date(timeIntervalSince1970: 1798123800)
        reports.beginCapture()
        let folder = try #require(reports.saveCapture(note: "Drag lands an hour late!", at: at))
        #expect(!reports.capturePromptOpen)
        #expect(folder.lastPathComponent == "20261224T145000Z-drag-lands-an-hour-late")
        #expect(folder.deletingLastPathComponent().path == support.directory.appending(path: "reports").path)
        #expect(try mode(folder) == 0o700)
        #expect(try mode(folder.deletingLastPathComponent()) == 0o700)
        // No window in a test: everything but the picture.
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(names == ["recent.log", "report.md", "state.json"])
        for name in names { #expect(try mode(folder.appending(path: name)) == 0o600) }

        let markdown = try String(contentsOf: folder.appending(path: "report.md"), encoding: .utf8)
        #expect(markdown.hasPrefix("# Drag lands an hour late!\n"))
        for line in reports.facts().lines { #expect(markdown.contains(line)) }
        #expect(markdown.contains("Last error shown: Could not reach the server"))

        let state = try JSONDecoder().decode(DeveloperState.self, from: Data(contentsOf: folder.appending(path: "state.json")))
        #expect(state.note == "Drag lands an hour late!")
        #expect(state.route == "timeline")
        #expect(state.week == context.store.weekStart)
        #expect(state.categoryView == "work")
        #expect(state.viewMode == context.store.viewMode.rawValue)
        #expect(state.layout.terminalWidth == context.layout.terminalWidth)
        #expect(state.server.endpoint == context.endpoint.baseURL.absoluteString)
        #expect(state.server.ownership == "none")
        #expect(state.lastError == "Could not reach the server")
        let tasks = try #require(state.payloads["tasks"])
        #expect(tasks.loaded && tasks.counts["tasks"] == context.store.tasks.value?.count)
        #expect(tasks.ids["tasks"] == context.store.tasks.value?.map { String($0.id) })
        #expect(state.payloads["week"]?.counts["placements"] == context.store.week.value?.placements.count)
        #expect(state.payloads["wrapped"]?.loaded == false)

        let log = try String(contentsOf: folder.appending(path: "recent.log"), encoding: .utf8)
        #expect(log.contains("report test: a line for recent.log"))

        // A second report in the same second gets its own folder and line.
        reports.beginCapture()
        let second = try #require(reports.saveCapture(note: "Drag lands an hour late!", at: at))
        #expect(second.lastPathComponent == "20261224T145000Z-drag-lands-an-hour-late-2")
        reports.beginCapture()
        let empty = try #require(reports.saveCapture(note: "", at: at.addingTimeInterval(1)))
        #expect(empty.lastPathComponent == "20261224T145001Z-report")

        let index = folder.deletingLastPathComponent().appending(path: "index.jsonl")
        #expect(try mode(index) == 0o600)
        let lines = try String(contentsOf: index, encoding: .utf8).split(separator: "\n")
            .map { try JSONDecoder().decode(ReportIndexLine.self, from: Data($0.utf8)) }
        #expect(lines.map(\.folder) == [folder, second, empty].map(\.lastPathComponent))
        #expect(lines[0] == ReportIndexLine(
            timestamp: "2026-12-24T14:50:00Z", note: "Drag lands an hour late!", folder: folder.lastPathComponent,
            commit: reports.facts().commit
        ))

        // The toast: Reveal shows the folder, Send to Claude hands the prompt over unsent.
        let toast = try #require(context.toasts.toasts.last)
        #expect(toast.message == "Saved bug report")
        #expect(toast.actions.map(\.title) == ["Reveal", "Send to Claude"])
        context.toasts.perform(toast.actions[0].id, on: toast.id)
        #expect(revealed == [empty])
        #expect(!context.toasts.toasts.contains { $0.id == toast.id })
        #expect(BugReportWriter.claudePrompt(folder: folder) ==
            "A bug report from the Calendrome Mac app is at \(folder.path). Read report.md, state.json and window.png, find the cause in the calendrome repo and propose a fix.")
    }

    @Test func slugsAndStamps() {
        #expect(BugReportWriter.slug("Budget: 50% over?! (again)") == "budget-50-over-again")
        #expect(BugReportWriter.slug("../../etc/passwd") == "etc-passwd")
        #expect(BugReportWriter.slug("   ") == "report")
        #expect(BugReportWriter.slug(String(repeating: "word ", count: 30)).count <= 40)
        #expect(BugReportWriter.stamp(Date(timeIntervalSince1970: 0)) == "19700101T000000Z")
    }

    /// Send to Claude types the prompt into the pane and presses nothing.
    @Test func sendToClaudeNeverSubmits() throws {
        let context = try AppContext.fixtures(registersFeatures: false)
        ShellFeature.register(in: context)
        let bridge = try #require(context.terminal as? PendingTerminalBridge)
        let folder = URL(fileURLWithPath: "/tmp/reports/20261224T145000Z-report")
        ShellServices.of(context).reports.sendToClaude(folder)
        #expect(bridge.requests == [.send(BugReportWriter.claudePrompt(folder: folder))])
        #expect(!BugReportWriter.claudePrompt(folder: folder).contains("\n"))
    }

    @Test func theLogRingKeepsTheLastLines() {
        let ring = LogRing(capacity: 3) { Date(timeIntervalSince1970: 0) }
        for index in 1...5 { ring.append("line \(index)") }
        #expect(ring.lines == ["1970-01-01T00:00:00Z line 3", "1970-01-01T00:00:00Z line 4", "1970-01-01T00:00:00Z line 5"])
    }

    @Test func thePrivacyLineIsInTheAboutPanel() {
        let credits = ShellFeature.aboutOptions[.credits] as? NSAttributedString
        #expect(credits?.string == "Calendrome keeps your schedule on this Mac and sends nothing to its developer.")
    }
}
