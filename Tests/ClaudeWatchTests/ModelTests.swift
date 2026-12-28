import AppKit
import Testing
@testable import ClaudeWatch

private let wt = Place(repo: "r", root: "/r", folder: "/r-next", linked: true)
private let main = Place(repo: "r", root: "/r", folder: "/r", linked: false)

private func item(_ key: String, _ phase: Phase, alive: Bool = true) -> Item {
    Item(key: key, phase: phase, name: key, title: "", place: key, waitingFor: nil, alive: alive, background: false, remote: false)
}

private func session(_ json: String) throws -> Session { try JSONDecoder().decode(Session.self, from: Data(json.utf8)) }

@Test func repoNameComesFromTheRemote() {
    #expect(repoName(fromRemote: "git@github.com:org/web-app.git") == "web-app")
    #expect(repoName(fromRemote: "https://github.com/org/agents") == "agents")
}

@Test func onlySomePhaseChangesNotify() {
    #expect(notice(from: nil, to: .idle, waitingFor: nil) == nil)  // the first sighting
    #expect(notice(from: .busy, to: .idle, waitingFor: nil) == "Completed")
    #expect(notice(from: .busy, to: .waiting, waitingFor: "permission prompt") == "Needs input: permission prompt")
    #expect(notice(from: .busy, to: .failed, waitingFor: nil) == "Failed")
    #expect(notice(from: .waiting, to: .busy, waitingFor: nil) == nil)
    #expect(notice(from: .waiting, to: .idle, waitingFor: nil) == nil)
}

