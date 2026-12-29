import XCTest
@testable import BenchCore

/// Carries out edits that another program chose from its own reading of the banks, and writes the results for it to check.
/// `STY_BANKS` is the folder of banks, `STY_PLAN` the list of edits, `STY_OUT` the folder for the results, `STY_SHARD` "0/8".
/// See scripts/sty-check. Nothing here judges the result.
final class SecondReaderTests: XCTestCase {
    func testWritesThePlan() throws {
        let env = ProcessInfo.processInfo.environment
        guard let banks = env["STY_BANKS"], let plan = env["STY_PLAN"], let dest = env["STY_OUT"] else { throw XCTSkip("STY_BANKS, STY_PLAN and STY_OUT are not set") }
        let shard = (env["STY_SHARD"] ?? "0/1").split(separator: "/").compactMap { Int($0) }
        var file = "", data = Data(), styles: [Style] = [], log: [String] = []
        for (n, line) in try String(contentsOfFile: plan, encoding: .utf8).split(separator: "\n").enumerated() where n % shard[1] == shard[0] {
            let e = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]), id = e["id"] as! String, index = e["index"] as! Int
            if file != e["file"] as! String { file = e["file"] as! String; data = try Data(contentsOf: URL(fileURLWithPath: banks).appendingPathComponent(file)); styles = try KorgSet.readStyles(data).map(\.style) }
            var s = styles[index], result: [String: Any] = ["id": id]
            s.korg = try KorgStyleSource(bank: data, file: file, index: index)
            var missing: [String] = []
            var said: [String] = []
            do { for op in e["ops"] as! [[String: Any]] { try apply(op, &s, styles, &missing, &said) } } catch let error as FormatError {
                // The editor says no before there is anything to save.
                result["problems"] = [error.localizedDescription]; result["early"] = true; result["missing"] = missing
                log.append(String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self)); continue
            }
            result["said"] = said
            do {
                let o = try KorgStyleWriter.write(s)
                result["problems"] = o.problems; result["notes"] = o.notes; result["changed"] = o.changed; result["name"] = o.name; result["path"] = o.path
                if o.isReady { try o.bank.write(to: URL(fileURLWithPath: dest).appendingPathComponent(id + ".STY")) }
            } catch { result["error"] = "\(error)" }
            result["missing"] = missing
            log.append(String(decoding: try JSONSerialization.data(withJSONObject: result, options: .sortedKeys), as: UTF8.self))
        }
        try Data((log.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: dest).appendingPathComponent("log-\(shard[0]).jsonl"))
    }

    private func apply(_ op: [String: Any], _ s: inout Style, _ bank: [Style], _ missing: inout [String], _ said: inout [String]) throws {
        func part(_ k: String) throws -> PartID { try XCTUnwrap(PartID(marker: op[k] as! String)) }
        func parts() throws -> [PartID] { try (op["ps"] as! [String]).map { try XCTUnwrap(PartID(marker: $0)) } }
        // The plan counts tracks as the file does.
        let t = (op["t"] as? Int).map { [1, 2, 0, 3, 4, 5, 6, 7][$0] } ?? 0
        if let k = op["p"] as? String, let p = PartID(marker: k), s.parts[p] == nil { missing.append("no part \(k)"); return }
        switch op["op"] as! String {
        case "note":
            let p = try part("p")
            func note(_ a: [Int]) -> StyleNote { StyleNote(tick: a[0], length: a[1], key: a[2], velocity: a[3], isNoise: a[4] == 1) }
            let new = (op["new"] as? [Int]).map(note)
            guard let old = op["old"] as? [Int] else { s.parts[p]!.tracks[t].notes.append(new!); return }
            guard let i = s.parts[p]!.tracks[t].notes.firstIndex(where: { $0.tick == old[0] && $0.length == max(1, old[1]) && $0.key == old[2] && $0.velocity == max(1, old[3]) && $0.isNoise == (old[4] == 1) }) else { missing.append("no note \(old) in \(p.marker) \(t)"); return }
            guard let new else { s.parts[p]!.tracks[t].notes.remove(at: i); return }
            // As the editor does it: the same note with other values.
            s.parts[p]!.tracks[t].notes[i].tick = new.tick; s.parts[p]!.tracks[t].notes[i].length = max(1, new.length)
            s.parts[p]!.tracks[t].notes[i].key = new.key; s.parts[p]!.tracks[t].notes[i].velocity = max(1, new.velocity)
        case "ctl":
            let p = try part("p")
            func event(_ a: [Int]) -> MIDIEvent { MIDIEvent(a[0], .channel(status: [3: 0xB0, 5: 0xD0, 6: 0xE0][a[1]]! | UInt8(StyleTrack(rawValue: t)!.channel), d1: UInt8(a[2]), d2: a.count > 3 ? UInt8(a[3]) : 0)) }
            func same(_ x: MIDIEvent, _ y: MIDIEvent) -> Bool { if case let .channel(a, b, c) = x.kind, case let .channel(d, e, f) = y.kind { return x.tick == y.tick && a & 0xF0 == d & 0xF0 && b == e && (c == f || a & 0xF0 == 0xD0) }; return false }
            let new = (op["new"] as? [Int]).map(event)
            guard let old = (op["old"] as? [Int]).map(event) else { s.parts[p]!.tracks[t].controls.append(new!); return }
            guard let i = s.parts[p]!.tracks[t].controls.firstIndex(where: { same($0, old) }) else { missing.append("no controller \(old) in \(p.marker) \(t)"); return }
            if let new { s.parts[p]!.tracks[t].controls[i] = new } else { s.parts[p]!.tracks[t].controls.remove(at: i) }
        case "clear": let p = try part("p"); s.parts[p]!.tracks[t].notes = []; if op["controls"] as! Bool { s.parts[p]!.tracks[t].controls = [] }
        case "copy", "xcopy":
            // As the editor does it, from this style or from another one of the bank.
            let what = try XCTUnwrap(StyleCopy.What(rawValue: op["what"] as? String ?? "Chord Variation")), order: [StyleTrack] = KorgSet.tracks
            let r = try s.copying(StyleCopy(what, from: try part("from"), to: try part("to"), track: order[op["t"] as? Int ?? 0], onto: order[op["u"] as? Int ?? op["t"] as? Int ?? 0]), from: (op["index"] as? Int).map { bank[$0] })
            s = r.style; said += r.notes
        case "barjob":
            let from = op["from"] as! Int
            for p in s.apply(try XCTUnwrap(BarJob(rawValue: op["job"] as! String)), from..<(from + (op["n"] as! Int)), to: try parts()) { missing.append("bars \(p.marker)") }
        case "table": s.setChordTable(op["v"] as! [Int], for: try part("section"))
        case "transpose": s.setTranspose(try part("section"), StyleTrack(rawValue: t)!, ntt: op["ntt"] as? Int, low: op["low"] as? Int, high: op["high"] as? Int)
        case "bars": s.parts[try part("p")]!.bars = op["n"] as! Int
        case "meter": for p in try parts() { s.parts[p]!.beats = op["beats"] as! Int; s.parts[p]!.beatUnit = op["unit"] as! Int }
        case "sound": let v = op["v"] as! [Int]; for p in try parts() { (s.parts[p]!.tracks[t].bankMSB, s.parts[p]!.tracks[t].bankLSB, s.parts[p]!.tracks[t].program) = (v[0], v[1], v[2]) }
        case "expression": for p in try parts() { s.parts[p]!.tracks[t].expression = (op["v"] as! Int) }
        case "tempo": s.bpm = Double(op["bpm"] as! Int); s.tempoUnknown = nil
        case "name": s.name = op["name"] as! String
        case "source": s.parts[try part("p")]!.tracks[t].source = SourceChord(root: op["root"] as! Int, type: KorgSet.chordTypes[op["type"] as! Int])
        case "delete": s.parts[try part("p")] = nil
        default: XCTFail("unknown edit")
        }
    }
}
