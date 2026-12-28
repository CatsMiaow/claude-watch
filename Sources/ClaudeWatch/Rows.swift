// The session rows: the grid of the full list and the single line of the collapsed panel.
import AppKit

func glyphView(_ it: Item) -> Glyph {
    let g = Glyph(it.alive ? it.phase.glyph : "∙", color: it.phase.color)  // ∙ marks an exited process, as in agent view
    g.toolTip = it.alive ? it.phase.word : String(localized: "\(it.phase.word) (process exited)")
    return g
}

/// The column views below take the width they must fit in; `.infinity` leaves only the usual limit of each text.
func detailView(_ it: Item, width: CGFloat) -> NSView {
    let topic = it.title == it.name ? "" : it.title
    let rest = [it.phase == .waiting ? reason(it.waitingFor) : nil, topic]
        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    let word = label(it.phase.word, size: 10.5, weight: .semibold, color: it.phase.color)
    let room = width - word.fittingSize.width - 5
    return hstack([word, label(rest, size: 10.5, color: .secondaryLabelColor, maxWidth: min(240, room))], spacing: 5)
}

func branchView(_ branch: String, width: CGFloat) -> NSView {
    guard !branch.isEmpty else { return NSGridCell.emptyContentView }
    let icon = symbol("arrow.triangle.branch", color: .tertiaryLabelColor, size: 9)
    let room = width - icon.fittingSize.width - 3
    return hstack([icon, label(branch, size: 10.5, color: .secondaryLabelColor, mono: true, maxWidth: min(140, room))], spacing: 3)
}

func chip(_ text: String) -> Chip {
    let c = Chip(labelWithString: text)
    c.font = .monospacedSystemFont(ofSize: 9, weight: .medium)
    c.textColor = .secondaryLabelColor
    c.alignment = .center
    return c
}

/// `stacked` is for a line of its own under the repository: room for a longer name, in the gray of the branch.
func sessionView(_ it: Item, width: CGFloat, stacked: Bool = false) -> NSView {
    let tag = chip("bg")
    let room = width - (it.background ? tag.fittingSize.width + 5 : 0)
    let name = label(it.name, size: 11.5, color: stacked ? .secondaryLabelColor : .labelColor, maxWidth: min(stacked ? 260 : 180, room))
    return copyTarget(hstack([name] + (it.background ? [tag] : []), spacing: 5), label: name, text: it.name, key: it.key)
}

/// The collapsed panel's line: the session that most needs attention, or a summary when none does.
func collapsedLine(_ groups: [Group], showSession: Bool) -> (NSView, [Glyph]) {
    guard let hl = headline(groups) else {
        let live = groups.flatMap { $0.folders.flatMap(\.items) }.filter(\.alive).count
        let text = live > 0 ? String(localized: "All done (\(live))") : String(localized: "No sessions running")
        return (hstack([Glyph(Phase.idle.glyph, color: Phase.idle.color), label(text, size: 11.5)], spacing: 7), [])
    }
    let (folder, it) = hl
    let glyph = glyphView(it)
    let name = label(folder.label, size: 12, weight: .semibold, maxWidth: 240)
    let named: NSView = it.remote ? hstack([name, symbol("iphone", color: .controlAccentColor, size: 10)], spacing: 4) : name
    let path = folder.path
    var views: [NSView] = [glyph, ClickTarget(named, label: name, key: path + "|" + it.key,
                                              tip: openTip(path, remote: it.remote)) { openInVSCode(path) }]
    if showSession {
        let session = label(it.name, size: 11.5, color: .secondaryLabelColor, maxWidth: 170)
        views.append(copyTarget(session, label: session, text: it.name, key: it.key))
    }
    let what = [it.phase.word, it.phase == .waiting ? reason(it.waitingFor) : nil].compactMap { $0 }.joined(separator: ": ")
    views.append(label(what, size: 10.5, weight: .semibold, color: it.phase.color))
    return (hstack(views, spacing: 7), it.phase == .busy ? [glyph] : [])
}

/// A folded line's counts, in the place of the branch. The last one is for exited processes, with their glyph in the list.
func countsView(_ items: [Item]) -> NSView {
    let text = NSMutableAttributedString(attributedString: countsText(phaseCounts(items)))
    let exited = items.filter { !$0.alive }.count
    if exited > 0 {
        text.append(NSAttributedString(string: (text.length > 0 ? "  " : "") + "∙ \(exited)", attributes: [
            .foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)]))
    }
    let view = label("")
    view.attributedStringValue = text
    return view
}

