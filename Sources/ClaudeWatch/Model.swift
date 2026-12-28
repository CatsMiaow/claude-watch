// Session data types and the pure logic that turns sessions into panel rows. Covered by ModelTests.
import Foundation

enum Phase: String {
    case busy, waiting, idle, failed, stopped

    /// The words and glyphs of the CLI's agent view.
    var word: String {
        switch self {
        case .busy: String(localized: "Working")
        case .waiting: String(localized: "Needs input")
        case .idle: String(localized: "Completed")
        case .failed: String(localized: "Failed")
        case .stopped: String(localized: "Stopped")
        }
    }
    var glyph: String { self == .busy ? "✽" : "✻" }
}

/// One entry of `claude agents --json`.
struct Session: Decodable {
    let cwd: String
    let kind: String
    let startedAt: Double
    let sessionId: String?
    let name: String?
    let pid: Int?            // present while the process is alive
    let status: String?      // busy | waiting | idle, while the process is alive
    let waitingFor: String?
    let state: String?       // background only: working | blocked | done | failed | stopped

    var key: String { sessionId ?? "\(cwd)#\(startedAt)" }
    var phase: Phase {
        // a background state can stay "working" after the turn ends, so a live process's status wins
        if kind == "background", pid == nil || status == nil, let state {
            return ["working": .busy, "blocked": .waiting, "failed": .failed, "stopped": .stopped][state] ?? .idle
        }
        return status.flatMap(Phase.init) ?? .idle
    }
}

/// root: the main worktree (or the cwd outside git); folder: the worktree the session runs in.
struct Place { let repo, root, folder: String; let linked: Bool }
/// A session as the panel shows it. title: its topic; place: the repository, and the worktree if it runs in one.
struct Item: Equatable {
    let key: String
    let phase: Phase
    let name, title, place: String
    let waitingFor: String?
    let alive, background, remote: Bool
}
struct Folder: Equatable { let path, label: String; let linked: Bool; var branch = ""; var items: [Item] = [] }
/// folded: the sessions that full screen shows as one line, empty when each has its own.
struct Group: Equatable { let repo, root: String; var folders: [Folder]; var folded: [Item] = [] }
enum Link { case tee, elbow }
/// One panel line. `nth`: its place among the folder's sessions, shown as a number from the second on.
struct RowSpec { let item: Item?; let name, path, branch: String; let nth: Int; var link: Link? }

func baseName(_ path: String) -> String { (path as NSString).lastPathComponent }

/// What a session waits for. An unknown value shows as the CLI words it.
func reason(_ waitingFor: String?) -> String? {
    waitingFor.map { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
}

func repoName(fromRemote url: String) -> String {
    let last = url.split(whereSeparator: { $0 == "/" || $0 == ":" }).last.map(String.init) ?? url
    return last.hasSuffix(".git") ? String(last.dropLast(4)) : last
}

/// Remote Control is on while the session file holds a bridgeSessionId; disconnecting sets it to null.
func remoteControlOn(_ sessionFile: Data?) -> Bool {
    guard let sessionFile,
          let session = try? JSONSerialization.jsonObject(with: sessionFile) as? [String: Any] else { return false }
    return (session["bridgeSessionId"] as? String).map { !$0.isEmpty } ?? false
}

/// The one session a collapsed panel shows, with its folder: the first live waiting session, else the first live busy one.
func headline(_ groups: [Group]) -> (folder: Folder, item: Item)? {
    let live = groups.flatMap { g in g.folders.flatMap { f in f.items.map { (folder: f, item: $0) } } }.filter(\.item.alive)
    return live.first { $0.item.phase == .waiting } ?? live.first { $0.item.phase == .busy }
}

/// Live session count per phase, in the collapsed footer's order; phases with none are left out.
func phaseCounts(_ items: [Item]) -> [(phase: Phase, count: Int)] {
    [Phase.waiting, .busy, .idle].map { p in (p, items.filter { $0.alive && $0.phase == p }.count) }.filter { $0.1 > 0 }
}

/// Text for a phase change worth a notification, nil otherwise (including the first sighting).
func notice(from old: Phase?, to new: Phase, waitingFor: String?) -> String? {
    guard let old, old != new else { return nil }
    switch new {
    case .waiting: return new.word + (reason(waitingFor).map { ": \($0)" } ?? "")
    case .failed: return new.word
    case .idle where old == .busy: return new.word
    default: return nil
    }
}

/// Sessions with a live process come first, so a left-behind background entry never takes a folder's head line.
func liveFirst(_ a: Session, _ b: Session) -> Bool {
    (a.pid == nil ? 1 : 0, a.startedAt) < (b.pid == nil ? 1 : 0, b.startedAt)
}

/// A linked worktree always sits under its main worktree's line, even when the main one has no session.
func group(_ entries: [(Place, Item)]) -> [Group] {
    var groups: [String: Group] = [:]
    for (p, item) in entries {
        var g = groups[p.root] ?? Group(repo: p.repo, root: p.root, folders: [])
        if p.linked && !g.folders.contains(where: { $0.path == p.root }) {
            g.folders.append(Folder(path: p.root, label: p.repo, linked: false))
        }
        if let i = g.folders.firstIndex(where: { $0.path == p.folder }) {
            g.folders[i].items.append(item)
        } else {
            let label = p.linked ? baseName(p.folder) : p.repo
            g.folders.append(Folder(path: p.folder, label: label, linked: p.linked, items: [item]))
        }
        groups[p.root] = g
    }
    return groups.values.sorted { ($0.repo, $0.root) < ($1.repo, $1.root) }.map { g in
        var g = g
        g.folders.sort { ($0.linked ? 1 : 0, $0.path) < ($1.linked ? 1 : 0, $1.path) }
        return g
    }
}

/// Worktree lines hang off the group's first line with a rounded tree line; the last one closes it.
/// More sessions in the main folder stay at its level, told apart by their number rather than a tree line.
func layout(_ g: Group) -> [RowSpec] {
    var rows: [RowSpec] = []
    for f in g.folders {
        let items: [Item?] = f.items.isEmpty ? [nil] : f.items
        for (i, it) in items.enumerated() {
            rows.append(RowSpec(item: it, name: f.label, path: f.path, branch: f.branch, nth: i + 1,
                                link: f.linked ? .tee : nil))
        }
    }
    if let last = rows.lastIndex(where: { $0.link != nil }) { rows[last].link = .elbow }
    return rows
}

/// The weekly plan limit, as of `readAt`.
struct Usage {
    let percent: Int
    let resetsAt, readAt: Date
    /// How much of the 7 days has passed, 0 to 1.
    func elapsed(at now: Date) -> Double { min(max(1 - resetsAt.timeIntervalSince(now) / (7 * 86400), 0), 1) }
}

/// The weekly limit in the CLI's answer to `get_usage`. It is nil for an API-key account, or a CLI without the request.
func weeklyUsage(_ answer: String, readAt: Date) -> Usage? {
    struct Message: Decodable { let response: Response }
    struct Response: Decodable { let response: Body }
    struct Body: Decodable { let rate_limits: Limits }
    struct Limits: Decodable { let seven_day: Week }
    struct Week: Decodable { let utilization: Double; let resets_at: String }
    for line in answer.split(separator: "\n") {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(line.utf8)) else { continue }
        let week = message.response.response.rate_limits.seven_day
        // the formatter rejects fractional seconds, which the server sometimes sends
        let resetTime = week.resets_at.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        guard let resetsAt = ISO8601DateFormatter().date(from: resetTime) else { continue }
        return Usage(percent: Int(week.utilization.rounded()), resetsAt: resetsAt, readAt: readAt)
    }
    return nil
}