@Test func phaseOfASession() throws {
    let exited = try session(#"{"cwd":"/x","kind":"background","startedAt":1,"state":"blocked","status":"idle"}"#)
    #expect(exited.phase == .waiting && exited.pid == nil)
    let turnEnded = try session(#"{"cwd":"/x","kind":"background","startedAt":2,"pid":7,"state":"working","status":"idle"}"#)
    #expect(turnEnded.phase == .idle)  // state stays working after the turn ended
    #expect(try session(#"{"cwd":"/x","kind":"background","startedAt":3,"pid":7,"state":"working"}"#).phase == .busy)
    let live = try session(#"{"cwd":"/x","kind":"interactive","startedAt":9,"pid":42,"status":"busy"}"#)
    #expect([exited, live].sorted(by: liveFirst).map(\.startedAt) == [9, 1])  // older but exited goes below
    #expect(try session(#"{"cwd":"/x","kind":"interactive","startedAt":1,"pid":1,"status":"new to us"}"#).phase == .idle)
}

@Test func remoteControlNeedsABridge() {
    #expect(remoteControlOn(Data(#"{"bridgeSessionId":"session_01x"}"#.utf8)))
    #expect(!remoteControlOn(Data(#"{"bridgeSessionId":null}"#.utf8)))
    #expect(!remoteControlOn(Data("{}".utf8)))
    #expect(!remoteControlOn(nil))
}

@Test func headlineIsWhatNeedsAttentionFirst() {
    let first = headline(group([(main, item("a", .idle)), (main, item("b", .busy)), (wt, item("c", .waiting)), (wt, item("d", .waiting))]))
    #expect(first?.item.key == "c" && first?.folder.label == "r-next" && first?.folder.path == "/r-next")  // the worktree alone, not "r / r-next"
    #expect(headline(group([(main, item("a", .busy, alive: false)), (main, item("b", .busy))]))?.item.key == "b")  // exited is not working
    #expect(headline(group([(main, item("a", .idle))])) == nil)
}

@Test func countsLeaveOutExitedAndEmptyPhases() {
    let counts = phaseCounts([item("a", .idle), item("b", .busy), item("c", .busy, alive: false), item("d", .waiting), item("e", .idle)])
    #expect(counts.map(\.phase) == [.waiting, .busy, .idle] && counts.map(\.count) == [1, 1, 2])
}

@Test func worktreesHangOffTheirRepository() {
    let it = item("k", .busy)
    let onlyWorktree = group([(wt, it)])  // the main line stays even with no session in it
    #expect(onlyWorktree.count == 1 && onlyWorktree[0].folders.map(\.path) == ["/r", "/r-next"] && onlyWorktree[0].folders[0].items.isEmpty)
    let one = layout(onlyWorktree[0])
    #expect(one.count == 2 && one[0].item == nil && one[0].link == nil && one[1].link == .elbow && one[1].nth == 1)
    let both = group([(wt, it), (main, it), (main, it), (wt, it)])
    #expect(both[0].folders.map(\.path) == ["/r", "/r-next"] && both[0].folders.map(\.items.count) == [2, 2])
    let rows = layout(both[0])
    #expect(rows.map(\.name) == ["r", "r", "r-next", "r-next"] && rows.map(\.nth) == [1, 2, 1, 2])
    #expect(rows.map(\.link) == [nil, nil, .tee, .elbow] && rows.map(\.path) == ["/r", "/r", "/r-next", "/r-next"])
    #expect(layout(group([(main, it), (main, it)])[0]).map(\.link) == [nil, nil])  // same folder: numbered, no tree line
}

private let smallMonitor = CGSize(width: 960, height: 540)

@Test func fullScreenTightensLinesOnlyAsNeeded() {
    #expect(lineSqueeze(content: CGSize(width: 320, height: 150), lines: 5, room: smallMonitor) == 0)   // the width limits: untouched
    #expect(lineSqueeze(content: CGSize(width: 320, height: 200), lines: 10, room: smallMonitor) == 2)  // the height limits: just enough
    #expect(lineSqueeze(content: CGSize(width: 320, height: 500), lines: 20, room: smallMonitor) == 4)  // never below the glyph
    #expect(lineSqueeze(content: CGSize(width: 320, height: 500), lines: 0, room: smallMonitor) == 0)
}

@Test func fullScreenTrimsTextOnlyAsNeeded() {
    let columns: [(width: CGFloat, floor: CGFloat)] = [(180, 90), (150, 100)]
    let trim = { (width: CGFloat, height: CGFloat, lines: Int) in
        trimmedWidths(columns, content: CGSize(width: width, height: height), least: 230, lines: lines, room: smallMonitor)
    }
    #expect(trim(480, 310, 10) == [180, 150])  // the height keeps the text at twice the size anyway: untouched
    #expect(trim(540, 310, 10) == [120, 150])  // the first column gives way first
    #expect(trim(600, 310, 10) == [90, 120])   // then the next one
    #expect(trim(900, 310, 10) == [90, 100])   // never below the floors
    #expect(trim(300, 100, 2) == [180, 150])   // large enough already: a short list keeps its text
    #expect(trimmedWidths(columns, content: CGSize(width: 560, height: 310), least: 540, lines: 10, room: smallMonitor) == [160, 150])
}

@Test func fullScreenFoldsTheLongestRepositoriesFirst() {
    func at(_ repo: String, _ root: String, _ it: Item) -> (Place, Item) { (Place(repo: repo, root: root, folder: root, linked: false), it) }
    let groups = group([at("a", "/a", item("a1", .busy)), at("a", "/a", item("a2", .busy)),
                        at("b", "/1/b", item("b1", .idle)), at("b", "/2/b", item("b2", .busy)), at("b", "/3/b", item("b3", .waiting)),
                        at("c", "/c", item("c1", .idle)), at("c", "/c", item("c2", .idle)), at("d", "/d", item("d1", .busy))])
    let folds = { (height: CGFloat) in folded(groups, height: height).map { "\($0.repo)\($0.folded.count)" } }
    #expect(folds(tightHeight(groups)) == ["a0", "b0", "b0", "b0", "c0", "d0"])  // it fits: untouched
    #expect(folds(tightHeight(groups) - 1) == ["a0", "b3", "c0", "d0"])  // copies of a repository share the line
    #expect(folds(110) == ["a2", "b3", "c0", "d0"])  // equal ones fold by name, so the choice never flips
    #expect(folds(0) == ["a2", "b3", "c2", "d0"])    // a single session has nothing to fold

    let b = folded(groups, height: 0)[1], row = layout(b)
    #expect(row.count == 1 && row[0].name == "b" && row[0].item?.key == "b3" && row[0].path == "/3/b")  // the one that needs input
    #expect(phaseCounts(b.folded).map(\.count) == [1, 1, 1])
    #expect(layout(folded(groups, height: 0)[2])[0].item?.key == "c1")  // all done
    let left = group([at("e", "/1/e", item("e1", .failed, alive: false)), at("e", "/2/e", item("e2", .idle))])
    #expect(layout(folded(left, height: 0)[0])[0].item?.key == "e2")  // an exited one never stands for a live one
}

private let now = Date(timeIntervalSince1970: 1_797_927_600)
private let half = Usage(percent: 0, resetsAt: now.addingTimeInterval(3.5 * 86400), readAt: now)

@Test func weeklyUsageFromTheAnswer() {
    let answer = { (week: String) in #"{"type":"control_response","response":{"subtype":"success","response":{"rate_limits":{"five_hour":null,"seven_day":\#(week)}}}}"# }
    let week = weeklyUsage("{\"type\":\"system\"}\n" + answer(#"{"utilization":70.6,"resets_at":"2026-12-26T13:00:00.123456+00:00"}"#), readAt: now)
    #expect(week?.percent == 71 && week?.resetsAt == Date(timeIntervalSince1970: 1_798_290_000))
    #expect(weeklyUsage(answer("null"), readAt: now) == nil && weeklyUsage("", readAt: now) == nil)
    #expect(half.elapsed(at: now) == 0.5 && half.elapsed(at: now.addingTimeInterval(7 * 86400)) == 1)
}

@Test func terminalsComeFromPs() { #expect(ttyByPid()[Int(getpid())] != nil) }  // the filter for `claude -p` depends on this

@Test func longNamesAreCutToTheWidth() {
    let font = NSFont.systemFont(ofSize: 11.5)
    let cut = truncated("Review the release notes and 문서 동기화", font: font, width: 100)
    #expect(cut.hasSuffix("…") && (cut as NSString).size(withAttributes: [.font: font]).width <= 100)
    #expect(truncated("short", font: font, width: 100) == "short")
}

/// The collapsed footer widens for a bar that arrives after the panel is sized, and full screen keeps one size and one line.
@Test @MainActor func collapsedPanelKeepsItsSize() {
    _ = NSApplication.shared
    let watcher = Watcher()
    (watcher.collapsed, watcher.showSession) = (true, false)
    watcher.buildPanel()
    let sessions = group([(main, item("a", .busy)), (main, item("b", .idle))])
    watcher.render(.success(sessions))
    let bare = watcher.natural
    watcher.setUsage(Usage(percent: 0, resetsAt: Date().addingTimeInterval(86400), readAt: Date()))
    let full = watcher.natural
    #expect(full.width > bare.width && full.height == bare.height && watcher.panel.frame.width == full.width)
    watcher.changingFullScreen = true
    watcher.panel.setContentSize(NSSize(width: 960, height: 540))
    for _ in 0..<12 {
        watcher.render(.success(sessions))
        watcher.panel.layoutIfNeeded()
        watcher.panel.displayIfNeeded()
        #expect(watcher.natural == full && watcher.countLabel.frame.height < 20)
    }
}
