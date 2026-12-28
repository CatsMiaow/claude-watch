// ClaudeWatch: an always-on-top panel listing the Claude Code sessions on this Mac, grouped by repository and worktree.
// It only reads (see Reader.swift), and never touches Claude Code's hooks or settings.
import AppKit

if let options = SnapshotOptions(CommandLine.arguments) { snapshot(options) }

let app = NSApplication.shared
let watcher = Watcher()
app.delegate = watcher
app.setActivationPolicy(.accessory)
app.run()
