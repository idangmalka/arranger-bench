import XCTest
@testable import BenchCore

private let v1 = PartID(.variation, 1), v12 = PartID(.variation, 1, 2), v13 = PartID(.variation, 1, 3)

private extension Style {
    subscript(_ p: PartID, _ t: StyleTrack) -> TrackData { get { parts[p]?.tracks[t.rawValue] ?? TrackData() } set { parts[p]!.tracks[t.rawValue] = newValue } }
    func keys(_ p: PartID, _ t: StyleTrack) -> [Int] { self[p, t].notes.map(\.key) }
}

/// Edits of made-up .STG files, thousands of them, each read again here and, on request, by scripts/check-stg.py.
final class KorgStageFuzzTests: XCTestCase {
    private struct Edit: Codable {
        struct Part: Codable { var bars: Int, beats: Int, unit: Int, tracks: [Track] }
        struct Track: Codable { var notes: [[Int]], controls: [[Int]], source: [String]?, sound: [Int?] }
        var name: String, bpm: Double, old: [String: Part], new: [String: Part], tables: [String: [Int]], kinds: [String], changed: [String], notes: [String]
    }
    private static func plain(_ s: Style) -> [String: Edit.Part] {
        Dictionary(uniqueKeysWithValues: s.parts.filter { !$0.value.isEmpty }.map { p, cv in
            ("\(KorgStageWriter.scenes.first { $0.id == PartID(p.element, p.number) }!.name) \(p.cv)", Edit.Part(bars: cv.bars, beats: cv.beats, unit: cv.beatUnit, tracks: cv.tracks.map { d in
                Edit.Track(notes: KorgStageClip.plain(KorgStageClip.bare(d)), controls: KorgStageClip.inOrder(d.controls).map { e in if case let .channel(s, a, b) = e.kind { [e.tick, Int(s & 0xF0), Int(a), Int(b)] } else { [] } },
                           source: d.source.map { [String($0.root), KorgTree.chordNames[KorgSet.chordTypes.firstIndex(of: $0.type)!]] }, sound: [d.bankMSB, d.bankLSB, d.program, d.volume, d.expression])
            }))
        })
    }

