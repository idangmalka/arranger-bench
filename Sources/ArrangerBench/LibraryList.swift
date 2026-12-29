import AppKit
import BenchCore
import SwiftUI
import UniformTypeIdentifiers

extension NSColor {
    /// For secondary text. The system's own grey has a contrast of about 3.9:1 on white; this one keeps 4.5:1, also on a chosen row.
    /// Opaque: a text field draws a see-through grey of our own much darker, as if it were plain text.
    static let quiet = NSColor(name: nil) { a in
        let high = a.name.rawValue.contains("Accessibility"), dark = a.name.rawValue.contains("Dark"), w = dark ? (high ? 1 : 0.8) : high ? 0.15 : 0.36
        return NSColor(srgbRed: w, green: w, blue: w, alpha: 1)
    }
}
extension Color { static let quiet = Color(nsColor: .quiet) }

private final class TextCell: NSTableCellView {
    var normal = NSColor.labelColor { didSet { recolor() } }
    let mark = NSImageView()
    override var backgroundStyle: NSView.BackgroundStyle { didSet { recolor() } }
    private func recolor() {
        let c = backgroundStyle == .emphasized ? NSColor.alternateSelectedControlTextColor : normal
        textField?.textColor = c; mark.contentTintColor = c
    }
    init(_ id: NSUserInterfaceItemIdentifier, right: Bool, hasMark: Bool) {
        super.init(frame: .zero)
        identifier = id
        let f = NSTextField(labelWithString: "")
        f.lineBreakMode = .byTruncatingTail; f.alignment = right ? .right : .left; f.translatesAutoresizingMaskIntoConstraints = false
        if !hasMark { f.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular) }
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(f); textField = f
        var c = [f.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2), f.centerYAnchor.constraint(equalTo: centerYAnchor)]
        if hasMark {
            mark.translatesAutoresizingMaskIntoConstraints = false
            mark.symbolConfiguration = .init(pointSize: 12, weight: .regular)
            addSubview(mark)
            c += [mark.leadingAnchor.constraint(equalTo: f.trailingAnchor, constant: 5), mark.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2), mark.centerYAnchor.constraint(equalTo: centerYAnchor)]
        } else { c.append(f.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)) }
        NSLayoutConstraint.activate(c)
    }
    required init?(coder: NSCoder) { nil }
}

final class WaveCell: NSView {
    /// Nil while it is not ready, empty when it can't be made.
    var peaks: [Int8]? { didSet { explain() } }
    /// The disk is gone, so nothing is on its way.
    var isAway = false { didSet { explain() } }
    private func explain() {
        needsDisplay = true
        toolTip = peaks.map { $0.isEmpty ? "This recording can't be drawn." : nil } ?? (isAway ? "Not read. The disk is not connected." : "This waveform is still being read.")
    }
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        let bright = (superview as? NSTableRowView).map { $0.isSelected && $0.isEmphasized } ?? false
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        // Neither may look like a line, because a line is what silence looks like.
        guard peaks != nil || isAway else { return Self.drawWaiting(in: bounds.insetBy(dx: 0, dy: 4), bright ? .alternateSelectedControlTextColor : .quiet) }
        guard let peaks, !peaks.isEmpty else {
            let text = NSAttributedString(string: peaks == nil ? "Not read" : "No waveform", attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: bright ? NSColor.alternateSelectedControlTextColor : .quiet])
            return text.draw(at: NSPoint(x: 2, y: bounds.midY - text.size().height / 2))
        }
        (bright ? NSColor.alternateSelectedControlTextColor : contrast ? .labelColor : .controlAccentColor).setFill()
        let n = peaks.count / 2, w = bounds.width / CGFloat(n), k = (bounds.height - 6) / 254
        (0..<n).map { i in
            let lo = CGFloat(peaks[2 * i]) * k, hi = CGFloat(peaks[2 * i + 1]) * k
            return NSRect(x: CGFloat(i) * w, y: bounds.midY - hi, width: max(1, w - 1), height: max(1, hi - lo))
        }.fill()
    }
    /// A pale box with three dots: something is still to come.
    static func drawWaiting(in r: NSRect, _ color: NSColor) {
        color.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
        color.setFill()
        for x in [-7.0, 0, 7] { NSBezierPath(ovalIn: NSRect(x: r.midX + x - 1.5, y: r.midY - 1.5, width: 3, height: 3)).fill() }
    }
}

