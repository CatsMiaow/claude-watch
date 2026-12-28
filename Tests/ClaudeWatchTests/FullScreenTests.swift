import AppKit
import Testing
@testable import ClaudeWatch

private func sessions(_ count: Int, repo: (Int) -> String) -> [Group] {
    group((0..<count).map { i in
        (Place(repo: repo(i), root: "/\(i)", folder: "/\(i)", linked: false),
         Item(key: "\(i)", phase: i == 8 ? .waiting : .busy, name: "a fairly long session name \(i)", title: "the topic of session \(i), in some more words",
              place: "", waitingFor: "permission prompt", alive: true, background: i == 3, remote: i == 4))
    })
}

/// A panel off the screen, laid out as in full screen on a small monitor.
@MainActor private func panel(_ groups: [Group], session: Bool, detail: Bool) -> Watcher {
    _ = NSApplication.shared
    let w = Watcher()
    (w.showSession, w.showDetail, w.collapsed) = (session, detail, false)
    w.buildPanel()
    w.draw(groups)
    w.fit()
    return w
}
@MainActor private func enterFullScreen(_ w: Watcher) {
    w.windowWillEnterFullScreen(Notification(name: NSWindow.willEnterFullScreenNotification))
    w.panel.setContentSize(NSSize(width: 960, height: 540))
    w.fit()
}

@MainActor @Test(arguments: [(true, true), (true, false), (false, true), (false, false)])
func fullScreenKeepsItsScaleAndGivesThePanelBack(session: Bool, detail: Bool) {
    for groups in [sessions(4) { "repo\($0)" }, sessions(9) { "repo\($0)" }, sessions(16) { $0 < 10 ? "shop" : "repo\($0)" }] {
        let w = panel(groups, session: session, detail: detail)
        let size = w.stage.frame.size, lines = w.list?.numberOfRows
        enterFullScreen(w)
        let scaled = w.stage.bounds.size
        for _ in 0..<3 { w.fit(); #expect(w.stage.bounds.size == scaled) }  // a usage read or a failed refresh
        w.draw(groups); w.fit()
        #expect(w.stage.bounds.size == scaled)
        #expect(w.stage.frame.width / scaled.width >= foldScale - 0.01)

        w.countLabel.stringValue = "Refresh failed"
        w.floatAgain()
        #expect(w.countLabel.stringValue == "Refresh failed")
        w.countLabel.stringValue = ""
        w.fit()
        #expect(w.stage.frame.size == size && w.stage.bounds.size == size && w.list?.numberOfRows == lines)
    }
}

@MainActor @Test func fewSessionsGetASecondLine() {
    for (count, lines, columns) in [(6, 6 * 2 + 5, 4), (7, 7 + 6, 5)] {  // a seventh repository would make the text too small
        let w = panel(sessions(count) { "repo\($0)" }, session: true, detail: true)
        enterFullScreen(w)
        #expect(w.list?.numberOfRows == lines && w.list?.numberOfColumns == columns)
    }
    let w = panel(sessions(6) { "repo\($0)" }, session: false, detail: true)
    enterFullScreen(w)
    #expect(w.list?.numberOfRows == 6 + 5)  // no names, no second lines
}

@MainActor @Test func aWideFooterNeverTrimsTheText() {
    let w = panel(sessions(9) { "repo\($0)" }, session: true, detail: false)
    let width = w.list?.fittingSize.width ?? 0
    w.countLabel.stringValue = String(repeating: "Refresh failed ", count: 20)
    enterFullScreen(w)
    #expect(w.natural.width > width + 24)  // the footer is what limits the scale
    #expect(w.list?.cell(atColumnIndex: 3, rowIndex: 0).contentView?.fittingSize.width ?? 0 > 140)
}

@MainActor @Test(arguments: [false, true])
func theSameSessionsKeepTheirRows(fullScreen: Bool) {
    let empty = Watcher()
    empty.buildPanel()
    empty.render(.success([]))
    #expect(empty.listHost.subviews.count == 1)  // the first refresh always draws, here "No sessions running"

    // names only, so the footer sets the width; full screen folds the shop
    let groups = sessions(16) { $0 < 10 ? "shop" : "repo\($0)" }
    let w = panel(groups, session: false, detail: false)
    if fullScreen { enterFullScreen(w) }
    w.render(.success(groups))
    let rows = w.list
    w.render(.success(groups))
    #expect(w.list === rows)

    let usage = Usage(percent: 42, resetsAt: Date(timeIntervalSinceNow: 86400), readAt: Date())
    for change in [{ w.setUsage(usage) }, { w.render(.failure(CocoaError(.fileNoSuchFile))) }] {
        let width = w.natural.width
        change()  // the footer grows, and the size follows it
        #expect(w.natural.width > width)
        let size = w.natural, rows = w.list
        change()  // the same again
        #expect(w.list === rows)
        w.fit()
        #expect(abs(w.natural.width - size.width) <= 1 && abs(w.natural.height - size.height) <= 1)  // 1: the rounding of a 1x display
    }
    #expect(!w.countLabel.stringValue.isEmpty)
    w.render(.success(groups))
    #expect(w.countLabel.stringValue.isEmpty)

    let before = w.list
    w.render(.success(sessions(15) { "repo\($0)" }))
    #expect(w.list !== before)
}
