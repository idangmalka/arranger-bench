import XCTest
@testable import BenchCore

/// Several jobs of the editor one after the other, then saved and read again. What each chord plays is compared as MIDI, so a table, a
/// length, a sound or a controller that goes astray is heard. `KORG_BANKS` is a folder of .STY banks, `CHAIN_SHARD` "0/8", `CHAIN_COUNT` how many.
final class ChainedJobsTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state ^ state >> 29 }
        mutating func chance(_ n: Int) -> Bool { Int.random(in: 0..<100, using: &self) < n }
    }
    /// What a place plays: every MIDI event of one chord variation, without order inside a tick.
    private func sound(_ s: Style, _ p: PartID, controls: Bool, ends: Bool) -> [String] {
        // A track without notes or controllers shows the sound of its section, which another chord variation can change.
        var s = s; for i in s.parts[p]!.tracks.indices where s.parts[p]!.tracks[i].notes.isEmpty && s.parts[p]!.tracks[i].controls.isEmpty { s.parts[p]!.tracks[i] = TrackData() }
        let end = s.parts[p]!.length(s.ppq)
        return s.midi(only: p).events.compactMap { e in
            guard case let .channel(st, a, b) = e.kind, controls || [0x80, 0x90].contains(st & 0xF0), ends || st & 0xF0 != 0x80 else { return nil }
            // In a bank, what lasts to the end of a section stops a tick before it.
            return "\(st & 0xF0 == 0x80 ? min(e.tick, end - 1) : e.tick) \(st) \(a) \(b)"
        }.sorted()
    }
    private func full(_ s: Style) -> [PartID] { s.parts.keys.filter { !s.parts[$0]!.isEmpty }.sorted() }
    private func section(_ p: PartID) -> PartID { PartID(p.element, p.number) }

    private func job(_ s: inout Style, _ all: [Style], _ d: inout Dice, _ said: inout [String]) throws -> String? {
        guard let p = full(s).randomElement(using: &d) else { return nil }
        let cvs = full(s).filter { section($0) == section(p) }
        switch Int.random(in: 0..<7, using: &d) {
        case 0:
            let other = d.chance(70) ? all.randomElement(using: &d)! : nil, from = other ?? s, what = StyleCopy.What.allCases.randomElement(using: &d)!
            guard let a = full(from).randomElement(using: &d), let t = StyleTrack.allCases.filter({ !from.parts[a]!.tracks[$0.rawValue].notes.isEmpty }).randomElement(using: &d) else { return nil }
            let to = what == .section ? section(p) : p, was = s
            guard let r = try? s.copying(StyleCopy(what, from: what == .section ? section(a) : a, to: to, track: t), from: other) else { return nil }
            s = r.style; said += r.notes
            // Nothing outside the place has changed.
            for q in Set(was.parts.keys).union(s.parts.keys) where what == .section ? section(q) != to : q != to {
                XCTAssertEqual(was.parts[q]?.tracks, s.parts[q]?.tracks, "\(what) to \(to.name) changed \(q.name)")
            }
            if what == .section, let theirs = from.chordTable(a), let mine = s.chordTable(to) {
                // On each chord the same notes play as in the source, or the loss is said.
                let end = { (x: Style, q: PartID) in x.parts[q].map { $0.length(x.ppq) } ?? 0 }
                for c in mine.indices where c < theirs.count {
                    let x = PartID(a.element, a.number, theirs[c]), y = PartID(to.element, to.number, mine[c])
                    guard from.parts[x]?.isEmpty == false else { continue }
                    if !r.notes.contains(where: { $0.contains("plays the chords of") || $0.contains("rounded") }) { XCTAssertEqual(end(from, x), end(s, y), "\(x.name) to \(y.name)") }
                    for t in StyleTrack.allCases {
                        let one = { (z: ChordVariation?, e: Int) in (z?.tracks[t.rawValue].notes ?? []).filter { $0.tick < e }.map { [$0.tick, min($0.length, e - $0.tick), $0.key, $0.velocity] }.sorted { $0.lexicographicallyPrecedes($1) } }
                        if one(from.parts[x], end(from, x)) != one(s.parts[y], end(s, y)) {
                            XCTAssertTrue(r.notes.contains { $0.contains("plays the chords of") || $0.contains("behind") && $0.contains(t.title) || $0.contains("Left out") && $0.contains(t.title) }, "\(x.name) to \(y.name), \(t.title): \(r.notes)")
                        }
                    }
                }
            }
            return "copy \(what.rawValue) \(a.marker) > \(to.marker)"
        case 1, 2:
            let j = BarJob.allCases.randomElement(using: &d)!, bars = s.parts[p]!.bars, a = Int.random(in: 0..<bars, using: &d), r = a..<min(bars, a + Int.random(in: 1...3, using: &d))
            guard s.parts[p]!.refusal(j, r) == nil else { return nil }
            _ = s.apply(j, r, to: d.chance(50) ? cvs : [p])
            return "\(j.rawValue) \(r) \(p.marker)"
        case 3:
            s.setChordTable((0..<24).map { _ in cvs.randomElement(using: &d)!.cv }, for: p); return "table \(p.marker)"
        case 4:
            let t = [StyleTrack.bass, .acc1, .acc3, .acc5].randomElement(using: &d)!
            guard s.settingsLimit(p, t) == nil else { return nil }
            let low = Int.random(in: TrackData.lowKeys, using: &d)
            s.setTranspose(section(p), t, ntt: s.nttLimit(p) == nil ? TrackData.nttChoices(t, isStage: s.stage != nil).randomElement(using: &d)! : s.parts[p]!.tracks[t.rawValue].ntt, low: low, high: Int.random(in: max(low, TrackData.highKeys.lowerBound)...127, using: &d))
            return "ntt \(p.marker) \(t.title)"
        default:
            // The event list adds at the end of the list, whatever the time.
            let t = StyleTrack.allCases.filter { !s.parts[p]!.tracks[$0.rawValue].notes.isEmpty && !s.parts[p]!.tracks[$0.rawValue].isGuitar }.randomElement(using: &d)
            guard let t else { return nil }
            let end = s.parts[p]!.length(s.ppq), kinds: [StyleEvent.Kind] = [.controller(64), .controller(1), .controller(11), .bend, .pressure]
            for _ in 0..<3 { s.parts[p]!.tracks[t.rawValue].add(kinds.randomElement(using: &d)!, value: Int.random(in: 0...127, using: &d), at: Int.random(in: 0..<end, using: &d), on: t) }
            let e = s.parts[p]!.tracks[t.rawValue].events.randomElement(using: &d)!
            if d.chance(30) { s.parts[p]!.tracks[t.rawValue].remove([e.id]) } else { s.parts[p]!.tracks[t.rawValue].update(e.id, tick: Int.random(in: 0..<end, using: &d), length: 50, value: 60) }
            return "events \(p.marker) \(t.title)"
        }
    }

    /// The same with made-up Pa5X styles, which need no files. `CHAIN_SHARD` and `CHAIN_COUNT` choose others and more.
    func testWhatIsSavedInAPa5XStyleIsWhatIsShown() throws {
        let env = ProcessInfo.processInfo.environment, shard = (env["CHAIN_SHARD"] ?? "0/1").split(separator: "/").compactMap { Int($0) }, count = env["CHAIN_COUNT"].flatMap(Int.init) ?? 60
        var done = 0, refused = 0
        for n in 0..<count {
            let seed = 9_000_000 + shard[0] * 100_000 + n
            var d = Dice(state: UInt64(seed) &* 2_654_435_761 &+ 99), s = try KorgTree(Stage.random(seed)).style().style, did: [String] = [], said: [String] = []
            let others = try (1...3).map { try KorgTree(Stage.random(seed + $0 * 1_000_000)).style().style }
            for _ in 0..<5 { if let k = try job(&s, others, &d, &said) { did.append(k); s.syncChordTables() } }
            let o: KorgStyleWriter.Output
            do { o = try KorgStageWriter.write(s) } catch { XCTFail("\(seed) \(did): \(error.localizedDescription)"); continue }
            guard o.isReady else { refused += 1; continue }
            done += 1
            let b = try KorgTree(o.bank).style().style, words = o.notes.joined(separator: "\n")
            XCTAssertEqual(full(b), full(s), "\(seed) \(did)")
            for p in full(s) where b.parts[p] != nil {
                let ends = !(o.notes.first { $0.contains("overlap") }?.contains(p.name) ?? false)
                for t in StyleTrack.allCases where !s.parts[p]!.tracks[t.rawValue].notes.isEmpty {
                    func one(_ x: Style) -> Style { var y = x; for i in y.parts[p]!.tracks.indices where i != t.rawValue { y.parts[p]!.tracks[i] = TrackData() }; return y }
                    let u = s.parts[p]!.tracks[t.rawValue], v = b.parts[p]!.tracks[t.rawValue], spot = "\(p.name), \(t.title)", isSaid = words.contains("Not saved is the sound") && words.contains("\(p.title), \(t.title)") || words.contains("Controllers that Pa5X") && words.contains(spot)
                    let x = sound(one(s), p, controls: !isSaid, ends: ends), y = sound(one(b), p, controls: !isSaid, ends: ends)
                    if x != y { XCTFail("\(seed) \(did) \(spot): wanted \(Set(x).subtracting(y).sorted().prefix(4)), got \(Set(y).subtracting(x).sorted().prefix(4)), \(o.notes)") }
                    if [u.ntt, u.lowKey, u.highKey] != [v.ntt, v.lowKey, v.highKey] { XCTAssertTrue(u.ntt == nil || words.contains("keeps its own NTT") && words.contains(spot), "\(seed) \(did) \(spot) NTT \([u.ntt, u.lowKey, u.highKey]) \([v.ntt, v.lowKey, v.highKey]) \(o.notes)") }
                }
                // Where the tracks of the original choose their patterns in different ways, an edit can change which one is shown for a chord. Then it is said.
                if !words.contains("On some chords the original"), !words.contains("These are empty now") { XCTAssertEqual(b.parts[p]!.chords, s.parts[p]!.chords, "\(seed) \(did) \(p.name) \(o.notes)") }
            }
        }
        print("PA5X CHAINS written \(done), refused \(refused)")
        XCTAssertGreaterThan(done, 0)
    }

    func testWhatIsSavedIsWhatIsShown() throws {
        let env = ProcessInfo.processInfo.environment, shard = (env["CHAIN_SHARD"] ?? "0/1").split(separator: "/").compactMap { Int($0) }, count = env["CHAIN_COUNT"].flatMap(Int.init) ?? 2
        guard let folder = env["KORG_BANKS"] else { throw XCTSkip("KORG_BANKS is not set") }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder).filter { $0.hasSuffix(".STY") }.sorted()
        var done = 0, refused: [String: Int] = [:], kinds: [String: Int] = [:]
        for (f, name) in files.enumerated() where f % shard[1] == shard[0] {
            let data = try Data(contentsOf: URL(fileURLWithPath: folder).appendingPathComponent(name)), all = try KorgSet.readStyles(data).map(\.style)
            for i in all.indices where !all[i].parts.isEmpty {
                guard let source = try? KorgStyleSource(bank: data, file: name, index: i) else { continue }
                for n in 0..<count {
                    var d = Dice(state: UInt64(f * 100_000 + i * 100 + n) &* 2_654_435_761 &+ 12345), s = all[i], did: [String] = [], said: [String] = []
                    s.korg = source
                    for _ in 0..<6 { if let k = try job(&s, all, &d, &said) { did.append(k); kinds[k.components(separatedBy: " ")[0], default: 0] += 1; s.syncChordTables() } }
                    let place = "\(name) \(i) \(n) \(did)"
                    let o: KorgStyleWriter.Output
                    do { o = try KorgStyleWriter.write(s) } catch { XCTFail("\(place): \(error.localizedDescription)"); continue }
                    guard o.isReady else { for p in o.problems { refused[p.components(separatedBy: " ").suffix(6).joined(separator: " "), default: 0] += 1 }; continue }
                    done += 1
                    let back = try XCTUnwrap(KorgSet.readStyles(o.bank).first).style, words = o.notes.joined(separator: "\n")
                    XCTAssertEqual(full(back), full(s), place)
                    var b = back; b.korg = try KorgStyleSource(bank: o.bank, file: name, index: 0)
                    for p in full(s) {
                        // Where notes of one key overlap, their ends can be swapped, which the app says for the place.
                        let ends = !(o.notes.first { $0.contains("overlap") }?.contains("\(p.title), chord variation \(p.cv)") ?? false), controls = !words.contains("Controllers that")
                        let x = sound(s, p, controls: controls, ends: ends), y = sound(b, p, controls: controls, ends: ends)
                        if x != y, !words.contains("original sound or expression stays") { XCTFail("\(place) \(p.marker): wanted \(Set(x).subtracting(y).sorted().prefix(4)), got \(Set(y).subtracting(x).sorted().prefix(4)), \(o.notes)") }
                        XCTAssertEqual(b.parts[p]!.bars, s.parts[p]!.bars, place)
                        for t in StyleTrack.allCases where !s.parts[p]!.tracks[t.rawValue].notes.isEmpty {
                            let u = s.parts[p]!.tracks[t.rawValue], v = b.parts[p]!.tracks[t.rawValue], spot = "\(p.title), chord variation \(p.cv), \(t.title)"
                            if [u.ntt, u.lowKey, u.highKey] != [v.ntt, v.lowKey, v.highKey] { XCTAssertTrue(u.ntt == nil || words.contains("keeps its own Track Type, NTT") && words.contains(spot), "\(place) \(spot) NTT \([u.ntt, u.lowKey, u.highKey]) \([v.ntt, v.lowKey, v.highKey]) \(o.notes)") }
                            if u.source != v.source { XCTAssertTrue(words.contains("key and chord"), "\(place) \(spot) \(String(describing: u.source)) \(String(describing: v.source)) \(o.notes)") }
                        }
                    }
                    for (id, t) in s.chordTables ?? [:] where full(s).contains(where: { section($0) == id }) { XCTAssertEqual(b.chordTable(id), t.count > b.chordTable(id)!.count ? Array(t.prefix(b.chordTable(id)!.count)) : t, place) }
                }
            }
        }
        print("CHAINS written \(done), refused \(refused), jobs \(kinds)")
        XCTAssertGreaterThan(done, 0)
    }
}