final class LibraryTable: NSTableView, NSMenuItemValidation {
    weak var library: LibraryModel?
    var isSelectingAll = false
    private static let modifiers: NSEvent.ModifierFlags = [.command, .option, .control]

    override func keyDown(with e: NSEvent) {
        guard let library, e.modifierFlags.intersection(Self.modifiers).isEmpty else { return super.keyDown(with: e) }
        switch e.keyCode {
        case 49: if !e.isARepeat { library.togglePlay() }
        case 36, 76:
            if !library.isChecking { library.make(.newMultisample) } else if !e.isARepeat { if library.chosenCount > 1 { library.keepBestGuesses() } else { library.keepAnswer() } }
        case 53: library.auditioner.stop()
        default:
            if library.isChecking, let n = e.characters.flatMap({ Int($0) }), let f = library.focus, (1...max(1, f.answers.count)).contains(n) { if !f.answers.isEmpty { library.hear(answer: n - 1) }; return }
            // Typing in the list starts a search.
            if let c = e.characters, let u = c.unicodeScalars.first, CharacterSet.alphanumerics.contains(u) { library.list.startSearch(c) } else { super.keyDown(with: e) }
        }
    }
    override func selectAll(_ sender: Any?) { isSelectingAll = true; super.selectAll(sender); isSelectingAll = false }
    @objc func copy(_ sender: Any?) { library?.copyNames() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { i.action != #selector(copy(_:)) || numberOfSelectedRows > 0 }
}

/// The list. AppKit, because a SwiftUI table takes seconds to sort 40,000 rows. It holds row numbers only.
@MainActor final class LibraryListController: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate, NSFilePromiseProviderDelegate {
    private static let columns: [(id: LibraryColumn, title: String, width: CGFloat, right: Bool)] = [
        (.name, "Name", 190, false), (.wave, "Waveform", 130, false), (.length, "Length", 72, true), (.loop, "Loop", 48, false),
        (.channels, "Channels", 134, false), (.rate, "Rate", 74, true), (.bank, "Bank", 72, false)]
    private unowned let library: LibraryModel
    let table = LibraryTable(), scroll = NSScrollView()
    private var shown: [Int32] = [], applying = false, positions: [Int32: Int]?
    private var dragged: (chosen: [Int32], plan: LibraryExport.Plan)?
    /// Set by the search field.
    var focusSearch: (_ typed: String?) -> Void = { _ in }

    init(_ l: LibraryModel) {
        library = l
        super.init()
        table.library = l
        table.style = .fullWidth; table.intercellSpacing = NSSize(width: 12, height: 0); table.rowHeight = 24; table.usesAutomaticRowHeights = false
        table.usesAlternatingRowBackgroundColors = true; table.allowsMultipleSelection = true; table.columnAutoresizingStyle = .noColumnAutoresizing
        let header = NSMenu(); header.delegate = self
        for x in Self.columns {
            let c = NSTableColumn(identifier: .init(x.id.rawValue))
            c.title = x.title; c.width = x.width; c.minWidth = x.id == .name ? 160 : x.id == .channels ? 134 : 44; c.headerCell.alignment = x.right ? .right : .left
            if x.id != .wave { c.sortDescriptorPrototype = NSSortDescriptor(key: x.id.rawValue, ascending: true) }
            table.addTableColumn(c)
        }
        table.headerView?.menu = header
        table.dataSource = self; table.delegate = self; table.target = self; table.doubleAction = #selector(playRow)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setAccessibilityLabel("Recordings")
        let menu = NSMenu(); menu.delegate = self; table.menu = menu
        scroll.documentView = table; scroll.hasVerticalScroller = true
        scroll.contentView.postsBoundsChangedNotifications = true
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: scroll.contentView)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        table.autosaveName = "library"; table.autosaveTableColumns = true
        if let d = table.sortDescriptors.first, let c = d.key.flatMap(LibraryColumn.init) { DispatchQueue.main.async { l.sort = (c, d.ascending) } }
    }
    /// The name takes what the other columns leave, also after a start with widths kept from a larger window.
    @objc private func resized() {
        let others = table.tableColumns.filter { !$0.isHidden && $0.identifier.rawValue != "name" }, room = scroll.contentView.bounds.width - others.reduce(0) { $0 + $1.width } - CGFloat(others.count + 1) * table.intercellSpacing.width
        if room > 0, let n = table.tableColumn(withIdentifier: .init("name")) { n.width = max(n.minWidth, room.rounded(.down)) }
        library.drawVisible()
    }
    @objc private func scrolled() { if !applying { library.drawVisible() } }

    // MARK: Showing

    /// The first row on screen and how far it is scrolled off, to find the place again.
    var top: (row: Int32, offset: CGFloat)? {
        let i = table.rows(in: table.visibleRect).location
        return shown.indices.contains(i) && table.visibleRect.minY > 0 ? (shown[i], table.visibleRect.minY - table.rect(ofRow: i).minY) : nil
    }
    var visibleRows: [Int32] { rows(ahead: 0) }
    /// The rows on screen, then as many screens below them.
    func rows(ahead pages: Int) -> [Int32] { let r = table.rows(in: table.visibleRect); return (r.location..<r.location + r.length * (pages + 1)).filter(shown.indices.contains).map { shown[$0] } }
    func position(of row: Int32) -> Int? {
        if positions == nil { positions = Dictionary(uniqueKeysWithValues: shown.enumerated().map { ($1, $0) }) }
        return positions![row]
    }

    /// Shows other rows, with the same ones still chosen.
    func show(_ rows: [Int32], choose: Set<Int32>, top: (row: Int32, offset: CGFloat)?) {
        applying = true
        shown = rows; positions = nil; dragged = nil
        table.reloadData()
        let picked = choose.isEmpty ? IndexSet() : IndexSet(rows.indices.filter { choose.contains(rows[$0]) })
        table.selectRowIndexes(picked, byExtendingSelection: false)
        if let top, let i = position(of: top.row) { table.scroll(NSPoint(x: 0, y: table.rect(ofRow: i).minY + top.offset)) } else if let i = picked.first { table.scrollRowToVisible(i) } else if top == nil, !rows.isEmpty { table.scrollRowToVisible(0) }
        applying = false
        let now = picked.map { rows[$0] }
        if now != library.chosen { library.choose(now, last: nil, repeated: false) }
    }
    func reveal(_ row: Int32) { if let i = position(of: row) { table.scrollRowToVisible(i) } }
    /// The arrow in the header. None while the list goes by something else than a column.
    func showSort(_ s: (column: LibraryColumn, up: Bool)?) {
        for c in table.tableColumns { table.setIndicatorImage(c.identifier.rawValue == s?.column.rawValue ? NSImage(named: s!.up ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator") : nil, in: c) }
        table.highlightedTableColumn = s.flatMap { table.tableColumn(withIdentifier: .init($0.column.rawValue)) }
    }
    /// Draws the marks and colours of the rows on screen again, and of those the table keeps ready beside them.
    func refreshMarks() {
        var r = IndexSet(); table.enumerateAvailableRowViews { if $1 >= 0, $1 < shown.count { r.insert($1) } }
        let c = [table.column(withIdentifier: .init("name")), table.column(withIdentifier: .init("wave"))].filter { $0 >= 0 }
        if !r.isEmpty { table.reloadData(forRowIndexes: r, columnIndexes: IndexSet(c)) }
    }
    func refreshWave(_ ref: SampleRef) {
        guard let row = library.rows.rowOf[ref], let i = position(of: row) else { return }
        let c = table.column(withIdentifier: .init("wave"))
        if c >= 0, let v = table.view(atColumn: c, row: i, makeIfNecessary: false) as? WaveCell { v.peaks = library.outlines[ref] }
    }
    func startSearch(_ typed: String) { focusSearch(typed) }
    func enter() {
        table.window?.makeFirstResponder(table)
        if table.selectedRow < 0, !shown.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false); table.scrollRowToVisible(0) }
    }

    // MARK: Rows

    func numberOfRows(in t: NSTableView) -> Int { shown.count }

    static func text(_ r: Recording, _ c: LibraryColumn, _ bank: String) -> String {
        switch c {
        case .name: return r.name
        case .length: return r.frames == 0 ? "" : seconds(r.duration)
        case .loop: return r.hasLoop ? "Loop" : ""
        case .channels:
            if r.frames == 0 { return "" }
            switch r.pairing { case .mono: return "Mono"; case .twoChannel, .pair: return "Stereo"; case .probablePair: return "Stereo?"; case .otherSideMissing: return "Other side missing" }
        case .rate: return r.rate == 0 ? "" : "\((Double(r.rate) / 1000).formatted(.number.precision(.fractionLength(0...2)))) kHz"
        case .bank: return bank
        case .wave: return ""
        }
    }
    static func spoken(_ r: Recording, _ bank: String, check: Bool) -> String {
        ([r.name, r.frames > 0 ? String(format: "%.2f seconds", r.duration) : nil, r.hasLoop ? "loop" : nil, r.isStereo ? r.pairing == .probablePair ? "probably stereo" : "stereo" : r.pairing == .otherSideMissing ? "other side missing" : "mono", "bank \(bank)", check ? "check by ear" : nil] as [String?]).compactMap { $0 }.joined(separator: ", ")
    }

    func tableView(_ t: NSTableView, viewFor col: NSTableColumn?, row: Int) -> NSView? {
        guard let col, let c = LibraryColumn(rawValue: col.identifier.rawValue), shown.indices.contains(row) else { return nil }
        let r = library.rows.catalog.recordings[Int(shown[row])], id = col.identifier
        if c == .wave {
            let v = t.makeView(withIdentifier: id, owner: nil) as? WaveCell ?? { let v = WaveCell(); v.identifier = id; v.setAccessibilityElement(false); return v }()
            v.peaks = library.outlines[r.left]; v.isAway = !library.isConnected
            return v
        }
        let v = t.makeView(withIdentifier: id, owner: nil) as? TextCell ?? TextCell(id, right: Self.columns.first { $0.id == c }!.right, hasMark: c == .name)
        let bank = library.rows.bankNames.indices.contains(r.left.bank) ? library.rows.bankNames[r.left.bank] : ""
        v.textField!.stringValue = Self.text(r, c, bank)
        v.normal = c == .name && library.isConnected && r.frames > 0 ? .labelColor : .quiet
        if c == .name {
            let check = library.needsCheck(r)
            v.mark.image = check ? NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: "Check by ear") : nil
            v.mark.toolTip = check ? "Check by ear: the sound of this compressed recording is not certain." : nil
            v.toolTip = r.name
            v.textField!.setAccessibilityLabel(Self.spoken(r, bank, check: check))
            let i = shown[row]
            v.setAccessibilityCustomActions([
                .init(name: "Play") { [weak self] in self?.library.listen(to: i, play: true); return true },
                .init(name: "New Multisample") { [weak self] in self?.pick(i); self?.library.make(.newMultisample); return true },
                .init(name: "Export as WAV") { [weak self] in self?.pick(i); self?.library.askExport(); return true }])
        }
        if c == .channels { v.toolTip = r.pairing == .probablePair ? "Probably stereo. The names do not prove it." : r.pairing == .otherSideMissing ? "The name says left or right, but the other side was not found." : nil }
        return v
    }
    private func pick(_ i: Int32) { if let p = position(of: i), !table.selectedRowIndexes.contains(p) { table.selectRowIndexes([p], byExtendingSelection: false) } }
    @objc private func playRow() { if shown.indices.contains(table.clickedRow) { library.listen(to: shown[table.clickedRow], play: true) } }

    func tableViewSelectionDidChange(_ n: Notification) {
        guard !applying else { return }
        dragged = nil
        let picked = table.selectedRowIndexes.map { shown[$0] }, e = NSApp.currentEvent
        library.choose(picked, last: table.isSelectingAll || table.selectedRow < 0 ? nil : shown[table.selectedRow], repeated: e?.type == .keyDown && e?.isARepeat == true)
    }
    func tableView(_ t: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
        guard let d = t.sortDescriptors.first, let c = d.key.flatMap(LibraryColumn.init) else { return }
        library.sort = (c, d.ascending)
    }

    // MARK: Menus

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ title: String, _ on: Bool = true, _ act: @escaping () -> Void) {
            let i = NSMenuItem(title: title, action: on ? #selector(runItem(_:)) : nil, keyEquivalent: "")
            i.target = self; i.representedObject = act; m.addItem(i)
        }
        if m === table.headerView?.menu {
            for c in table.tableColumns where c.identifier.rawValue != "name" { add(c.title) { [weak self] in c.isHidden.toggle(); self?.resized() }; m.items.last!.state = c.isHidden ? .off : .on }
            return
        }
        guard shown.indices.contains(table.clickedRow) else { return }
        // A right click outside the selection means the row under the pointer.
        if !table.selectedRowIndexes.contains(table.clickedRow) { table.selectRowIndexes([table.clickedRow], byExtendingSelection: false) }
        let row = shown[table.clickedRow], r = library.rows.catalog.recordings[Int(row)], n = library.chosenCount, on = library.isConnected && library.work == nil
        add("Play", library.isConnected) { [library] in library.listen(to: row, play: true) }
        if library.chosenDoubts > 0 { add(n > 1 ? "Keep Best Guess for \(library.chosenDoubts.formatted())" : "Keep Best Guess") { [library] in library.keepBestGuesses() } }
        m.addItem(.separator())
        add("New Multisample…", on) { [library] in library.make(.newMultisample) }
        add("Add to Current Multisample…", on) { [library] in library.make(.currentMultisample) }
        add("New Drum Kit…", on) { [library] in library.make(.newDrumKit) }
        add(n > 1 ? "Export \(n.formatted()) as WAV…" : "Export as WAV…", on) { [library] in library.askExport() }
        m.addItem(.separator())
        if let g = library.groupName(of: row) { add("Show “\(g)”") { [library] in library.showGroup(of: row) } }
        if r.right != nil, n == 1 { add("Swap Left and Right") { [library] in library.swapSides() }; add("Separate Left and Right") { [library] in library.separateSides() } }
        add(n > 1 ? "Copy Names" : "Copy Name") { [library] in library.copyNames() }
        add("Show Bank in Finder", library.isConnected) { [library] in library.showBank(of: r) }
    }
    @objc private func runItem(_ i: NSMenuItem) { (i.representedObject as? () -> Void)?() }

