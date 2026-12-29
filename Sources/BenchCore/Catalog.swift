import Foundation

/// One line of the library: a recording with both its sides.
public struct Recording: Hashable, Sendable, Identifiable {
    public enum Pairing: UInt8, Sendable {
        case mono, twoChannel
        /// Only one pair was possible: name and rate agree, and the length to within two frames. Or the key map says so.
        /// The loops may differ.
        case pair
        /// Several partners were possible, or the names hold no side. Offer Swap Sides and Separate.
        case probablePair
        /// The name says L or R, but no other side was found that does not already belong to another recording.
        case otherSideMissing
    }
    /// The left or only side.
    public var left: SampleRef
    public var right: SampleRef?
    public var pairing: Pairing
    /// Without the L or R if both sides are here, otherwise as stored.
    public var name: String
    public var rate: Int, frames: Int
    public var hasLoop: Bool, isCompressed: Bool
    /// Read from the name. The letter is right far more often than the octave.
    public var note: Int?, velocity: Int?, slice: Int?
    /// Other places that hold the same audio. Filled once the audio has been read.
    public var copies: [SampleRef] = []
    /// The left or only side as the list was built. `swapSides` does not change it.
    public var id: SampleRef { isSwapped ? right ?? left : left }
    /// True after the person said that left and right were the wrong way round.
    public internal(set) var isSwapped = false
    /// Each side as stored, for the search and for when the sides are taken apart.
    struct Side: Hashable, Sendable { var name: String, frames: Int, hasLoop: Bool, isCompressed: Bool }
    var leftSide: Side?, rightSide: Side?
    /// How many of `copies`, at the end, are copies of the right side.
    var rightCopies = 0
    public var isStereo: Bool { right != nil || pairing == .twoChannel }
    public var duration: Double { Double(frames) / Double(max(rate, 1)) }
    public init(left: SampleRef, right: SampleRef? = nil, pairing: Pairing = .mono, name: String, rate: Int, frames: Int, hasLoop: Bool = false, isCompressed: Bool = false) {
        self.left = left; self.right = right; self.pairing = pairing; self.name = name; self.rate = rate; self.frames = frames; self.hasLoop = hasLoop; self.isCompressed = isCompressed
    }
}

public struct RecordingGroup: Hashable, Sendable, Identifiable {
    /// `instrument` and `slices` are guesses from names and ids. `keyMap` comes from RAM.KMP.
    public enum Kind: UInt8, Sendable { case keyMap, instrument, slices, folder, unnamed }
    public var id: String, kind: Kind, name: String
    /// Positions in `Catalog.recordings`, in playing order.
    public var members: [Int]
    /// Slice numbers that are not there. They count from 00, unless the first one found is 01.
    public var missing: [Int] = []
    public init(id: String, kind: Kind, name: String, members: [Int], missing: [Int] = []) { self.id = id; self.kind = kind; self.name = name; self.members = members; self.missing = missing }
}

/// The library as a person sees it: stereo recordings joined, and what belongs together in groups.
public struct Catalog: Sendable {
    /// In the order the keyboard stored them.
    public var recordings: [Recording] = [] { didSet { names = NameIndex() } }
    public var groups: [RecordingGroup] = []
    /// Bank files that a numbered row like RAM01, RAM02, RAM04 skips.
    public var missingBanks: [String] = []
    /// The stretches of keys behind groups of kind `.keyMap`, and how many samples each lacks.
    var keys: [String: [KeyMapInstruments.Key]] = [:], lost: [String: Int] = [:]
    private var names = NameIndex(), separated: [SampleRef: SampleRef] = [:]
    public init() {}

