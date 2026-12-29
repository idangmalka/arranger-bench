import Foundation

extension AppModel {
    /// What came of one open action, whatever kinds of files it held. It is told again as more of them are done, and each time
    /// takes the place of what it said before, so that there is one message that counts every file.
    struct OpenReport {
        let id = UUID()
        /// Files given or found that this app could be expected to open, how many of them could not be, and how many were left out
        /// although nothing was wrong with them.
        var total = 0, failed = 0, left = 0
        var project: String?, style: String?, samples = 0, banks = 0
        /// The one style picked, if just that failed.
        var badStyle: String?
        /// More projects than one were given.
        var hasSpareProjects = false
        /// Needs a look; worth saying, but nothing is wrong.
        var problems: [String] = [], aside: [String] = []
        /// The style's own line, and whether it needs a look.
        var styleLine: String?, isSerious = false
        var action: Notice.Action?
        /// Its recordings are still being read, so there will be more to say.
        var isReading = false
        /// Trouble with the banks that came in meanwhile.
        var isUnsaid = false

        var isEmpty: Bool { project == nil && style == nil && samples == 0 && banks == 0 }
        var title: String {
            func files(_ n: Int, _ what: String) -> String { "\(n.formatted()) \(what)\(n == 1 ? "" : "s")" }
            if hasSpareProjects, project != nil { return "Only one project was opened" }
            let names = [project.map { "“\($0)”" }, style.map { "“\($0)”" }].compactMap { $0 }
            if isEmpty { return failed > 1 ? "\(files(failed, "file")) can't be opened" : badStyle.map { "“\($0)” can't be opened" } ?? (left > 0 ? "No files were opened" : failed == 1 && total <= 1 ? "The file can't be opened" : "No samples were opened") }
            if !names.isEmpty { return "Opened " + (names + (samples > 0 ? [files(samples, "sample file")] : []) + (banks > 0 ? [files(banks, "sample bank")] : [])).formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }
            if failed + left > 0, samples > 0 { return "Opened \((samples + banks).formatted()) of \(total.formatted()) files" }
            return samples == 0 ? "Opened \(files(banks, "sample bank")) in the Library" : "Opened \(files(samples, "sample file"))" + (banks > 0 ? " and \(files(banks, "sample bank"))" : "")
        }
        /// Where the title does not count the files that failed, that stands beside it.
        var summary: String? {
            func were(_ n: Int) -> String { "\(n.formatted()) \(n == 1 ? "was" : "were") left out" }
            // “Opened 2 of 6 files” has the total already.
            let of = samples > 0 && project == nil && style == nil ? "" : " of \(total.formatted()) files", isSaid = isEmpty && (failed > 1 || left == 0 && (failed == 0 || total <= 1 || badStyle != nil))
            let count = isSaid && left == 0 || failed + left == 0 ? nil : isSaid ? "\(were(left))." : failed == 0 ? "\(left.formatted())\(of) \(left == 1 ? "was" : "were") left out." : "\(failed.formatted())\(of) can't be opened\(left > 0 ? ", and \(were(left))" : "")."
            let all = [count, styleLine].compactMap { $0 }
            return all.isEmpty ? nil : all.joined(separator: " ")
        }
        mutating func add(_ f: Found) { total += f.count; failed += f.missed - f.left; left += f.left; problems += f.skipped }
    }

    func tell(_ r: OpenReport) {
        keep(r)
        announce(r.title, r.problems + r.aside, summary: r.summary, warning: r.isSerious || r.failed + r.left > 0 || !r.problems.isEmpty, action: r.action, id: r.id)
    }
    /// The stored report is the only one that counts: its recordings and its banks are read at the same time, and either may be done first.
    func keep(_ r: OpenReport) {
        if let i = reports.firstIndex(where: { $0.id == r.id }) { reports[i] = r; return }
        reports = reports.suffix(19) + [r]
    }
    /// Banks that could not be read, or something about their key map. False if the action they were opened by is not known any more.
    func addBankTrouble(_ id: UUID, unread: Int, _ lines: [String]) -> Bool {
        guard var r = reports.first(where: { $0.id == id }) else { return false }
        r.failed += unread; r.banks -= unread; r.problems += lines; r.isUnsaid = r.isReading
        if r.isReading { keep(r) } else { tell(r) }
        return true
    }
    /// Reading can be cancelled, and then nothing else would tell what became of the banks.
    func endReading(_ id: UUID, unopened: Int) {
        guard var r = reports.first(where: { $0.id == id }), r.isReading else { return }
        r.isReading = false; r.aside.append("\(unopened) sample file\(unopened == 1 ? " was" : "s were") not opened.")
        if r.isUnsaid { r.isUnsaid = false; tell(r) } else { keep(r) }
    }
}
