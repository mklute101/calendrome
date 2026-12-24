// calendrome-snap: renders a registered view, or the whole main window,
// to a PNG. No server is needed: the default data is the recorded fixtures.
//
//   swift run calendrome-snap --list
//   swift run calendrome-snap --view window --appearance dark --size 1440x900 --out x.png
//   swift run calendrome-snap --view timeline --fixture rare --out y.png
//   swift run calendrome-snap --all --out-dir shots/
//   swift run calendrome-snap --view window --live http://127.0.0.1:3851 --out z.png

import AppKit
import CalendromeKit
import CalendromeUI

func fail(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("calendrome-snap: \(message)\n".utf8))
    exit(code)
}

let usage = """
usage: calendrome-snap --view <name> --out <file.png> [options]
       calendrome-snap --all --out-dir <dir> [options]
       calendrome-snap --list

  --fixture <set>        demo (default), after-writes, rare, empty, lossy
  --live <url>           a sandbox server instead of fixtures (never port 3737)
  --appearance <a>       light (default), dark, or both (writes -light / -dark files)
  --size <W>x<H>         canvas in points (default: the entry's own)
  --scale <n>            pixels per point (default 2)
  --settle <seconds>     wait before the picture (default 0.35)
  --week <YYYY-MM-DD>    any day of the week to show (default: the clock's week)
  --now <ISO timestamp>  the frozen clock (default 2026-10-16T12:45:00Z)
  --category <work|all>  the category view (default work)
"""

var request = SnapshotRequest()
var viewName: String?
var outPath: String?
var outDirectory: String?
var all = false
var list = false
var appearances: [ThemeScheme] = [.light]

var arguments = Array(CommandLine.arguments.dropFirst())
@MainActor func next(_ flag: String) -> String {
    guard !arguments.isEmpty else { fail("\(flag) needs a value\n\(usage)") }
    return arguments.removeFirst()
}
while !arguments.isEmpty {
    let flag = arguments.removeFirst()
    switch flag {
    case "--list": list = true
    case "--all": all = true
    case "--view": viewName = next(flag)
    case "--out": outPath = next(flag)
    case "--out-dir": outDirectory = next(flag)
    case "--fixture":
        let set = next(flag)
        request.source = .fixtures(set == "week" ? FixtureTransport.defaultSet : set)
    case "--live":
        guard let url = URL(string: next(flag)) else { fail("--live needs a URL") }
        request.source = .live(url)
    case "--appearance":
        switch next(flag) {
        case "light": appearances = [.light]
        case "dark": appearances = [.dark]
        case "both": appearances = [.light, .dark]
        default: fail("--appearance is light, dark or both")
        }
    case "--size":
        guard let size = LaunchOptions.parseSize(next(flag)) else { fail("--size is <W>x<H>") }
        request.size = size
    case "--scale": request.scale = Double(next(flag)) ?? 2
    case "--settle": request.settle = Double(next(flag)) ?? request.settle
    case "--week": request.week = next(flag)
    case "--now":
        guard let date = ViewerZone.current.date(next(flag)) else { fail("--now needs an ISO timestamp") }
        request.now = date
    case "--category": request.category = CategoryView(rawValue: next(flag))
    case "--help", "-h":
        print(usage)
        exit(0)
    default: fail("unknown option \(flag)\n\(usage)")
    }
}

// No Dock icon, no menu bar: nothing shows on screen.
NSApplication.shared.setActivationPolicy(.prohibited)

if list {
    for entry in SnapshotRegistry.entries {
        let size = "\(Int(entry.size.width))x\(Int(entry.size.height))"
        print("\(entry.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(size.padding(toLength: 10, withPad: " ", startingAt: 0)) \(entry.summary)")
    }
    exit(0)
}

@MainActor func write(_ entry: SnapshotEntry, to path: String) async {
    for appearance in appearances {
        var one = request
        one.appearance = appearance
        var target = path
        if appearances.count > 1 {
            let url = URL(fileURLWithPath: path)
            target = url.deletingPathExtension().path + "-\(appearance.rawValue).png"
        }
        do {
            let data = try await SnapshotRunner.render(entry, one)
            let url = URL(fileURLWithPath: target)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            print("\(entry.name) -> \(target) (\(data.count) bytes)")
        } catch {
            fail("\(entry.name): \(error)", code: 1)
        }
    }
}

if all {
    guard let outDirectory else { fail("--all needs --out-dir") }
    for entry in SnapshotRegistry.entries {
        let file = entry.name.replacingOccurrences(of: "/", with: "-") + ".png"
        await write(entry, to: (outDirectory as NSString).appendingPathComponent(file))
    }
    exit(0)
}

guard let viewName, let outPath else { fail(usage) }
guard let entry = SnapshotRegistry.entry(named: viewName) else {
    fail("no view named '\(viewName)'. Known: \(SnapshotRegistry.entries.map(\.name).joined(separator: ", "))")
}
await write(entry, to: outPath)
exit(0)
