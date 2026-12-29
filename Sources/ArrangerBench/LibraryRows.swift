import BenchCore
import Foundation

/// A place in the sidebar. Several can be chosen; the list then shows what is in any of them.
enum LibraryPlace: Hashable { case all, instruments, loops, folders, group(String), bank(Int), check, copies }

struct LibraryFilter: Equatable {
    enum Length: CaseIterable {
        case tiny, short, medium, long
        var title: String { switch self { case .tiny: "Under 0.5 s"; case .short: "0.5 to 2 s"; case .medium: "2 to 10 s"; case .long: "Over 10 s" } }
        static func of(_ s: Double) -> Length { s < 0.5 ? .tiny : s < 2 ? .short : s <= 10 ? .medium : .long }
    }
    enum Loop: String, CaseIterable { case any = "Loop or Not", yes = "Has a Loop", no = "No Loop Stored" }
    enum Channels: String, CaseIterable { case any = "Mono and Stereo", stereo = "Stereo", mono = "Mono", missing = "Other Side Missing" }
    var lengths = Set<Length>(), loop = Loop.any, channels = Channels.any
    /// Leaves out what is not known to sound right: decoded from the audio alone with several answers, also when the best guess was kept without listening, or not decoded at all.
    var soundOnly = false
    var isOn: Bool { self != LibraryFilter() }

    func keeps(_ r: Recording) -> Bool {
        guard lengths.isEmpty || lengths.contains(.of(r.duration)), loop == .any || r.hasLoop == (loop == .yes) else { return false }
        switch channels { case .any: return true; case .stereo: return r.isStereo; case .mono: return !r.isStereo; case .missing: return r.pairing == .otherSideMissing }
    }
}

enum LibraryColumn: String, CaseIterable { case name, wave, length, loop, channels, rate, bank }

/// Everything the screen needs that takes time to work out. Made away from the main thread, then shown in one go.
struct LibraryRows: Sendable {
    var catalog = Catalog(), bankNames: [String] = []
    /// Which row holds a sample, whether as its left or right side or as a copy.
    private(set) var rowOf: [SampleRef: Int32] = [:]
    /// Place in the alphabet, with numbers in order: Kick 2 before Kick 10.
    private(set) var nameRank: [Int32] = []
    private(set) var groupAt: [String: Int] = [:]
    private(set) var bankCounts: [Int] = [], copyRows: [Int32] = []
    /// Copies that could be left out, and the room they take in the banks.
    private(set) var spare = (count: 0, bytes: 0)
    /// The first group a row belongs to.
    private(set) var groupOf: [Int32: Int] = [:]
    /// What tells each group from others of its name, in the order of the groups, and whether its own name says nothing: a number, or only its keys.
    private(set) var details: [(text: String, isBare: Bool)] = []
    var count: Int { catalog.recordings.count }

    init() {}
    init(_ catalog: Catalog, _ library: BankLibrary) {
        self.catalog = catalog
        let r = catalog.recordings
        bankNames = library.banks.map { $0.url.deletingPathExtension().lastPathComponent }
        rowOf.reserveCapacity(r.count * 2)
        bankCounts = Array(repeating: 0, count: library.banks.count)
        for i in r.indices {
            rowOf[r[i].left] = Int32(i)
            if let x = r[i].right { rowOf[x] = Int32(i) }
        }
        for i in r.indices {
            var banks = [r[i].left.bank]
            if let x = r[i].right?.bank, x != banks[0] { banks.append(x) }
            for c in r[i].copies { if rowOf[c] == nil { rowOf[c] = Int32(i) }; if !banks.contains(c.bank) { banks.append(c.bank) } }
            for b in banks where bankCounts.indices.contains(b) { bankCounts[b] += 1 }
            let extra = Self.spareCopies(r[i], library)
            if !extra.isEmpty { copyRows.append(Int32(i)); spare.count += extra.count; spare.bytes += extra.reduce(0) { $0 + (Self.sample($1, library)?.audioBytes ?? 0) } }
        }
        let keys = r.map { Self.sortKey($0.name) }, order = r.indices.sorted { (keys[$0], $0) < (keys[$1], $1) }
        nameRank = Array(repeating: 0, count: r.count)
        for (n, i) in order.enumerated() { nameRank[i] = Int32(n) }
        for (g, x) in catalog.groups.enumerated() {
            groupAt[x.id] = g
            for m in x.members where groupOf[Int32(m)] == nil { groupOf[Int32(m)] = g }
        }
        details = Self.details(catalog, bankNames)
    }