/// The counts of a folded line and of the collapsed footer: each phase's list glyph and color, then its number.
func countsText(_ counts: [(phase: Phase, count: Int)]) -> NSAttributedString {
    let s = NSMutableAttributedString()
    for (phase, n) in counts {
        if s.length > 0 { s.append(NSAttributedString(string: "  ")) }
        s.append(NSAttributedString(string: phase.glyph, attributes: [
            .foregroundColor: phase.color, .font: NSFont.systemFont(ofSize: 11, weight: .bold)]))
        s.append(NSAttributedString(string: " \(n)", attributes: [
            .foregroundColor: phase.color, .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)]))
    }
    let oneLine = NSMutableParagraphStyle()
    oneLine.lineBreakMode = .byClipping  // attributed text ignores the label's own mode and wraps by default
    s.addAttribute(.paragraphStyle, value: oneLine, range: NSRange(location: 0, length: s.length))
    return s
}

/// The session grid, plus the glyphs that should spin.
/// A column that is off is left out rather than hidden, because hiding one also hides the merged separator rows.
/// `widths` holds the columns that full screen makes narrower, by index. `stacked` puts the session names on lines of their own.
func grid(_ groups: [Group], showSession: Bool, showDetail: Bool, widths: [Int: CGFloat] = [:],
          stacked: Bool = false) -> (NSGridView, [Glyph]) {
    var spinners: [Glyph] = []
    let sessionColumn = showSession && !stacked
    let columns = 3 + (sessionColumn ? 1 : 0) + (showDetail ? 1 : 0)
    let g = NSGridView(numberOfColumns: columns, rows: 0)
    g.columnSpacing = 12  // whitespace stands in for column rules
    g.rowSpacing = 0      // tree lines run through adjacent rows
    g.yPlacement = .center
    for (gi, group) in groups.enumerated() {
        if gi > 0 {
            let line = NSBox()
            line.boxType = .separator
            g.addRow(with: [line])
            let r = g.numberOfRows - 1
            g.mergeCells(inHorizontalRange: NSRange(location: 0, length: columns),
                         verticalRange: NSRange(location: r, length: 1))
            g.cell(atColumnIndex: 0, rowIndex: r).xPlacement = .fill
            g.row(at: r).height = separatorHeight
        }
        for r in layout(group) {
            let name = label(r.name, size: 12, weight: .semibold, maxWidth: 200)
            let sessions = group.folded  // not empty when this line stands for all of them
            let remote = r.item?.remote == true || sessions.contains(where: \.remote)
            // a later session in the same folder shows its number, so it never reads as a worktree
            let marks: [NSView] = (r.nth > 1 ? [symbol("\(r.nth).circle", color: .secondaryLabelColor, size: 11)] : [])
                + (sessions.isEmpty ? [] : [chip("\(sessions.count)")])
                + (remote ? [symbol("iphone", color: .controlAccentColor, size: 10)] : [])
            let named: NSView = marks.isEmpty ? name : hstack([name] + marks, spacing: 4)
            let place: NSView = r.link.map { hstack([LinkView($0), named], spacing: 2) } ?? named
            let path = r.path
            let target = ClickTarget(place, label: name, key: path + "|" + (r.item?.key ?? ""),
                                     tip: openTip(path, remote: remote)) {
                openInVSCode(path)
            }
            var cells: [NSView] = [NSGridCell.emptyContentView, target,
                                   sessions.isEmpty ? branchView(r.branch, width: widths[2] ?? .infinity) : countsView(sessions)]
            if let it = r.item {
                let glyph = glyphView(it)
                if it.alive && it.phase == .busy { spinners.append(glyph) }
                cells[0] = glyph
            }
            // the counts tell the rest of a folded line, except which session needs input
            let told = sessions.isEmpty || r.item?.phase == .waiting ? r.item : nil
            if sessionColumn { cells.append(told.map { sessionView($0, width: widths[3] ?? .infinity) } ?? NSGridCell.emptyContentView) }
            if showDetail {
                let width = widths[columns - 1] ?? .infinity
                cells.append(told.map { detailView($0, width: width) } ?? NSGridCell.emptyContentView)
            }
            g.addRow(with: cells)
            g.row(at: g.numberOfRows - 1).height = rowHeight
            if stacked, let it = told {
                let session = sessionView(it, width: .infinity, stacked: true)
                g.addRow(with: [NSGridCell.emptyContentView, r.link.map { hstack([LinkView($0, below: true), session], spacing: 2) } ?? session])
                let i = g.numberOfRows - 1
                g.mergeCells(inHorizontalRange: NSRange(location: 1, length: columns - 1), verticalRange: NSRange(location: i, length: 1))
                g.row(at: i).height = rowHeight
            }
        }
    }
    g.column(at: 0).width = 16
    g.column(at: 0).xPlacement = .center
    return (g, spinners)
}

/// Sets the height of the lines and clears the extra space after the names, which full screen adds back.
func resetSpacing(_ g: NSGridView, squeeze: CGFloat = 0) {
    for i in 0..<g.numberOfRows {
        let separator = g.cell(atColumnIndex: 0, rowIndex: i).contentView is NSBox
        g.row(at: i).height = (separator ? separatorHeight : rowHeight) - squeeze
    }
    g.column(at: 1).trailingPadding = 0
}
