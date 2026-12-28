// The floating panel app: polling, rendering, the footer buttons, and notifications.
// Its size and full screen are in Sizing.swift.
import AppKit
import UserNotifications

let appTitle = "Claude Sessions"  // window title and notification title
let pollSeconds = 5.0
let usageSeconds = 65.0  // the weekly usage's own cycle: just past the 60s for which the CLI repeats its last answer
/// On every Space, and over the full screens of other apps.
let floating: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

/// The UserDefaults keys. Each is false until the user changes it, so `hideSession` leaves the names on at first.
private enum Setting {
    static let hideSession = "hideSession"
    static let expandedDetail = "expandedDetail"
    static let collapsed = "collapsed"
}

final class Watcher: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 60),
                        styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    let stage = Backdrop()      // the window's content; scales `container` in full screen
    let container = Backdrop()  // the panel content, laid out in natural points
    var natural = NSSize.zero   // the content's own size, measured by `fit()`
    var fittedText = ""         // the footer's text at the last `fit()`
    let listHost = NSView()
    let timeLabel = label("", size: 10, color: .secondaryLabelColor, mono: true)
    let countLabel = label("", size: 10, color: .secondaryLabelColor, maxWidth: 260)
    let usageBar = UsageBar()
    let usageLabel = label("", size: 10, mono: true)
    lazy var usageBox = hstack([usageBar, usageLabel])
    var usage: Usage?           // the last successful read
    var readingUsage = false
    let clock: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()
    var phases: [String: Phase] = [:]  // by session key, to notice changes
    var spinners: [Glyph] = []
    var lastGroups: [Group] = []
    var stale = true            // draw the next refresh even if the sessions are the same: the first one, or one after a failure
    var adjusted = false        // full screen stacked or folded the list, or trimmed its text
    var list: NSGridView?       // the session grid; nil while a single line shows instead
    var showSession = !UserDefaults.standard.bool(forKey: Setting.hideSession)
    var showDetail = UserDefaults.standard.bool(forKey: Setting.expandedDetail)
    var collapsed = UserDefaults.standard.bool(forKey: Setting.collapsed)
    /// True during the animation, when AppKit sets the window size and `.fullScreen` is not set yet.
    var changingFullScreen = false
    var fullScreen: Bool { changingFullScreen || panel.styleMask.contains(.fullScreen) }
    let footer = NSStackView()
    let sessionButton = NSButton()
    let detailButton = NSButton()
    let collapseButton = NSButton()
    var frame = 0
    var polling = false
    let queue = DispatchQueue(label: "claude-watch.poll")

    /// Builds the panel and its content without showing it; `--snapshot` uses only this.
    func buildPanel() {
        panel.title = appTitle
        hideTitleButtons()
        panel.isFloatingPanel = true  // always above other windows
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = floating
        panel.isMovableByWindowBackground = true
        panel.delegate = self

        fillFooter()
        updateToggleButtons()
        let line = NSBox()
        line.boxType = .separator
        for v in [listHost, line, footer] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        NSLayoutConstraint.activate([
            listHost.topAnchor.constraint(equalTo: container.topAnchor, constant: 6),
            listHost.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            listHost.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            // at least 6, because in full screen the footer moves down to the bottom edge
            line.topAnchor.constraint(greaterThanOrEqualTo: listHost.bottomAnchor, constant: 6),
            line.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            footer.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 3),
            footer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            footer.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            footer.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -4),
        ])
        stage.addSubview(container)
        panel.contentView = stage
    }

    /// The refresh button, time and weekly usage on the left, the counts and column buttons on the right.
    private func fillFooter() {
        let refreshTip = String(localized: "Refresh now")
        let refreshIcon = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: refreshTip) ?? NSImage()
        let refreshButton = NSButton(image: refreshIcon, target: self, action: #selector(refreshNow))
        refreshButton.isBordered = false
        refreshButton.contentTintColor = .secondaryLabelColor
        refreshButton.toolTip = refreshTip
        footer.spacing = 4
        footer.addView(refreshButton, in: .leading)
        footer.addView(timeLabel, in: .leading)
        footer.setCustomSpacing(10, after: timeLabel)
        footer.addView(usageBox, in: .leading)
        footer.setCustomSpacing(14, after: usageBox)  // wider than the gap between the counts, so those read as one group
        footer.addView(countLabel, in: .trailing)
        for (button, symbol, action) in [(sessionButton, "text.bubble", #selector(toggleSession)),
                                         (detailButton, "sidebar.right", #selector(toggleDetail)),
                                         (collapseButton, "rectangle.compress.vertical", #selector(toggleCollapsed))] {
            button.isBordered = false
            button.target = self
            button.action = action
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            footer.addView(button, in: .trailing)
        }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        buildPanel()
        if !panel.setFrameUsingName("ClaudeWatch") { panel.center() }
        panel.setFrameAutosaveName("ClaudeWatch")
        panel.orderFrontRegardless()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert]) { _, _ in }

        refreshNow()
        Timer.scheduledTimer(withTimeInterval: pollSeconds, repeats: true) { [weak self] _ in self?.refresh() }
        Timer.scheduledTimer(withTimeInterval: usageSeconds, repeats: true) { [weak self] _ in self?.refreshUsage() }
        Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.spin() }

        // A double-click on empty space (anything but a name or a button) folds or unfolds the panel.
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in
            guard let self, e.window === self.panel, e.clickCount == 2 else { return e }
            let point = self.stage.superview?.convert(e.locationInWindow, from: nil) ?? e.locationInWindow
            guard let hit = self.stage.hitTest(point),
                  !sequence(first: hit, next: \.superview).contains(where: { $0 is ClickTarget || $0 is NSButton })
            else { return e }
            self.toggleCollapsed()
            return nil
        }
        // Ctrl+Cmd+F, the system's full-screen shortcut. There is no menu bar to carry it.
        // keyCode 3 is the F key under any input source.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, e.window === self.panel, e.keyCode == 3, !e.isARepeat,
                  e.modifierFlags.intersection(.deviceIndependentFlagsMask) == [.control, .command] else { return e }
            self.toggleFullScreen()
            return nil
        }
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner])
    }

    @objc func refreshNow() { refresh(); refreshUsage() }

    func spin() {
        guard !spinners.isEmpty else { return }
        frame += 1
        for s in spinners { s.text = spinFrames[frame % spinFrames.count] }
    }

    func refresh() {
        guard !polling else { return }
        polling = true
        queue.async {
            let result = poll()
            DispatchQueue.main.async { self.polling = false; self.render(result) }
        }
    }

    /// Off the poll queue, so a slow network never holds the session list back. A failed read keeps the last value.
    func refreshUsage() {
        guard !readingUsage else { return }
        readingUsage = true
        DispatchQueue.global(qos: .utility).async {
            let usage = readUsage()
            DispatchQueue.main.async { self.readingUsage = false; self.setUsage(usage ?? self.usage) }
        }
    }

    func setUsage(_ usage: Usage?) {
        self.usage = usage
        drawUsage()
        fitFooter()
    }

    /// Dims a value that several reads in a row failed to renew, and hides one whose week is over.
    func drawUsage() {
        let now = Date()
        usageBox.isHidden = usage.map { $0.resetsAt < now } ?? true
        guard let usage else { return }
        usageBar.usage = usage
        usageLabel.stringValue = "\(usage.percent)%"
        usageLabel.textColor = usageColor(usage.percent)
        usageBox.alphaValue = now.timeIntervalSince(usage.readAt) > usageSeconds * 3 ? 0.4 : 1
        usageBox.toolTip = usageTip(usage, now: now)
    }

    /// Replaces what the panel lists.
    private func setContent(_ view: NSView) {
        listHost.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        listHost.addSubview(view)
        // The trailing edge is only a limit. A pull to the full width would tie with the labels' own size on some refreshes.
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: listHost.topAnchor),
            view.bottomAnchor.constraint(equalTo: listHost.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: listHost.leadingAnchor),
            view.trailingAnchor.constraint(lessThanOrEqualTo: listHost.trailingAnchor),
        ])
    }

    @objc func toggleSession() {
        showSession.toggle()
        UserDefaults.standard.set(!showSession, forKey: Setting.hideSession)
        columnsChanged()
    }

    @objc func toggleDetail() {
        showDetail.toggle()
        UserDefaults.standard.set(showDetail, forKey: Setting.expandedDetail)
        columnsChanged()
    }

    @objc func toggleCollapsed() {
        collapsed.toggle()
        UserDefaults.standard.set(collapsed, forKey: Setting.collapsed)
        columnsChanged()
    }

    func columnsChanged() {
        updateToggleButtons()
        draw(lastGroups)
        fit()
    }

    func draw(_ groups: [Group]) {
        lastGroups = groups
        stale = false
        list = nil
        adjusted = false
        countLabel.stringValue = ""  // empty while the list shows; a failed refresh writes its error here
        countLabel.textColor = .secondaryLabelColor
        countLabel.toolTip = nil
        if collapsed {
            let counts = phaseCounts(groups.flatMap { $0.folders.flatMap(\.items) })
            countLabel.attributedStringValue = countsText(counts)
            countLabel.toolTip = counts.map { "\($0.phase.word) \($0.count)" }.joined(separator: ", ")
            let (view, spin) = collapsedLine(groups, showSession: showSession)
            spinners = spin
            setContent(view)
            return
        }
        if groups.isEmpty {
            spinners = []
            setContent(label(String(localized: "No sessions running"), size: 11, color: .secondaryLabelColor))
        } else {
            showList(groups)
        }
    }

    /// `widths` and `stacked` are for full screen, as in `grid`.
    func showList(_ groups: [Group], widths: [Int: CGFloat] = [:], stacked: Bool = false) {
        adjusted = stacked || !widths.isEmpty || groups.contains { !$0.folded.isEmpty }
        let (view, spin) = grid(groups, showSession: showSession, showDetail: showDetail, widths: widths, stacked: stacked)
        spinners = spin
        list = view
        setContent(view)
    }

    /// Accent tint means the option is on.
    func updateToggleButtons() {
        sessionButton.contentTintColor = showSession ? .controlAccentColor : .secondaryLabelColor
        sessionButton.toolTip = showSession ? String(localized: "Hide session names")
                                            : String(localized: "Show session names")
        detailButton.contentTintColor = showDetail ? .controlAccentColor : .secondaryLabelColor
        detailButton.toolTip = showDetail ? String(localized: "Hide details") : String(localized: "Show details")
        let collapseIcon = collapsed ? "rectangle.expand.vertical" : "rectangle.compress.vertical"
        collapseButton.image = NSImage(systemSymbolName: collapseIcon, accessibilityDescription: nil)
        collapseButton.contentTintColor = collapsed ? .controlAccentColor : .secondaryLabelColor
        collapseButton.toolTip = collapsed ? String(localized: "Expand") : String(localized: "Collapse")
        for b in [sessionButton, detailButton] { b.isHidden = collapsed }  // collapsed keeps only the way back
        for b in [sessionButton, detailButton, collapseButton] { b.setAccessibilityLabel(b.toolTip) }
    }

    func render(_ result: Result<[Group], Error>) {
        panel.appearance = cliAppearance()
        timeLabel.stringValue = clock.string(from: Date())
        drawUsage()
        switch result {
        case .failure(let error):
            countLabel.stringValue = String(localized: "Refresh failed: \(error.localizedDescription)")
            countLabel.textColor = .systemRed
            stale = true
        case .success(let groups):
            let items = groups.flatMap { $0.folders.flatMap(\.items) }
            for it in items {
                if let text = notice(from: phases[it.key], to: it.phase, waitingFor: it.waitingFor) { notify(it, text) }
            }
            phases = Dictionary(items.map { ($0.key, $0.phase) }, uniquingKeysWith: { a, _ in a })
            // AppKit keeps a little memory for every label and icon ever made, so the rows are made anew only for a change.
            if stale || groups != lastGroups { draw(groups); fit() }
        }
        fitFooter()
    }

    func notify(_ it: Item, _ msg: String) {
        NSSound(named: "Glass")?.play()
        let c = UNMutableNotificationContent()
        c.title = appTitle
        c.body = "\(it.place): \(msg)"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