    /// Uses headers only, so it is quick. `fingerprints` (a hash of each sample's audio bytes) folds copies into one line, and
    /// `likeness` (0...2, how alike two samples sound) picks among several takes: a second, better pass once the audio has been read.
    /// The order of the banks in `library` must stay the same between passes, because it is part of each `id`.
    public static func build(_ library: BankLibrary, keyMap: KorgKeyMap? = nil, fingerprints: [SampleRef: UInt64] = [:],
                             likeness: ((SampleRef, SampleRef) -> Double?)? = nil) -> Catalog {
        let pairs = Pairing(library, keyMap: keyMap, prints: fingerprints, likeness: likeness), entries = pairs.entries
        var c = Catalog(), names: [RecordingName] = [], rows: [Recording] = []
        names.reserveCapacity(pairs.rows.count); rows.reserveCapacity(pairs.rows.count)
        for p in pairs.rows {
            func side(_ e: Entry) -> Recording.Side { .init(name: e.s.name, frames: e.s.frames, hasLoop: e.s.loopStart > 0, isCompressed: e.s.encoding == .compressed8) }
            let l = entries[p.left], r = p.right.map { entries[$0] }, shown = RecordingName.display(p.stem), sided = r != nil || p.kind == .otherSideMissing
            let a = side(l), b = r.map(side)
            let n = RecordingName(sided ? shown : p.stem, isCut: l.s.name.utf8.count == 16)
            var x = Recording(left: l.ref, right: r?.ref, pairing: p.kind, name: r != nil && !shown.isEmpty ? shown : a.name, rate: l.s.rate, frames: max(a.frames, b?.frames ?? 0),
                              hasLoop: a.hasLoop || b?.hasLoop == true, isCompressed: a.isCompressed || b?.isCompressed == true)
            (x.note, x.velocity, x.slice) = (n.note, n.velocity, n.kind == .slice ? n.number : nil)
            x.copies = l.copies + (r?.copies ?? []); x.rightCopies = r?.copies.count ?? 0; x.leftSide = a; x.rightSide = b
            rows.append(x); names.append(n)
        }
        var taken = Set<Int>(), mapped: [RecordingGroup] = []
        if let keyMap {
            for m in KeyMapInstruments.build(keyMap, entries: entries, recordings: rows) {
                var seen = Set<Int>()
                let members = m.rows.filter { seen.insert($0).inserted }
                mapped.append(RecordingGroup(id: m.id, kind: .keyMap, name: m.name, members: members))
                c.keys[m.id] = m.keys; c.lost[m.id] = m.lost; taken.formUnion(members)
            }
        }
        c.groups = Grouping.sorted(mapped + Grouping.build(pairs.rows, entries, names, recordings: rows, taken: taken))
        c.recordings = rows
        c.missingBanks = missing(library)
        c.names.prepare(rows)
        return c
    }

    /// Banks before the first one count only if most of the row is there, so that opening RAM57 alone names no others.
    private static func missing(_ library: BankLibrary) -> [String] {
        let urls = library.banks.map(\.url) + library.failures.map(\.url), all = urls.compactMap(Entry.numbered)
        guard let f = all.first, all.count > 1, all.allSatisfy({ $0.front == f.front }), let high = all.map(\.number).max(), high < 10_000 else { return [] }
        let have = Set(all.map(\.number)), low = have.count * 2 >= high ? 1 : have.min()!, digits = all.map(\.digits).min()!
        return (low...high).filter { !have.contains($0) }.map { f.front + String(repeating: "0", count: max(0, digits - String($0).count)) + "\($0).\(urls[0].pathExtension)" }
    }
}

// MARK: - Finding and correcting

public extension Catalog {
    /// The rows whose names hold every word, in any order, without regard to capitals and accents. The names of both sides as stored count too. `rows` limits the search and sets the order.
    func search(_ words: String, in rows: [Int32]? = nil) -> [Int32] {
        let words = NameIndex.fold(words).split(separator: 32).map(Array.init)
        guard !words.isEmpty else { return rows ?? Array(0..<Int32(recordings.count)) }
        let found = names.prepare(recordings).find(words)
        guard let rows else { return found }
        var hit = [Bool](repeating: false, count: recordings.count)
        for i in found { hit[Int(i)] = true }
        return rows.filter { hit.indices.contains(Int($0)) && hit[Int($0)] }
    }

    /// Exchanges left and right. The recording keeps its `id`.
    mutating func swapSides(_ id: SampleRef) {
        guard let i = recordings.firstIndex(where: { $0.id == id }), let r = recordings[i].right else { return }
        var x = recordings[i]
        (x.left, x.right, x.leftSide, x.rightSide) = (r, x.left, x.rightSide, x.leftSide)
        x.isSwapped.toggle()
        recordings[i] = x
    }