let rowHeight: CGFloat = 20
let separatorHeight: CGFloat = 9
/// The most a line gives up in full screen, which leaves a session row the height of its status glyph.
let maxSqueeze: CGFloat = 4
/// The scale up to which long text gives way in full screen. Past it the text is large enough to show in full.
let trimScale: CGFloat = 2.6
/// The scale below which repositories fold in full screen. It makes a repository name 24pt.
let foldScale: CGFloat = 2

/// How much lower every line of the list, separators included, gets in full screen.
/// It is above 0 when the height of `room` limits the scale, so the text can grow to its width. `content` is the size without it.
func lineSqueeze(content: CGSize, lines: Int, room: CGSize) -> CGFloat {
    guard lines > 0 else { return 0 }
    let excess = content.height - content.width * room.height / room.width
    return min(max(excess, 0) / CGFloat(lines), maxSqueeze)
}

/// The widths of the text columns in full screen. When the width of `room` limits the scale, the columns give way in order, each down to its floor.
/// `least` is the width the content keeps however narrow the list gets, which is the footer's.
func trimmedWidths(_ columns: [(width: CGFloat, floor: CGFloat)], content: CGSize, least: CGFloat, lines: Int, room: CGSize) -> [CGFloat] {
    let scale = min(room.height / (content.height - maxSqueeze * CGFloat(lines)), trimScale)
    var excess = content.width - max(room.width / scale, least)
    return columns.map { width, floor in
        let cut = max(min(excess, width - floor), 0)
        excess -= cut
        return width - cut
    }
}

/// The least height the list needs in full screen. `stacked` gives each session name a line of its own.
func tightHeight(_ groups: [Group], stacked: Bool = false) -> CGFloat {
    let rows = groups.flatMap(layout)
    let lines = rows.count + (stacked ? rows.filter { $0.item != nil }.count : 0)
    return CGFloat(lines) * (rowHeight - maxSqueeze) + CGFloat(groups.count - 1) * (separatorHeight - maxSqueeze)
}

/// Folds repositories into one line each until the list fits in `height`, those with the most sessions first.
/// Repositories of the same name, such as copies in other folders, share the line. It stands for their most urgent session.
func folded(_ groups: [Group], height: CGFloat) -> [Group] {
    var groups = groups
    while tightHeight(groups) > height {
        let open = Dictionary(grouping: groups.filter(\.folded.isEmpty), by: \.repo)
            .mapValues { same in same.flatMap { $0.folders.flatMap { f in f.items.map { (folder: f, item: $0) } } } }
            .filter { $0.value.count > 1 }
        guard let (repo, sessions) = open.min(by: { (-$0.value.count, $0.key) < (-$1.value.count, $1.key) }),
              let at = groups.firstIndex(where: { $0.repo == repo }) else { break }
        let first = headline(groups.filter { $0.repo == repo }) ?? sessions.first(where: \.item.alive) ?? sessions[0]
        let line = Folder(path: first.folder.path, label: repo, linked: false, items: [first.item])
        let fold = Group(repo: repo, root: groups[at].root, folders: [line], folded: sessions.map(\.item))
        groups.removeAll { $0.repo == repo }
        groups.insert(fold, at: at)
    }
    return groups
}
