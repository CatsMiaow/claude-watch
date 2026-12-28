// The panel's size: fitted to its content, or macOS full screen with the content scaled up.
import AppKit

extension Watcher: NSWindowDelegate {
    /// Leaves only the close button. There is no Dock icon to bring a minimized panel back, and the size follows the content.
    /// Every style change brings the buttons back, so this runs after each one.
    func hideTitleButtons() {
        for button in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
    }

    /// macOS full screen. The utility style, `.fullScreenAuxiliary` and a fixed size each block it.
    /// All three are swapped out only while the panel is in full screen.
    func toggleFullScreen() {
        guard !changingFullScreen else { return }  // a second press mid-animation
        if !panel.styleMask.contains(.fullScreen) {
            panel.styleMask.remove(.utilityWindow)
            panel.styleMask.insert(.resizable)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenPrimary]
            hideTitleButtons()
        }
        panel.toggleFullScreen(nil)
    }

    func windowWillClose(_ note: Notification) { NSApp.terminate(nil) }
    func windowWillEnterFullScreen(_ note: Notification) { changingFullScreen = true }
    func windowDidEnterFullScreen(_ note: Notification) { changingFullScreen = false; fit() }
    func windowWillExitFullScreen(_ note: Notification) { changingFullScreen = true }
    func windowDidExitFullScreen(_ note: Notification) { floatAgain() }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { floatAgain() }

    func floatAgain() {
        changingFullScreen = false
        panel.styleMask.insert(.utilityWindow)
        panel.styleMask.remove(.resizable)
        panel.collectionBehavior = floating
        hideTitleButtons()
        fit()
    }

    /// A new size during full screen is a display change, which can need another arrangement of the rows.
    func windowDidResize(_ note: Notification) { if fullScreen && !changingFullScreen { fit() } else { place() } }

    /// For a change in the footer alone: `fit()` can rebuild the rows in full screen, so it runs only when the text there changed.
    /// Its width would not tell: the scale of full screen rounds the same text differently.
    func fitFooter() { if footerText != fittedText { fit() } }

    /// The footer's text, without the time, which always takes the same width.
    private var footerText: String { countLabel.stringValue + (usageBox.isHidden ? "" : usageLabel.stringValue) }

    /// Resize to content, keeping the top-left corner in place. In full screen the window keeps its size instead.
    func fit() {
        if adjusted { showList(lastGroups) }  // measured from the full text each time, in full screen and after it
        if let list { resetSpacing(list) }  // `place()` may have changed it for full screen
        stage.setBoundsSize(stage.frame.size)  // back to 1:1, as rounding under the scale would shrink the size on each refresh
        measure()
        fittedText = footerText
        if fullScreen, list != nil { makeRoom() }
        if !fullScreen {
            let top = panel.frame.maxY
            panel.setContentSize(natural)
            panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: top))
        }
        place()
    }

    private func measure() {
        container.layoutSubtreeIfNeeded()
        natural = container.fittingSize
        if fullScreen { natural.width += 1 }  // on a 1x display the scale can round a text half a point wider, which would cut its end
    }

    /// Fits large text into full screen by the number of sessions: a few get a second line for the name, many fold by repository.
    /// Then long text is trimmed.
    /// The details give way first and the branches last: a ticket number in a branch tells more than the end of a topic.
    private func makeRoom() {
        let room = stage.frame.size
        let height = room.height / foldScale - (natural.height - listHost.fittingSize.height)
        let stacked = showSession && tightHeight(lastGroups, stacked: true) <= height
        let groups = folded(lastGroups, height: height)
        if stacked || groups.contains(where: { !$0.folded.isEmpty }) {
            showList(groups, stacked: stacked)
            measure()
        }
        guard let list else { return }
        let floors: [(column: Int, floor: CGFloat)] =
            (showDetail ? [(list.numberOfColumns - 1, 120)] : []) + (showSession && !stacked ? [(3, 90)] : []) + [(2, 100)]
        let columns = floors.map { column, floor in
            let views = (0..<list.numberOfRows).compactMap { r -> NSView? in
                let view = list.cell(atColumnIndex: column, rowIndex: r).contentView
                return view === list.cell(atColumnIndex: 1, rowIndex: r).contentView ? nil : view  // a merged line has no columns
            }
            return (width: views.map(\.fittingSize.width).max() ?? 0, floor: floor)
        }
        let widths = trimmedWidths(columns, content: natural, least: footer.fittingSize.width + 18,  // 18: its margins
                                   lines: list.numberOfRows, room: room)
        // only the ones that give way: a limit at a text's own width would cut it, as a label is a little wider than its text
        let narrower = zip(floors, zip(columns, widths)).filter { $1.1 < $1.0.width }.map { ($0.column, $1.1) }
        guard !narrower.isEmpty else { return }
        showList(groups, widths: Dictionary(uniqueKeysWithValues: narrower), stacked: stacked)
        measure()
    }

    /// Shows the content 1:1, or scaled up to fill the window in full screen.
    /// Spare height goes above the footer, and spare width goes between the names and the branches.
    /// The scale is on the bounds of `stage`, so the layout and truncation inside stay in natural points.
    func place() {
        let room = stage.frame.size
        guard natural.width > 0, natural.height > 0, room.width > 0, room.height > 0 else { return }
        var height = natural.height
        if fullScreen, let list {
            let squeeze = lineSqueeze(content: natural, lines: list.numberOfRows, room: room)
            height -= squeeze * CGFloat(list.numberOfRows)
            resetSpacing(list, squeeze: squeeze)
        }
        let scale = fullScreen ? min(room.width / natural.width, room.height / height) : 1
        stage.setBoundsSize(NSSize(width: room.width / scale, height: room.height / scale))
        container.frame = stage.bounds
        if fullScreen, let list {
            container.layoutSubtreeIfNeeded()
            // 1pt short of the edge: an exact fit rounds over it and truncates the longest name
            list.column(at: 1).trailingPadding = max(floor(listHost.frame.width - list.fittingSize.width) - 1, 0)
        }
    }
}
