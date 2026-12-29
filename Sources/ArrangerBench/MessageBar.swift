import AppKit
import SwiftUI

extension AppModel {
    /// News that does not interrupt: a result, or something that needs a look. Only choices and lost work get an alert.
    struct Notice: Identifiable {
        var id = UUID(); var title: String; var lines: [String]
        /// One line shown beside the title, whatever the details are.
        var summary: String? = nil
        var reveal: URL? = nil
        /// Nil lets the bar decide: news with details and nothing to show in Finder needs a look.
        var warning: Bool? = nil
        /// One thing to do about it, such as Show in Library.
        var action: Action? = nil
        /// News that was still on screen when this came, newest first, so that nothing is lost unread.
        var earlier: [Notice] = []
        /// How many more there were before those.
        var older = 0
        struct Action { var title: String; var run: @MainActor () -> Void }

        var isWarning: Bool { warning ?? (reveal == nil && !lines.isEmpty) }
        /// Numbered lines are instructions, and stay in order.
        var areSteps: Bool { !lines.isEmpty && lines.enumerated().allSatisfy { $1.hasPrefix("\($0 + 1). ") } }
    }

    /// One reason, and every line that gives it.
    struct Cause: Equatable, Identifiable {
        var text: String, lines: [String], areFiles = false, isSentence = false
        /// The reason with how often it is given.
        var title: String { isSentence ? "\(lines.count.formatted()) files \(text)" : areFiles ? "\(lines.count.formatted()) files: \(text)" : "\(text) (\(lines.count.formatted()) times)" }
        var id: String { lines[0] }
        /// Puts lines together that differ only in a file, a “name” or a number.
        static func group(_ lines: [String]) -> [Cause] {
            let file = "^“?[^:“”]{1,120}?\\.(?i:\((AppModel.audioTypes + AppModel.bankTypes + AppModel.styleTypes).joined(separator: "|")))”?(?= )"
            var out: [(key: String, cause: Cause)] = [], place: [String: Int] = [:]
            for l in lines {
                var k = l, isFile = false, isSentence = false
                if let r = k.range(of: #"^(“[^”]{1,120}”|[^:“”]{1,120}\.[A-Za-z0-9]{2,5}): "#, options: .regularExpression) { k.removeSubrange(r); isFile = true } else if let r = k.range(of: file, options: .regularExpression) { 
                    // “A.wav” is empty, and with others: 3 files are empty.
                    // Not where it says what one file is, such as a pad.
                    let rest = k[r.upperBound...]
                    if rest.hasPrefix(" is "), !rest.hasPrefix(" is a ") { k = "are " + k[r.upperBound...].dropFirst(4); isSentence = true } else { k.replaceSubrange(r, with: "“…”") }
                }
                let said = k
                k = k.replacingOccurrences(of: "“[^”]*”", with: "“…”", options: .regularExpression).replacingOccurrences(of: "[0-9][0-9.,]*(?![A-Za-z.])", with: "…", options: .regularExpression)
                let key = (isFile ? "file " : "") + k
                if let i = place[key] { out[i].cause.lines.append(l); if out[i].cause.text != sentence(said, isSentence) { out[i].cause.text = sentence(k, isSentence) }; continue }
                place[key] = out.count
                out.append((key, Cause(text: sentence(said, isSentence), lines: [l], areFiles: isFile, isSentence: isSentence)))
            }
            return out.map { $0.cause.lines.count == 1 ? Cause(text: $0.cause.lines[0], lines: $0.cause.lines) : $0.cause }
        }
        private static func sentence(_ s: String, _ goesOn: Bool) -> String { goesOn ? s : s.prefix(1).uppercased() + s.dropFirst() }
    }

    /// The work that has the window now. Shown with a count where there is one.
    struct Progress { var text: String; var done: Int? = nil; var total: Int? = nil; var cancel: (() -> Void)? = nil }
}

/// Tells work on other threads to stop, and hears how far it is.
final class Job: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0, over = false
    var done: Int { lock.withLock { count } }
    var isStopped: Bool { lock.withLock { over } }
    func step() { lock.withLock { count += 1 } }
    func stop() { lock.withLock { over = true } }
}

/// The bar above every workspace. It stays until it is closed or newer news arrives.
struct MessageBar: View {
    @EnvironmentObject var model: AppModel
    let notice: AppModel.Notice
    private var isAlone: Bool { notice.lines.count == 1 && notice.summary == nil && notice.earlier.isEmpty }
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: notice.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(notice.isWarning ? .orange : .green).accessibilityLabel(notice.isWarning ? "Needs a look" : "Done")
            // A single short line needs no details to open.
            if isAlone, let l = notice.lines.first {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { title; Text(l.leftToRight).lineLimit(1).fixedSize(); Spacer(minLength: 0) }
                    HStack(spacing: 10) { title; Spacer(minLength: 0); details }
                }
            } else { title; if let s = notice.summary { Text(s).lineLimit(1).help(s) }; Spacer(minLength: 0); if !notice.lines.isEmpty || !notice.earlier.isEmpty { details } }
            if let a = notice.action { Button(a.title) { model.act(on: notice) } }
            if let u = notice.reveal { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
            Button { model.notice = nil } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Close this message").accessibilityLabel("Close message")
        }.controlSize(.small).padding(.horizontal, 12).frame(height: 36)
            .background(.bar)
            .accessibilityElement(children: .contain).accessibilityLabel("Message")
    }
    private var title: some View { Text(notice.title.leftToRight).fontWeight(.semibold).lineLimit(1).truncationMode(.middle).layoutPriority(1).help(notice.title) }
    private var details: some View {
        Button(model.showsDetails ? "Hide \(notice.areSteps ? "Steps" : "Details")" : notice.areSteps ? "Import Steps" : "Show Details") { model.showsDetails.toggle() }
    }
}