    /// One change as a person would make it. Gives its kind, or nil if there was nothing to change.
    private func change(_ s: inout Style, _ r: inout StageRandom) -> String? {
        let parts = s.parts.keys.sorted().filter { !s.parts[$0]!.isEmpty }
        guard !parts.isEmpty else { return nil }
        let p = r.pick(parts), end = s.parts[p]!.length(s.ppq), playing = s.parts[p]!.tracks.indices.filter { !s.parts[p]!.tracks[$0].notes.isEmpty }, t = r.pick(playing)
        func note(_ r: inout StageRandom) -> StyleNote { let at = r(end); return StyleNote(tick: at, length: 1 + r(end - at), key: r(128), velocity: 1 + r(127)) }
        let family = { (s: Style) in s.parts.keys.filter { $0.element == p.element && $0.number == p.number } }
        switch r(17) {
        case 0, 1:
            guard !s.parts[p]!.tracks[t].isGuitar else { return nil }
            for _ in 0...r(5) { s.parts[p]!.tracks[t].notes.append(note(&r)) }
            return "notes added"
        case 2:
            guard !s.parts[p]!.tracks[t].isGuitar else { return nil }
            for _ in 0...r(3) {
                let i = r(s.parts[p]!.tracks[t].notes.count), n = s.parts[p]!.tracks[t].notes[i], at = r(end)
                s.parts[p]!.tracks[t].notes[i] = r.pick([StyleNote(tick: at, length: min(n.length, end - at), key: n.key, velocity: n.velocity), StyleNote(tick: n.tick, length: 1 + r(end - n.tick), key: n.key, velocity: n.velocity),
                                                         StyleNote(tick: n.tick, length: n.length, key: r(128), velocity: n.velocity), StyleNote(tick: n.tick, length: n.length, key: n.key, velocity: 1 + r(127))])
            }
            return "notes changed"
        case 3:
            guard !s.parts[p]!.tracks[t].isGuitar else { return nil }
            s.parts[p]!.tracks[t].notes.remove(at: r(s.parts[p]!.tracks[t].notes.count)); return "note deleted"
        case 4:
            guard !s.parts[p]!.tracks[t].isGuitar else { return nil }
            let e = r.pick([MIDIEvent.Kind.channel(status: 0xB0, d1: 11, d2: UInt8(r(128))), .channel(status: 0xB0, d1: 1, d2: UInt8(r(128))), .channel(status: 0xE0, d1: UInt8(r(128)), d2: UInt8(r(128))), .channel(status: 0xD0, d1: UInt8(r(128)), d2: 0)])
            guard case let .channel(st, a, b) = e else { return nil }
            s.parts[p]!.tracks[t].controls.append(MIDIEvent(r(end), .channel(status: st | UInt8(StyleTrack(rawValue: t)!.channel), d1: a, d2: b)))
            return "controller added"
        case 5:
            guard !s.parts[p]!.tracks[t].controls.isEmpty, !s.parts[p]!.tracks[t].isGuitar else { return nil }
            let i = r(s.parts[p]!.tracks[t].controls.count)
            if r.chance(50) { s.parts[p]!.tracks[t].controls.remove(at: i); return "controller deleted" }
            guard case let .channel(st, a, _) = s.parts[p]!.tracks[t].controls[i].kind else { return nil }
            s.parts[p]!.tracks[t].controls[i] = MIDIEvent(s.parts[p]!.tracks[t].controls[i].tick, .channel(status: st, d1: a, d2: st & 0xF0 == 0xD0 ? 0 : UInt8(r(128)))); return "controller changed"
        case 6:
            let sound = (s.parts[p]!.tracks[t].program ?? 0) ^ 1
            for q in family(s) { s.parts[q]!.tracks[t].bankMSB = 121; s.parts[q]!.tracks[t].bankLSB = 5; s.parts[q]!.tracks[t].program = sound }
            return "sound"
        case 7:
            let v = r(128)
            for q in family(s) { if v & 1 == 0 { s.parts[q]!.tracks[t].volume = v } else { s.parts[q]!.tracks[t].expression = v } }
            return "volume or expression"
        case 8:
            guard ![1, 2].contains(t) else { return nil }
            s.parts[p]!.tracks[t].source = SourceChord(root: r.pick([0, 2, 5, 7, 9, 11]), type: r.pick(KorgSet.chordTypes)); return "original chord"
        case 9, 10:
            let bars = r.chance(50) ? s.parts[p]!.bars + 1 + r(3) : max(1, s.parts[p]!.bars - 1)
            guard bars != s.parts[p]!.bars, !s.parts[p]!.tracks.contains(where: \.isGuitar) else { return nil }
            s.parts[p]!.bars = bars; s.parts[p]!.clip(s.ppq); return s.parts[p]!.isEmpty ? nil : "length"
        case 11:
            let free = (1...p.element.chordVariations).map { PartID(p.element, p.number, $0) }.filter { s.parts[$0]?.isEmpty ?? true }
            guard !free.isEmpty else { return nil }
            s.parts[r.pick(free)] = s.parts[p]; return "chord variation added"
        case 12: s.parts[p] = nil; return "chord variation deleted"
        case 13: for t in s.parts[p]!.tracks.indices { s.parts[p]!.tracks[t].notes = []; s.parts[p]!.tracks[t].controls = [] }; return "chord variation cleared"
        case 14: s.parts[p]!.tracks[t].notes = []; s.parts[p]!.tracks[t].controls = []; return "track cleared"
        case 15:
            let q = r.pick(KorgStageWriter.scenes.map(\.id)), only = s.parts[p]!
            guard q != PartID(p.element, p.number) else { return nil }
            // A whole section takes the place of another one.
            for n in 1...q.element.chordVariations { s.parts[PartID(q.element, q.number, n)] = n <= p.element.chordVariations ? s.parts[PartID(p.element, p.number, n)] : nil }
            if s.parts[q]?.isEmpty ?? true { s.parts[q] = only }
            return "section copied"
        default:
            if r.chance(50) { s.bpm = Double(40 + r(200)); return "tempo" }
            s.name = r.pick(["Tango 2", "Rock & Roll", "Ballad (slow)"]); return "name"
        }
    }