    /// A recording's name where the group's own says nothing, the keys or the length, and the bank it begins in. No two groups
    /// of one name and one place in the sidebar get the same.
    private static func details(_ c: Catalog, _ bankNames: [String]) -> [(text: String, isBare: Bool)] {
        struct Line: Hashable { var place: LibraryPlace, name: String, text: String }
        let groups = c.groups.map { g in (group: g, all: g.members.filter(c.recordings.indices.contains).map { c.recordings[$0] }) }
        let ranges = c.groups.map { g in c.keyRange(of: g).map { $0.count == 1 ? noteName($0.lowerBound) : "\(noteName($0.lowerBound)) to \(noteName($0.upperBound))" } }
        func says(_ s: String) -> Bool { s.filter(\.isLetter).count >= 3 }
        let shared = Dictionary(c.groups.map { (Line(place: place(of: $0.kind), name: $0.name, text: ""), 1) }, uniquingKeysWith: +)
        func make(_ i: Int, exact: Bool) -> String {
            let (g, all) = groups[i]
            guard let first = all.first else { return "" }
            var parts: [String] = []
            if !says(g.name) || g.name == ranges[i], let n = all.first(where: { says($0.name) })?.name { parts.append("“\(n)”") }
            if let k = ranges[i] { if k != g.name { parts.append(k.replacingOccurrences(of: " to ", with: "–")) } } else if g.kind == .slices { parts.append(seconds(all.reduce(0) { $0 + $1.duration })) }
            // How long its longest recording is tells a pluck from a pad, where the name tells nothing.
            if g.kind != .slices, !says(g.name) || g.name == ranges[i] || shared[Line(place: place(of: g.kind), name: g.name, text: "")]! > 1, let long = all.map(\.duration).max(), long > 0 {
                parts.append(String(format: long < 10 ? "%.1f s" : "%.0f s", long))
            }
            if bankNames.indices.contains(first.left.bank) { parts.append(bankNames[first.left.bank] + (exact ? " no. \(first.left.sample + 1)" : "")) }
            return parts.joined(separator: " · ")
        }
        func line(_ i: Int, _ text: String) -> Line { Line(place: place(of: groups[i].group.kind), name: groups[i].group.name, text: text) }
        var out = groups.indices.map { make($0, exact: false) }
        let often = Dictionary(grouping: groups.indices) { line($0, out[$0]) }.values.filter { $0.count > 1 }
        for i in often.joined() { out[i] = make(i, exact: true) }
        // Two multisamples of a key map can hold the very same recordings.
        var seen: [Line: Int] = [:]
        for i in groups.indices { let l = line(i, out[i]), n = seen[l, default: 0] + 1; seen[l] = n; if n > 1 { out[i] += " (\(n))" } }
        return groups.indices.map { (out[$0], !groups[$0].group.name.contains(where: \.isLetter) || groups[$0].group.name == ranges[$0]) }
    }

    /// Nil for a recording whose bank has given its names but not its headers yet.
    private static func sample(_ s: SampleRef, _ library: BankLibrary) -> BankSample? {
        library.banks.indices.contains(s.bank) && library.banks[s.bank].samples.indices.contains(s.sample) ? library[s] : nil
    }
    /// The other side of a recording can hold the same audio. That is stereo, not waste.
    static func spareCopies(_ r: Recording, _ library: BankLibrary) -> [SampleRef] {
        guard !r.copies.isEmpty else { return [] }
        func side(_ s: SampleRef) -> (String, Character?) {
            let n = sample(s, library)?.name ?? "", t = n.hasSuffix(")") ? n.dropLast() : Substring(n)
            guard t.count > 1, let c = t.last, "LR".contains(c) else { return (n, nil) }
            return (String(t.dropLast()), c)
        }
        let own = side(r.left)
        return r.copies.filter { c in
            guard c != r.left, c != r.right else { return false }
            let s = side(c)
            return r.right != nil || !(s.0 == own.0 && s.1 != nil && own.1 != nil && s.1 != own.1)
        }
    }

    static func sortKey(_ s: String) -> String {
        let f = s.utf8.allSatisfy { $0 < 128 } ? s.lowercased() : s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var out: [UInt8] = [], run: [UInt8] = []
        func flush() { if !run.isEmpty { out += [UInt8](repeating: 48, count: max(0, 10 - run.count)) + run; run = [] } }
        for b in f.utf8 { if b >= 48, b <= 57 { run.append(b) } else { flush(); out.append(b) } }
        flush()
        return String(decoding: out, as: UTF8.self)
    }

    func group(_ id: String) -> RecordingGroup? { groupAt[id].map { catalog.groups[$0] } }