    // MARK: Dragging out

    /// Up to this many rows become files of their own; more become one folder.
    static let mostFiles = 50
    private enum Promise { case file(Recording, String, LibraryAudio), folder(LibraryExport.Plan, LibraryAudio) }

    func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard library.isConnected, let audio = library.audio, let banks = library.library else { return nil }
        let all = t.selectedRowIndexes.contains(row) ? t.selectedRowIndexes : [row], picked = all.map { shown[$0] }
        if dragged?.chosen != picked {
            // One plan for all, so that two recordings of one name get different file names.
            dragged = (picked, LibraryExport.plan(picked.map { library.rows.catalog.recordings[Int($0)] }.filter { $0.frames > 0 }, in: banks))
        }
        let plan = dragged!.plan
        if picked.count > Self.mostFiles {
            guard row == all.first else { return nil }
            let p = NSFilePromiseProvider(fileType: UTType.folder.identifier, delegate: self)
            p.userInfo = Promise.folder(plan, audio)
            return p
        }
        let r = library.rows.catalog.recordings[Int(shown[row])]
        guard let item = plan.items.first(where: { $0.recording.id == r.id }) else { return nil }
        let p = NSFilePromiseProvider(fileType: UTType.wav.identifier, delegate: self)
        p.userInfo = Promise.file(r, item.path, audio)
        return p
    }
    nonisolated func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType t: String) -> String {
        if case .file(_, let name, _) = p.userInfo as? Promise { return name }
        return "Arranger Bench Recordings"
    }
    /// The file is written only when the drop lands.
    nonisolated func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler done: @escaping (Error?) -> Void) {
        let promise = p.userInfo as? Promise
        Task {
            do {
                switch promise {
                case .file(let r, _, let audio): try await LibraryExport.write(r, audio: audio, to: url)
                case .folder(let plan, let audio):
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false); Companion.remove(for: url)
                    let r = await LibraryExport.run(plan, audio: audio, into: url)
                    if r.written < plan.items.count { await tell(r, plan.items.count, url) }
                case nil: throw CocoaError(.fileWriteUnknown)
                }
                done(nil)
            } catch { done(error); await library.fail(error) }
        }
    }
    private func tell(_ r: LibraryExport.Outcome, _ total: Int, _ url: URL) { let (t, l) = LibraryModel.summary(r, total); library.onMessage?(t, l, url) }
    nonisolated func operationQueue(for p: NSFilePromiseProvider) -> OperationQueue { Self.writer }
    private nonisolated static let writer: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; return q }()
}