    /// Makes two mono recordings of one that is not stereo after all. The left one keeps the `id` and the place; the other goes to the end of the list.
    mutating func separate(_ id: SampleRef) {
        guard let i = recordings.firstIndex(where: { $0.id == id }), recordings[i].right != nil else { return }
        if recordings[i].isSwapped { swapSides(id) }
        var l = recordings[i], r = l
        let other = l.right!, same = l.leftSide?.name == l.rightSide?.name
        separated[id] = other
        func alone(_ x: inout Recording, _ s: Recording.Side?) {
            x.right = nil; x.pairing = .mono; x.leftSide = s; x.rightSide = nil
            if let s { (x.name, x.frames, x.hasLoop, x.isCompressed) = (s.name, s.frames, s.hasLoop, s.isCompressed) }
        }
        alone(&l, l.leftSide); alone(&r, r.rightSide); r.left = other
        r.copies = Array(r.copies.suffix(r.rightCopies)); l.copies.removeLast(l.rightCopies); (l.rightCopies, r.rightCopies) = (0, 0)
        if same { r.name += " (2)" }
        recordings[i] = l; recordings.append(r)
        // Of the key map's instruments, only those that name this side need the new line.
        for g in groups.indices where groups[g].kind != .keyMap || keys[groups[g].id]?.contains(where: { !$0.whole && ($0.left == other || $0.right == other) }) == true { if let k = groups[g].members.firstIndex(of: i) { groups[g].members.insert(recordings.count - 1, at: k + 1) } }
    }

    /// Repeats what the person corrected in an earlier catalog of the same library, after a second pass.
    mutating func keepCorrections(of old: Catalog) {
        for r in old.recordings where r.isSwapped { if let n = recordings.first(where: { $0.id == r.id }), n.right == r.left, !n.isSwapped { swapSides(r.id) } }
        for (l, r) in old.separated.sorted(by: { ($0.key.bank, $0.key.sample) < ($1.key.bank, $1.key.sample) }) {
            if let n = recordings.first(where: { $0.id == l || $0.id == r }), Set([n.left, n.right]) == [l, r] { separate(n.id) }
        }
    }
}

/// All names in one run of bytes, so that a search is one pass over memory. Made when first needed and dropped when the rows change.
private final class NameIndex: @unchecked Sendable {
    private let lock = NSLock()
    private var text: [UInt8] = [], starts: [Int32] = [], ready = false

    /// Lower case, without accents. A line break separates the names, so it cannot be part of one.
    static func fold(_ s: String) -> [UInt8] {
        let u = Array(s.utf8)
        if u.allSatisfy({ $0 < 128 }) { return u.map { $0 >= 0x41 && $0 <= 0x5A ? $0 | 32 : $0 == 10 ? 32 : $0 } }
        return Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8).map { $0 == 10 ? 32 : $0 }
    }
    @discardableResult func prepare(_ rows: [Recording]) -> NameIndex {
        lock.withLock {
            guard !ready else { return }
            text.reserveCapacity(rows.count * 48); starts.reserveCapacity(rows.count + 1)
            for r in rows {
                starts.append(Int32(text.count)); text += Self.fold(r.name)
                if r.right != nil { for s in [r.leftSide, r.rightSide] { if let s { text.append(9); text += Self.fold(s.name) } } }
                text.append(10)
            }
            starts.append(Int32(text.count)); ready = true
        }
        return self
    }
    func find(_ words: [[UInt8]]) -> [Int32] {
        // The longest word is the rarest, as a rule.
        let words = words.sorted { $0.count > $1.count }, first = words[0]
        var out: [Int32] = []
        text.withUnsafeBytes { t in
            guard let base = t.baseAddress else { return }
            func has(_ w: [UInt8], _ from: Int, _ to: Int) -> Int? { memmem(base + from, to - from, w, w.count).map { UnsafeRawPointer($0) - base } }
            var at = 0, row = 0
            while at < t.count, let hit = has(first, at, t.count) {
                while Int(starts[row + 1]) <= hit { row += 1 }
                let a = Int(starts[row]), b = Int(starts[row + 1])
                if words.dropFirst().allSatisfy({ has($0, a, b) != nil }) { out.append(Int32(row)) }
                at = b
            }
        }
        return out
    }
}
