import Foundation

/// Guesses which recordings belong together, from their names, ids and order of making. Suggestions only.
enum Grouping {
    /// Fewer than this is a coincidence, not a group.
    static let least = 3
    /// A pause of this many ticks between two recordings starts another instrument.
    static let pause = 1000.0

    static func build(_ rows: [Pairing.Row], _ entries: [Entry], _ names: [RecordingName], recordings: [Recording], taken: Set<Int>) -> [RecordingGroup] {
        struct Key: Hashable { var kind: RecordingName.Kind, base: String, group: Int, rate: Int, loop: Bool }
        var out: [RecordingGroup] = [], grouped = taken, families: [Key: [Int]] = [:], unnamed: [Int] = []
        for i in rows.indices {
            let e = entries[rows[i].left], n = names[i]
            if Pairing.isUnnamed(e.s.name) { unnamed.append(i); grouped.insert(i); continue }
            // What the key map already placed needs no guess. A loop is still shown whole, because only then can it be rebuilt.
            guard n.kind != .other, n.kind == .slice || !taken.contains(i) else { continue }
            families[Key(kind: n.kind, base: n.base, group: e.group, rate: e.s.rate, loop: n.kind == .slice && e.s.loopStart > 0), default: []].append(i)
        }
        func place(_ i: Int) -> (Int, Int) { names[i].kind == .slice ? (names[i].number!, 0) : (names[i].note!, names[i].velocity ?? 127) }
        for (k, v) in families {
            let clear = k.base.utf8.count(where: \.isLetter) >= 3 && Set(v.map { [place($0).0, place($0).1] }).count == v.count
            for c in clear ? [v] : chains(v, entries: { entries[rows[$0].left] }, place: place) where c.count >= least {
                let m = c.sorted { a, b in let p = place(a), q = place(b); return (p.0, p.1, a) < (q.0, q.1, b) }, first = recordings[c.min()!].id
                grouped.formUnion(m)
                let id = "\(k.kind == .slice ? "slices" : "instrument")|\(k.base)|\(first.bank).\(first.sample)"
                if k.kind == .slice {
                    let have = Set(m.map { names[$0].number! }), low = have.min()!, high = have.max()!
                    // Numbers start at 00 or 01. Above 999 they are part of something else, so only the gaps between them count.
                    let from = low < 2 || high >= 1000 ? low : 0, missing = high - from < 10_000 ? (from...high).filter { !have.contains($0) } : []
                    out.append(RecordingGroup(id: id, kind: .slices, name: names[m[0]].title.isEmpty ? "Loop" : names[m[0]].title, members: m, missing: missing))
                } else {
                    let title = names[m[0]].title
                    out.append(RecordingGroup(id: id, kind: .instrument, name: title.isEmpty ? "\(noteName(names[m.first!].note!)) to \(noteName(names[m.last!].note!))" : title, members: m))
                }
            }
        }
        var folders: [String: [Int]] = [:]
        for i in rows.indices where !grouped.contains(i) {
            let t = names[i].title.lowercased()
            // A name of one or two letters says too little by itself.
            folders[t.utf8.count(where: \.isLetter) >= 3 ? t : "\(t)|\(entries[rows[i].left].group)", default: []].append(i)
        }
        for (k, v) in folders where v.count >= least {
            let m = v.sorted { (names[$0].note ?? 0, names[$0].number ?? 0, $0) < (names[$1].note ?? 0, names[$1].number ?? 0, $1) }, title = names[v[0]].title
            out.append(RecordingGroup(id: "folder|\(k)", kind: .folder, name: title.isEmpty ? "Notes and Numbers" : title, members: m))
        }
        if unnamed.count >= least { out.append(RecordingGroup(id: "unnamed", kind: .unnamed, name: "Unnamed", members: unnamed)) }
        return out
    }

    static func sorted(_ g: [RecordingGroup]) -> [RecordingGroup] {
        let names = g.map { $0.name.lowercased() }
        return g.indices.sorted { (g[$0].kind.rawValue, names[$0], g[$0].id) < (g[$1].kind.rawValue, names[$1], g[$1].id) }.map { g[$0] }
    }

    /// Several instruments can share a name. They were made one after the other, so this walks along the clock and starts
    /// a new chain after a pause, or when a note or number comes again.
    private static func chains(_ v: [Int], entries e: (Int) -> Entry, place: (Int) -> (Int, Int)) -> [[Int]] {
        var x = v.sorted { (e($0).ticks, e($0).place) < (e($1).ticks, e($1).place) }
        // The clock wraps, so the longest silence is where the story begins.
        if x.count > 1 {
            let at = x.indices.max { a, b in e(x[(a + x.count - 1) % x.count]).ahead(e(x[a])) < e(x[(b + x.count - 1) % x.count]).ahead(e(x[b])) }!
            x = Array(x[at...] + x[..<at])
        }
        struct Chain { var members: [Int], places: Set<[Int]>, last: Int }
        var open: [Chain] = [], done: [[Int]] = []
        for i in x {
            let me = e(i), p = place(i)
            done += open.filter { e($0.last).ahead(me) > pause }.map(\.members)
            open.removeAll { e($0.last).ahead(me) > pause }
            /// The smallest step up wins, then the shortest wait.
            func cost(_ c: Chain) -> (Int, Int, Double) { let s = p.0 - place(c.last).0; return (s >= 0 ? 0 : 1, abs(s), e(c.last).ahead(me)) }
            if let k = open.indices.filter({ !open[$0].places.contains([p.0, p.1]) }).min(by: { cost(open[$0]) < cost(open[$1]) }) {
                open[k].members.append(i); open[k].places.insert([p.0, p.1]); open[k].last = i
            } else { open.append(Chain(members: [i], places: [[p.0, p.1]], last: i)) }
        }
        return done + open.map(\.members)
    }
}

private extension Sequence {
    func count(where ok: (Element) -> Bool) -> Int { reduce(0) { $0 + (ok($1) ? 1 : 0) } }
}