    /// BENCH_STG=/new/folder writes each file before and after with what was asked for, and BENCH_STG_COUNT says how many.
    func testRandomEdits() throws {
        _ = try edit(count: nil, first: nil)
    }
    /// Here an edit changed which mix of patterns stands for a chord, so all tracks had to get one Chord Table.
    func testEditsThatNeedOneChordTable() throws {
        for seed in [395, 20724] { XCTAssertEqual(try edit(count: 1, first: seed), 1, "\(seed)") }
    }
    /// Gives how many needed one Chord Table for all tracks.
    private func edit(count: Int?, first: Int?) throws -> Int {
        let env = ProcessInfo.processInfo.environment, dest = env["BENCH_STG"].map { URL(fileURLWithPath: $0) }, count = count ?? env["BENCH_STG_COUNT"].flatMap(Int.init) ?? 300, first = first ?? env["BENCH_STG_FIRST"].flatMap(Int.init) ?? 1
        var done = 0, strays = 0, levelled = 0, refused: [String: Int] = [:], kinds: [String: Int] = [:], seed = first
        while done < count {
            defer { seed += 1 }
            guard seed < first + count * 4 else { XCTFail("Too many were refused: \(refused)"); return levelled }
            let data = Stage.random(seed), tree = try KorgTree(data), read = try tree.read(), old = try tree.style().style
            XCTAssertEqual(read.strange, [], "\(seed)")
            let plain = try KorgStageWriter.write(old), before = Self.plain(old)
            XCTAssertEqual(plain.bank, data, "\(seed): without an edit every byte stays"); XCTAssertEqual(plain.changed + plain.problems, [], "\(seed)")
            var r = StageRandom(seed &* 31 &+ 7), new = old, did: [String] = []
            for _ in 0...r(5) { if let k = change(&new, &r) { did.append(k) } }
            guard !did.isEmpty else { continue }
            let out: KorgStyleWriter.Output
            do { out = try KorgStageWriter.write(new) } catch { XCTFail("\(seed) \(did): \(error.localizedDescription)"); continue }
            guard out.isReady else {
                XCTAssertTrue(out.problems.allSatisfy { !$0.isEmpty })
                for p in Set(out.problems.map { $0.components(separatedBy: " ").suffix(5).joined(separator: " ") }) { refused[p, default: 0] += 1 }
                continue
            }
            // Compared here once more, without the help of the writer's own check.
            let reread = try KorgTree(out.bank).read(), back = reread.style, want = Self.plain(new), got = Self.plain(back)
            XCTAssertEqual(back.name, new.name, "\(seed)"); XCTAssertEqual(back.bpm, new.bpm, accuracy: 0.05, "\(seed)")
            XCTAssertEqual(Set(got.keys), Set(want.keys), "\(seed) \(did)")
            for (p, w) in want {
                guard let g = got[p] else { continue }
                XCTAssertEqual([g.bars, g.beats, g.unit], [w.bars, w.beats, w.unit], "\(seed) \(p) \(did)")
                for t in 0..<8 where w.tracks[t].notes.isEmpty && !w.tracks[t].controls.isEmpty { XCTAssertEqual(g.tracks[t].controls, w.tracks[t].controls, "\(seed) \(p) \(t) controllers without notes \(did)") }
                for t in 0..<8 where !w.tracks[t].notes.isEmpty || !g.tracks[t].notes.isEmpty {
                    XCTAssertEqual(g.tracks[t].notes, w.tracks[t].notes, "\(seed) \(p) \(t) \(did)"); XCTAssertEqual(g.tracks[t].controls, w.tracks[t].controls, "\(seed) \(p) \(t) \(did)")
                    if w.tracks[t].source != nil || !out.notes.contains(where: { $0.contains("original key and chord stays") }) { XCTAssertEqual(g.tracks[t].source, w.tracks[t].source, "\(seed) \(p) \(t) \(did)") }
                    if !w.tracks[t].sound.contains(nil) { XCTAssertEqual(g.tracks[t].sound, w.tracks[t].sound, "\(seed) \(p) \(t) \(did)") }
                }
            }
            // What each chord plays, track by track, where the original plays what is shown for it.
            for (id, was) in read.sections {
                for (c, k) in was.table.enumerated() {
                    let place = "\(KorgStageWriter.scenes.first { $0.id == id }!.name) \(k)"
                    func asked(_ p: Edit.Part?) -> [Int: [[String]]] { Dictionary(uniqueKeysWithValues: (p?.tracks ?? []).enumerated().filter { !$0.element.notes.isEmpty }.map { ($0.offset, $0.element.notes.map { $0.map(String.init) } + [$0.element.source ?? []]) }) }
                    func played(_ s: KorgTree.Section) -> [Int: [[String]]] { s.mix(c).mapValues { m in KorgStageClip.plain(KorgStageClip.bare(m.music)).map { $0.map(String.init) } + [m.music.source.map { [String($0.root), KorgTree.chordNames[KorgSet.chordTypes.firstIndex(of: $0.type)!]] } ?? []] } }
                    guard played(was) == asked(before[place]) else {
                        // Such a chord is left alone, track by track, or it is named.
                        let first = played(was), shown = asked(before[place]), then = played(reread.sections[id]!), wanted = asked(want[place])
                        for i in 0..<8 where (first[i] == shown[i] ? then[i] != wanted[i] : then[i] != first[i]) {
                            let kept = then[i]?.dropLast() == wanted[i]?.dropLast() && wanted[i]?.last == [], track = "\(id.title), \(StyleTrack(rawValue: i)!.title) ("
                            let said = out.notes.first { $0.hasPrefix("On some chords the original plays another pattern") }?.components(separatedBy: track).dropFirst().first?.components(separatedBy: ")").first?.components(separatedBy: ", ") ?? []
                            XCTAssertTrue(kept || said.contains(KorgSet.chordTypes[c]), "\(seed) \(track)\(KorgSet.chordTypes[c])) changed without a word \(did)"); strays += 1
                        }
                        continue
                    }
                    let new = asked(want[place]); var now = played(reread.sections[id]!)
                    // Where no original key is chosen, the file keeps its own, and the app says so for this track.
                    for (i, list) in new where list.last == [] && out.notes.contains(where: { $0.contains("original key and chord stays") && $0.contains("\(PartID(id.element, id.number, k).name), \(StyleTrack(rawValue: i)!.title)") }) { now[i]?[list.count - 1] = [] }
                    XCTAssertEqual(now, new, "\(seed) \(place), chord \(KorgTree.chordNames[c]) \(did)")
                }
            }
            done += 1
            if out.notes.contains(where: { $0.contains("the tracks had different Chord Tables") }) { levelled += 1 }
            for k in Set(did) { kinds[k, default: 0] += 1 }
            if let dest {
                try data.write(to: dest.appendingPathComponent("\(seed).old")); try out.bank.write(to: dest.appendingPathComponent("\(seed).new"))
                let tables = Dictionary(uniqueKeysWithValues: read.sections.map { id, x in (KorgStageWriter.scenes.first { $0.id == id }!.name, x.table) })
                try JSONEncoder().encode(Edit(name: out.name, bpm: new.bpm, old: before, new: want, tables: tables, kinds: did, changed: out.changed, notes: out.notes)).write(to: dest.appendingPathComponent("\(seed).json"))
            }
        }
        print("STG edits written \(done) of \(seed - first) styles; one table \(levelled); chords named \(strays); kinds \(kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")); refused \(refused)")
        XCTAssertGreaterThanOrEqual(kinds.count, count < 100 ? 0 : 15)
        return levelled
    }

    /// STG_FILES=/a/folder opens every Pa5X style in it and writes it again in memory. It prints numbers only, and saves nothing.
    func testRealStyles() throws {
        guard let path = ProcessInfo.processInfo.environment["STG_FILES"], let all = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil) else { return }
        var files = 0, bytes = 0, sections = 0, notes = 0, strange = 0, pads = 0
        for case let u as URL in all where u.pathExtension.lowercased() == "stg" {
            let d = try Data(contentsOf: u), t = try KorgTree(d), r = try t.read(), o = try KorgStageWriter.write(t.style().style)
            files += 1; bytes += d.count; sections += r.style.parts.values.count { !$0.isEmpty }; notes += r.style.parts.values.flatMap(\.tracks).reduce(0) { $0 + $1.notes.count }; strange += r.strange.count
            pads += t.pads().count { $0.style.hasNotes }
            print("STG", o.changed, o.problems); XCTAssertTrue(o.bank == d, "file \(files) is not the same"); XCTAssertEqual(o.changed.count + o.problems.count, 0)
        }
        print("REAL STG files \(files), bytes \(bytes), all equal; sections \(sections), notes \(notes), not understood \(strange), pads with notes \(pads)")
        XCTAssertGreaterThan(files, 0)
    }
}
