// Developer mode: `--snapshot <out.png>` draws the panel into an image.
// It needs no screen-recording permission and leaves the running panel alone.
import AppKit

struct SnapshotOptions {
    let path: String
    let hideSession, expanded, collapsed, fullScreen: Bool

    /// nil unless `--snapshot` is given. A missing path ends the program with the usage.
    init?(_ args: [String]) {
        guard let i = args.firstIndex(of: "--snapshot") else { return nil }
        guard i + 1 < args.count else {
            print("usage: ClaudeWatch --snapshot <out.png> [--hide-session] [--expanded] [--collapsed] [--full-screen]")
            exit(2)
        }
        path = args[i + 1]
        hideSession = args.contains("--hide-session")
        expanded = args.contains("--expanded")
        collapsed = args.contains("--collapsed")
        fullScreen = args.contains("--full-screen")
    }
}

func snapshot(_ options: SnapshotOptions) -> Never {
    NSApplication.shared.appearance = cliAppearance()  // set before the window exists, or the title keeps the system's color
    let watcher = Watcher()
    watcher.showSession = !options.hideSession
    watcher.showDetail = options.expanded
    watcher.collapsed = options.collapsed
    watcher.changingFullScreen = options.fullScreen  // lays out as in full screen without entering it
    watcher.buildPanel()
    if options.fullScreen { watcher.panel.setContentSize(NSSize(width: 960, height: 540)) }  // a small monitor
    watcher.stage.fills = true
    watcher.container.fills = true
    watcher.usage = readUsage()
    watcher.render(poll())
    // the window's frame view, so the title bar is in the picture; full screen has none
    let view = options.fullScreen ? watcher.stage : watcher.stage.superview ?? watcher.stage
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { print("snapshot failed"); exit(1) }
    view.cacheDisplay(in: view.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]),
          (try? png.write(to: URL(fileURLWithPath: options.path))) != nil else {
        print("snapshot write failed: \(options.path)")
        exit(1)
    }
    print("wrote \(options.path) (\(Int(view.frame.width))x\(Int(view.frame.height)) pt)")
    exit(0)
}