struct LibraryListHost: NSViewRepresentable {
    let list: LibraryListController
    func makeNSView(context: Context) -> NSScrollView { list.scroll }
    func updateNSView(_ v: NSScrollView, context: Context) {}
    /// Never as tall as all its rows.
    func sizeThatFits(_ p: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions(by: CGSize(width: 800, height: 400)) }
}

/// The search field. AppKit, so that typing in the list can start a search without losing letters.
struct LibrarySearchField: NSViewRepresentable {
    let library: LibraryModel
    /// Passed in, so that the field follows when the search is cleared elsewhere.
    let text: String
    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        let library: LibraryModel
        init(_ l: LibraryModel) { library = l }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSSearchField { library.search = f.stringValue } }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
            switch s {
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertNewline(_:)): library.list.enter(); return true
            case #selector(NSResponder.cancelOperation(_:)):
                // First clears, then goes back to the list.
                if library.search.isEmpty { library.list.enter() } else { library.search = ""; c.stringValue = "" }
                return true
            default: return false
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(library) }
    func makeNSView(context: Context) -> NSSearchField {
        let f = NSSearchField()
        f.placeholderString = "Search recordings and instruments"; f.delegate = context.coordinator; f.sendsSearchStringImmediately = true
        f.setAccessibilityLabel("Search recordings and instruments")
        library.list.focusSearch = { [weak f] typed in
            guard let f else { return }
            f.window?.makeFirstResponder(f)
            guard let typed else { return }
            f.stringValue = typed; f.currentEditor()?.moveToEndOfDocument(nil)
            context.coordinator.library.search = typed
        }
        return f
    }
    func updateNSView(_ f: NSSearchField, context: Context) { if f.stringValue != text { f.stringValue = text } }
}
