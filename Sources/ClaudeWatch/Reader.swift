// Everything the panel reads, and nothing it writes:
// - sessions: `claude agents --json`
// - weekly limit: the CLI's `get_usage` request
// - folders and branches: git
// - terminals: ps
// - topics: the transcripts in ~/.claude/projects
// - Remote Control: the session files in ~/.claude/sessions
import Foundation

/// The trimmed output of a command, or nil when it cannot start, fails or takes over 30 seconds.
func run(_ path: String, _ args: [String], input: String? = nil) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    if let input {
        // Written before the launch, so a child that dies early cannot raise SIGPIPE here. It must fit the pipe's buffer.
        let pipe = Pipe()
        pipe.fileHandleForWriting.write(Data(input.utf8))
        try? pipe.fileHandleForWriting.close()
        p.standardInput = pipe
    }
    do { try p.run() } catch { return nil }
    // A command stuck on a dead connection, for example after sleep, would stop its refresh for good.
    DispatchQueue.global().asyncAfter(deadline: .now() + 30) { [weak p] in if let p, p.isRunning { p.terminate() } }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { return nil }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Without the command line tools, /usr/bin/git is a stub that opens an install dialog on every call.
let hasGit = run("/usr/bin/xcode-select", ["-p"]) != nil
func git(_ cwd: String, _ args: String...) -> String? { hasGit ? run("/usr/bin/git", ["-C", cwd] + args) : nil }

/// An app launched from Finder has no shell PATH, and `claude` is often an alias, so the binary is looked up once.
let claudePath: String? = {
    // Only the last line is the answer: a profile may print text of its own.
    func ask(_ options: String) -> [String] {
        run("/bin/zsh", [options, "whence -p claude"], input: "")?.split(separator: "\n").suffix(1).map(String.init) ?? []
    }
    let usual = [NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    let runnable = FileManager.default.isExecutableFile
    // Only an interactive shell reads .zshrc, where version managers such as nvm set the PATH. It is slow, so it comes last.
    return (ask("-lc") + usual).first(where: runnable) ?? ask("-ilc").first(where: runnable)
}()

func place(_ cwd: String) -> Place {
    let parts = git(cwd, "rev-parse", "--path-format=absolute", "--show-toplevel", "--git-dir", "--git-common-dir")?
        .components(separatedBy: "\n") ?? []
    guard parts.count == 3 else { return Place(repo: baseName(cwd), root: cwd, folder: cwd, linked: false) }
    let linked = parts[1] != parts[2]
    let root = linked ? (parts[2] as NSString).deletingLastPathComponent : parts[0]
    let repo = git(cwd, "remote", "get-url", "origin").map(repoName(fromRemote:)) ?? baseName(root)
    return Place(repo: repo, root: root, folder: parts[0], linked: linked)
}

/// pid -> controlling terminal ("??" when none).
func ttyByPid() -> [Int: String] {
    var map: [Int: String] = [:]
    for line in (run("/bin/ps", ["-A", "-o", "pid=,tty="]) ?? "").split(separator: "\n") {
        let f = line.split(separator: " ")
        if f.count == 2, let pid = Int(f[0]) { map[pid] = String(f[1]) }
    }
    return map
}

private let claudeFolder = NSHomeDirectory() + "/.claude"

// Caches that only the poll queue touches.
private var places: [String: Place] = [:]     // by working directory
private var transcripts: [String: URL] = [:]  // by session id
private var titles: [String: String] = [:]    // the last topic seen, by session id

private func transcript(_ sid: String) -> URL? {
    if let u = transcripts[sid] { return u }
    let projects = URL(fileURLWithPath: claudeFolder + "/projects")
    let folders = (try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? []
    transcripts[sid] = folders.map { $0.appendingPathComponent("\(sid).jsonl") }
        .first { FileManager.default.fileExists(atPath: $0.path) }
    return transcripts[sid]
}

/// A session's topic: the last `ai-title` in the final 256 KB of its transcript.
/// The transcript format is internal to Claude Code. If it changes, the topic goes blank.
private func aiTitle(_ sid: String) -> String {
    if let url = transcript(sid), let h = try? FileHandle(forReadingFrom: url) {
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let tail: UInt64 = 256 * 1024
        try? h.seek(toOffset: size > tail ? size - tail : 0)
        let text = String(decoding: (try? h.readToEnd()) ?? Data(), as: UTF8.self)
        for line in text.split(separator: "\n").reversed() where line.contains("\"ai-title\"") {
            if let entry = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
               let title = entry["aiTitle"] as? String {
                titles[sid] = title
                break
            }
        }
    }
    return titles[sid] ?? ""
}

/// The session file is internal to Claude Code. If it changes, the phone icon goes away.
private func remoteControl(_ pid: Int?) -> Bool {
    pid.map { remoteControlOn(FileManager.default.contents(atPath: "\(claudeFolder)/sessions/\($0).json")) } ?? false
}

/// Asks the CLI for the plan limits, without a model call.
/// `skip_behaviors` leaves out a scan of all transcripts, which takes seconds of CPU time.
/// The empty setting sources keep the user's hooks and plugins from running.
/// `get_usage` is an experimental request of the Agent SDK. If it changes, the bar goes away.
func readUsage() -> Usage? {
    guard let claudePath else { return nil }
    let request = #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}"#
    return run(claudePath, ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                            "--setting-sources", "", "--strict-mcp-config", "--no-session-persistence"],
               input: request + "\n")
        .flatMap { weeklyUsage($0, readAt: Date()) }
}

/// Reads every session and arranges them into the panel's groups. Runs on the poll queue.
func poll() -> Result<[Group], Error> {
    struct Failure: LocalizedError { let errorDescription: String? }
    guard let claudePath else {
        return .failure(Failure(errorDescription: String(localized: "claude executable not found")))
    }
    guard let json = run(claudePath, ["agents", "--json"]) else {
        return .failure(Failure(errorDescription: String(localized: "claude agents --json failed")))
    }
    return Result {
        let sessions = try JSONDecoder().decode([Session].self, from: Data(json.utf8))
        return withBranches(group(openedByPerson(sessions).sorted(by: liveFirst).map(entry)))
    }
}

/// Leaves out the `claude -p` runs that other tools launch: they are interactive sessions without a terminal.
/// A run that ended before `ps` was called is missing from its list, and is left out too.
private func openedByPerson(_ sessions: [Session]) -> [Session] {
    let ttys = ttyByPid()
    guard !ttys.isEmpty else { return sessions }
    return sessions.filter { session in
        guard session.kind == "interactive", let pid = session.pid else { return true }
        return (ttys[pid] ?? "??") != "??"
    }
}

private func entry(_ session: Session) -> (Place, Item) {
    let at = places[session.cwd] ?? place(session.cwd)
    places[session.cwd] = at
    return (at, Item(key: session.key, phase: session.phase, name: session.name ?? "",
                     title: session.sessionId.map(aiTitle) ?? "",
                     place: at.linked ? "\(at.repo) / \(baseName(at.folder))" : at.repo,
                     waitingFor: session.waitingFor, alive: session.pid != nil,
                     background: session.kind == "background", remote: remoteControl(session.pid)))
}

private func withBranches(_ groups: [Group]) -> [Group] {
    groups.map { group in
        var group = group
        for i in group.folders.indices {
            let branch = git(group.folders[i].path, "branch", "--show-current")
            group.folders[i].branch = branch.map { $0.isEmpty ? "(detached)" : $0 } ?? ""
        }
        return group
    }
}
