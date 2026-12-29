import AppKit
import BenchCore
import SwiftUI

struct LibrarySidebar: View {
    /// Room for “All Recordings” with a count of five digits and a scroller that is always there. A width kept from before may be less.
    static let widths = 220.0...300.0
    static func width(_ w: Double) -> Double { min(max(w, widths.lowerBound), widths.upperBound) }
    let side: LibrarySide, library: LibraryModel
    var body: some View { VStack(spacing: 0) { SidebarHost(side: side, list: library.sidebar); LibraryProgress(side: side, library: library) } }
}

private struct SidebarHost: NSViewRepresentable {
    /// It redraws for its own object only, not each time the list selection moves.
    @ObservedObject var side: LibrarySide
    let list: LibrarySidebarController
    func makeNSView(context: Context) -> NSScrollView { list.scroll }
    func updateNSView(_ v: NSScrollView, context: Context) { list.show() }
    func sizeThatFits(_ p: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions(by: CGSize(width: 220, height: 400)) }
}

/// A line of the sidebar. AppKit keeps these, so each stays the same object as long as its place is there.
final class SidebarNode: NSObject {
    var name: String, detail = "", symbol = "", count = 0, problem: String?, fault = "", help: String, place: LibraryPlace?, children: [SidebarNode] = []
    /// A title above others, always open.
    var isTitle = false
    init(_ name: String, detail: String = "", _ symbol: String = "", _ count: Int = 0, problem: String? = nil, fault: String = "", help: String? = nil, place: LibraryPlace?, _ children: [SidebarNode] = []) {
        self.name = name; self.detail = detail; self.symbol = symbol; self.count = count; self.problem = problem; self.fault = fault
        self.help = help ?? ([detail.isEmpty ? name : "\(name), \(detail)", problem].compactMap { $0 }.joined(separator: "\n")); self.place = place; self.children = children
    }
    /// The second line. Where something is missing, that and the bank, which is all there is room for. The help has the rest.
    var second: String { fault.isEmpty ? detail : ([fault] + detail.components(separatedBy: " · ").suffix(1)).filter { !$0.isEmpty }.joined(separator: " · ") }
    var spoken: String { "\(name)\(second.isEmpty ? "" : ", \(second.replacingOccurrences(of: "–", with: " to "))"), \(count.formatted())\(problem.map { ", \($0)" } ?? "")" }
    var looks: [String] { [name, fault, detail, symbol, "\(count)", problem ?? "", help] }
}

final class SidebarCell: NSTableCellView {
    let count = NSTextField(labelWithString: ""), detail = NSTextField(labelWithString: ""), warning = NSImageView()
    private var symbolWidth: NSLayoutConstraint!, warningWidth: NSLayoutConstraint!, nameMiddle: NSLayoutConstraint!
    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        let name = NSTextField(labelWithString: ""), symbol = NSImageView()
        name.lineBreakMode = .byTruncatingTail; name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        count.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular); count.textColor = .quiet
        warning.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil); warning.contentTintColor = .quiet; warning.symbolConfiguration = .init(pointSize: 10, weight: .regular)
        detail.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular); detail.textColor = .quiet
        detail.lineBreakMode = .byTruncatingTail; detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for v in [symbol, name, detail, warning, count] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        textField = name; imageView = symbol
        symbolWidth = symbol.widthAnchor.constraint(equalToConstant: 20)
        warningWidth = warning.widthAnchor.constraint(equalToConstant: 0)
        nameMiddle = name.centerYAnchor.constraint(equalTo: centerYAnchor)
        for v in [symbol, count] { v.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true }
        NSLayoutConstraint.activate([nameMiddle, detail.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 8), warning.leadingAnchor.constraint(equalTo: name.leadingAnchor), warning.centerYAnchor.constraint(equalTo: detail.centerYAnchor), detail.leadingAnchor.constraint(equalTo: warning.trailingAnchor), detail.trailingAnchor.constraint(lessThanOrEqualTo: count.leadingAnchor, constant: -4),
            symbol.leadingAnchor.constraint(equalTo: leadingAnchor), symbolWidth, warningWidth, name.leadingAnchor.constraint(equalTo: symbol.trailingAnchor, constant: 4),
            count.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 4), count.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)])
    }
    required init?(coder: NSCoder) { nil }
    func show(_ n: SidebarNode) {
        textField!.stringValue = n.name; detail.stringValue = n.second; detail.isHidden = n.second.isEmpty; nameMiddle.constant = n.second.isEmpty ? 0 : -8; textField!.textColor = n.isTitle || n.place == nil ? .quiet : .labelColor
        textField!.font = .systemFont(ofSize: n.isTitle ? NSFont.smallSystemFontSize : NSFont.systemFontSize, weight: n.isTitle ? .semibold : .regular)
        imageView!.image = n.symbol.isEmpty ? nil : NSImage(systemSymbolName: n.symbol, accessibilityDescription: nil); symbolWidth.constant = n.symbol.isEmpty ? 0 : 20
        // “3 of 25 slices” has the number already.
        let isCounted = n.fault.hasPrefix("\(n.count.formatted()) of ")
        count.stringValue = n.place == nil || isCounted ? "" : n.count.formatted()
        // The mark stands before the words it is about, not before the number of recordings.
        warning.isHidden = n.fault.isEmpty; warningWidth.constant = warning.isHidden ? 0 : 16
        toolTip = n.isTitle ? nil : n.help
        textField!.setAccessibilityLabel(n.place == nil ? n.name : n.spoken); count.setAccessibilityElement(false); detail.setAccessibilityElement(false)
    }
}