    /// The rows whose names hold every word, and those of a group whose own name does. With them, the groups that hold any of the first
    /// or have such a name. Nil for a search of nothing.
    func search(_ text: String) -> (rows: [Bool], groups: Set<String>)? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        var named = [Bool](repeating: false, count: count), groups = Set<String>()
        for i in catalog.search(text) { named[Int(i)] = true }
        var all = named
        for g in catalog.groups {
            let own = words.allSatisfy { g.name.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            if own { for m in g.members where all.indices.contains(m) { all[m] = true } }
            if own || g.members.contains(where: { named.indices.contains($0) && named[$0] }) { groups.insert(g.id) }
        }
        return (all, groups)
    }

    /// Nil means every row. In playing order for a single group.
    func rows(in places: Set<LibraryPlace>, marked: (Recording) -> Bool) -> [Int32]? {
        if places.isEmpty || places.contains(.all) { return nil }
        if places.count == 1, case .group(let id) = places.first! { var seen = Set<Int>(); return (group(id)?.members ?? []).filter { seen.insert($0).inserted }.map(Int32.init) }
        var on = [Bool](repeating: false, count: count), banks = Set<Int>()
        for p in places {
            switch p {
            case .all: break
            case .instruments, .loops, .folders: for g in catalog.groups where Self.place(of: g.kind) == p { for m in g.members { on[m] = true } }
            case .group(let id): for m in group(id)?.members ?? [] { on[m] = true }
            case .bank(let b): banks.insert(b)
            case .check: for i in on.indices where marked(catalog.recordings[i]) { on[i] = true }
            case .copies: for i in copyRows { on[Int(i)] = true }
            }
        }
        if !banks.isEmpty {
            for (i, r) in catalog.recordings.enumerated() where banks.contains(r.left.bank) || r.right.map({ banks.contains($0.bank) }) == true || r.copies.contains(where: { banks.contains($0.bank) }) { on[i] = true }
        }
        return on.indices.filter { on[$0] }.map(Int32.init)
    }
    static func place(of k: RecordingGroup.Kind) -> LibraryPlace { switch k { case .keyMap, .instrument: .instruments; case .slices: .loops; case .folder, .unnamed: .folders } }

    func sorted(_ rows: [Int32], by column: LibraryColumn, ascending up: Bool) -> [Int32] {
        let r = catalog.recordings
        func key(_ i: Int32) -> Double {
            let x = r[Int(i)]
            switch column {
            case .name: return Double(nameRank[Int(i)])
            case .length: return x.duration
            case .loop: return x.hasLoop ? 0 : 1
            case .channels: return x.isStereo ? x.pairing == .probablePair ? 1 : 0 : x.pairing == .otherSideMissing ? 3 : 2
            case .rate: return Double(x.rate)
            case .bank, .wave: return Double(x.left.bank << 20 | x.left.sample)
            }
        }
        // Equal rows keep the order of the banks either way.
        return rows.map { (k: up ? key($0) : -key($0), row: $0) }.sorted { $0.k != $1.k ? $0.k < $1.k : $0.row < $1.row }.map(\.row)
    }

    /// The highest value first. Equal ones keep the order of the banks.
    func sorted(_ rows: [Int32], by value: (Int32) -> Double) -> [Int32] { rows.map { (v: value($0), row: $0) }.sorted { $0.v != $1.v ? $0.v > $1.v : $0.row < $1.row }.map(\.row) }

    /// The longest shared beginning of the names, if it says anything.
    static func sharedName(_ names: [String]) -> String? {
        guard var s = names.first else { return nil }
        for n in names.dropFirst() { s = s.commonPrefix(with: n, options: .caseInsensitive) }
        if names.count > 1 { while let c = s.last, !c.isLetter { s.removeLast() } }
        s = s.trimmingCharacters(in: .whitespaces)
        return s.filter(\.isLetter).count >= 3 ? s : nil
    }
}

func seconds(_ s: Double) -> String { s < 60 ? String(format: s < 10 ? "%.2f s" : "%.1f s", s) : s < 3600 ? "\(Int(s) / 60) min \(Int(s) % 60) s" : "\(Int(s) / 3600) h \(Int(s) / 60 % 60) min" }
func bytes(_ n: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file) }
func many(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }

/// How long a job still takes, from how fast it went in the last few seconds. The time a pause took does not count: a new one is made after it.
struct TimeLeft {
    private var seen: [(at: Double, share: Double)] = []
    /// Nil until there is enough to go by.
    mutating func after(_ share: Double, at now: Double) -> Double? {
        seen.append((now, share))
        while seen.count > 2, now - seen[1].at >= 12 { seen.removeFirst() }
        guard let a = seen.first, now - a.at >= 2, share > a.share else { return nil }
        return (1 - share) * (now - a.at) / (share - a.share)
    }
    static func text(_ s: Double) -> String { s < 10 ? "a few seconds left" : s < 55 ? "about \(Int((s / 10).rounded(.up)) * 10) seconds left" : "about \(many(Int((s / 60).rounded()), "minute")) left" }
}