extension EnvironmentValues {
    /// Open details have left the workspace less than it needs to show everything.
    @Entry var isShort = false
}

/// The message bar, its details, and the workspace below. The details take what the workspace can spare and push it down. Where that is
/// too little, they lie over it, because a workspace squeezed below its smallest height would slide under them with half of its buttons.
struct NewsArea<Workspace: View>: View {
    @EnvironmentObject var model: AppModel
    /// The least height that the workspace can live with while the details are open.
    var least = NewsArea.least
    @ViewBuilder let workspace: Workspace
    /// What the details need. A scroll view does not say so itself.
    @State private var height: CGFloat = 0
    /// The tallest workspace, Samples, needs this much to show everything.
    static var least: CGFloat { 575 }
    var body: some View {
        VStack(spacing: 0) {
            if let n = model.notice { MessageBar(notice: n); Divider() }
            GeometryReader { g in
                let shown = model.showsDetails && model.notice != nil, room = g.size.height - least, pushes = room >= Self.lowest, tall = min(Self.panel(height), pushes ? room : .infinity)
                workspace.environment(\.isShort, g.size.height - (shown && pushes ? tall : 0) < Self.least).padding(.top, shown && pushes ? tall : 0).frame(width: g.size.width, height: g.size.height)
                if shown, let n = model.notice {
                    VStack(spacing: 0) {
                        ScrollView { MessageDetails(notice: n).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 } }
                        Divider()
                    }.frame(width: g.size.width, height: tall).background(Color(nsColor: .windowBackgroundColor)).shadow(color: .black.opacity(pushes ? 0 : 0.25), radius: 8, y: 3)
                }
            }
        }
    }
    /// Lower than this, too little can be read at once. Longer details scroll.
    static var lowest: CGFloat { 80 }
    /// At least the height of a row of buttons, so that none is covered by half.
    static func panel(_ needed: CGFloat) -> CGFloat { min(max(needed + 1, 44), 240) }
}

/// Everything a message has to say.
struct MessageDetails: View {
    @EnvironmentObject var model: AppModel
    let notice: AppModel.Notice
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The bar may be too narrow for the whole line.
            if let s = notice.summary { Text(s) }
            NoticeDetails(notice: notice)
            // Older news is about other files, so it is kept apart and closed.
            if !notice.earlier.isEmpty || notice.older > 0 {
                DisclosureGroup("Earlier messages (\(notice.earlier.count + notice.older))") {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(notice.earlier) { n in
                            VStack(alignment: .leading, spacing: 6) { Text(n.title).font(.headline); if let s = n.summary { Text(s) }; NoticeDetails(notice: n)
                                if let a = n.action { Button(a.title) { model.act(on: n) }.controlSize(.small) }
                            }
                        }
                        if notice.older > 0 { Text("\(notice.older) older message\(notice.older == 1 ? " is" : "s are") no longer shown.").foregroundStyle(.secondary) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18).padding(.top, 6)
                }
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct NoticeDetails: View {
    let notice: AppModel.Notice
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if notice.areSteps { ForEach(Array(notice.lines.enumerated()), id: \.offset) { Text($0.element) } } else {
                ForEach(AppModel.Cause.group(notice.lines)) { c in
                    if c.lines.count == 1 { Text(c.text.leftToRight) } else {
                        DisclosureGroup(c.title) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(c.lines.prefix(200).enumerated()), id: \.offset) { Text($0.element.leftToRight) }
                                if c.lines.count > 200 { Text("and \(c.lines.count - 200) more") }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18)
                        }
                    }
                }
            }
        }.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}

/// Shown over the window while something runs. Quick work never shows it.
struct ProgressCard: View {
    let progress: AppModel.Progress
    @State private var visible = false
    var body: some View {
        VStack(spacing: 12) {
            Text(progress.text).fontWeight(.semibold)
            if let d = progress.done, let t = progress.total, t > 1 {
                VStack(spacing: 4) {
                    ProgressView(value: Double(min(d, t)), total: Double(t)).frame(height: 8).accessibilityLabel(progress.text)
                    Text("\(d.formatted()) of \(t.formatted())").monospacedDigit().foregroundStyle(.secondary)
                }
            } else { ProgressView().progressViewStyle(.linear) }
            if let c = progress.cancel { Button("Cancel", action: c).keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 320).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 10)).shadow(radius: 12, y: 4)
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
        .opacity(visible ? 1 : 0)
        .task { try? await Task.sleep(for: .seconds(0.3)); visible = true }
        .accessibilityElement(children: .contain)
    }
}