/// The places to look at. AppKit, as the list is: a SwiftUI list moves its rows while the table under it is working out its
/// height. AppKit warns about that and says it will not allow it for ever.
@MainActor final class LibrarySidebarController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let outline = NSOutlineView(), scroll = NSScrollView()
    private unowned let library: LibraryModel
    private var titles: [SidebarNode] = [], isApplying = false
    private var side: LibrarySide { library.side }

    init(_ l: LibraryModel) {
        library = l
        super.init()
        let c = NSTableColumn(identifier: .init("place"))
        outline.addTableColumn(c); outline.outlineTableColumn = c; outline.headerView = nil; outline.autoresizesOutlineColumn = false; outline.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        outline.style = .sourceList; outline.rowSizeStyle = .custom; outline.rowHeight = 26; outline.usesAutomaticRowHeights = false; outline.allowsMultipleSelection = true; outline.indentationPerLevel = 12
        outline.dataSource = self; outline.delegate = self; outline.setAccessibilityLabel("Places")
        let menu = NSMenu(); menu.delegate = self; outline.menu = menu
        scroll.documentView = outline; scroll.hasVerticalScroller = true; scroll.drawsBackground = false; scroll.automaticallyAdjustsContentInsets = false; scroll.contentInsets.top = 8
    }

    private func nodes() -> [SidebarNode] {
        func kind(_ name: String, _ symbol: String, _ place: LibraryPlace, _ rows: [LibrarySide.Row]) -> [SidebarNode] {
            let left = side.shown(rows)
            return rows.isEmpty ? [] : [SidebarNode(name, symbol, left.count, help: left.count < rows.count ? "\(left.count.formatted()) of \(rows.count.formatted()) match the search." : nil, place: place, left.map { SidebarNode($0.name, detail: $0.detail, $0.isExact ? "checkmark.seal" : symbol, $0.count, problem: $0.problem, fault: $0.fault, place: $0.place) })]
        }
        var top = [SidebarNode("All Recordings", "waveform", side.total, place: .all)]
        top += kind("Instruments", "pianokeys", .instruments, side.instruments) + kind("Loops", "repeat", .loops, side.loops) + kind("Folders", "folder", .folders, side.folders)
        if side.checks > 0 { top.append(SidebarNode("Check by Ear", "questionmark.circle", side.checks, help: "\(many(side.checks, "recording")) whose sound is a best guess. All of them can be used without checking.", place: .check)) }
        if side.copies > 0 { top.append(SidebarNode("Exact Copies", "square.on.square", side.copies, help: "\(many(side.copies, "copy", "copies")) of recordings that are in the banks more than once. They take \(bytes(side.copyBytes)).", place: .copies)) }
        var banks = side.banks.map { SidebarNode($0.name, "internaldrive", $0.count, problem: $0.problem, fault: $0.fault, place: $0.place) }
        if !side.missing.isEmpty {
            banks.append(SidebarNode("Not here: \(side.missing.prefix(4).joined(separator: ", "))\(side.missing.count > 4 ? " and \(side.missing.count - 4) more" : "")", "exclamationmark.triangle", help: "These numbers are left out in the row of banks: \(side.missing.joined(separator: ", "))", place: nil))
        }
        let all = [SidebarNode("Library", place: nil, top), SidebarNode("Banks", place: nil, banks)]
        for t in all { t.isTitle = true }
        return all
    }
    /// Shows what `side` has now. Lines that stay keep their place, and so does the list.
    func show() {
        let new = nodes()
        func same(_ a: [SidebarNode], _ b: [SidebarNode]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0.place == $1.place && same($0.children, $1.children) } }
        isApplying = true; defer { isApplying = false }
        if same(titles, new) {
            func update(_ a: SidebarNode, _ b: SidebarNode) {
                if a.looks != b.looks {
                    a.name = b.name; a.detail = b.detail; a.symbol = b.symbol; a.count = b.count; a.problem = b.problem; a.fault = b.fault; a.help = b.help
                    let i = outline.row(forItem: a)
                    if i >= 0 { (outline.view(atColumn: 0, row: i, makeIfNecessary: false) as? SidebarCell)?.show(a) }
                }
                for (x, y) in zip(a.children, b.children) { update(x, y) }
            }
            for (a, b) in zip(titles, new) { update(a, b) }
        } else {
            let at = scroll.contentView.bounds.origin
            titles = new
            outline.reloadData()
            for t in titles { outline.expandItem(t); for n in t.children where n.place.map(side.open.contains) == true { outline.expandItem(n) } }
            scroll.contentView.scroll(to: at); scroll.reflectScrolledClipView(scroll.contentView)
        }
        for t in titles { for n in t.children where !n.children.isEmpty && outline.isItemExpanded(n) != side.open.contains(n.place!) { if side.open.contains(n.place!) { outline.expandItem(n) } else { outline.collapseItem(n) } } }
        choose()
    }
    private func choose() {
        let picked = IndexSet((0..<outline.numberOfRows).filter { (outline.item(atRow: $0) as? SidebarNode)?.place.map(side.places.contains) == true })
        if picked != outline.selectedRowIndexes { outline.selectRowIndexes(picked, byExtendingSelection: false) }
    }

    // MARK: Lines

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem i: Any?) -> Int { (i as? SidebarNode)?.children.count ?? titles.count }
    func outlineView(_ o: NSOutlineView, child n: Int, ofItem i: Any?) -> Any { (i as? SidebarNode)?.children[n] ?? titles[n] }
    func outlineView(_ o: NSOutlineView, isItemExpandable i: Any) -> Bool { let n = i as! SidebarNode; return n.isTitle || !n.children.isEmpty }
    func outlineView(_ o: NSOutlineView, isGroupItem i: Any) -> Bool { (i as! SidebarNode).isTitle }
    func outlineView(_ o: NSOutlineView, shouldShowOutlineCellForItem i: Any) -> Bool { !(i as! SidebarNode).isTitle }
    func outlineView(_ o: NSOutlineView, shouldCollapseItem i: Any) -> Bool { !(i as! SidebarNode).isTitle }
    func outlineView(_ o: NSOutlineView, shouldSelectItem i: Any) -> Bool { (i as! SidebarNode).place != nil }
    func outlineView(_ o: NSOutlineView, heightOfRowByItem i: Any) -> CGFloat { (i as! SidebarNode).second.isEmpty ? 26 : 38 }
    func outlineView(_ o: NSOutlineView, viewFor c: NSTableColumn?, item i: Any) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("place"), v = o.makeView(withIdentifier: id, owner: nil) as? SidebarCell ?? SidebarCell(id)
        v.show(i as! SidebarNode)
        return v
    }
    func outlineViewSelectionDidChange(_ n: Notification) {
        guard !isApplying else { return }
        let picked = Set(outline.selectedRowIndexes.compactMap { (outline.item(atRow: $0) as? SidebarNode)?.place })
        // Folding up over a chosen line only takes its mark away. The list stays on that place, and unfolding shows the mark again.
        let folded = side.places.intersection(titles.flatMap(\.children).filter { !outline.isItemExpanded($0) }.flatMap(\.children).compactMap(\.place))
        if !folded.isEmpty, picked == side.places.subtracting(folded) { return }
        // Clicking beside the rows must not empty the list. Not from in here, because this may show other lines.
        DispatchQueue.main.async { self.side.places = picked.isEmpty ? [.all] : picked; self.show() }
    }
    func outlineViewItemDidExpand(_ n: Notification) { fold(n, true) }
    func outlineViewItemDidCollapse(_ n: Notification) { fold(n, false) }
    private func fold(_ n: Notification, _ open: Bool) {
        guard !isApplying, let p = (n.userInfo?["NSObject"] as? SidebarNode)?.place else { return }
        if open { side.open.insert(p) } else { side.open.remove(p) }
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        guard case .bank(let i)? = (outline.item(atRow: outline.clickedRow) as? SidebarNode)?.place, let l = library.library, l.banks.indices.contains(i) else { return }
        for (title, act) in [("Export Bank as WAV…", { [library] in library.askExport(bank: i) }), ("Show in Finder", { NSWorkspace.shared.activateFileViewerSelecting([l.banks[i].url]) })] as [(String, () -> Void)] {
            let x = NSMenuItem(title: title, action: #selector(run(_:)), keyEquivalent: ""); x.target = self; x.representedObject = act; m.addItem(x)
        }
    }
    @objc private func run(_ i: NSMenuItem) { (i.representedObject as? () -> Void)?() }
}
