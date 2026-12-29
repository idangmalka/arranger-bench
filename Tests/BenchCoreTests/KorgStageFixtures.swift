import Foundation
@testable import BenchCore

/// Random numbers that are the same on every run.
struct StageRandom {
    var state: UInt64
    init(_ seed: Int) { state = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15 &+ 77 }
    mutating func callAsFunction(_ n: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ z >> 30) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ z >> 27) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ z >> 31) >> 33) % n
    }
    mutating func pick<T>(_ a: [T]) -> T { a[self(a.count)] }
    mutating func chance(_ percent: Int) -> Bool { self(100) < percent }
}

/// Builds whole .STG files that look like the Pa5X's own, from made-up music: line breaks, spaces, set-up bars, running status and
/// everything around the styles that this app does not understand.
enum Stage {
    typealias Node = KorgTree.Node
    typealias Event = (tick: Int, bytes: [UInt8])
    static let head = "<?xml version=\"1.0\" encoding=\"utf-8\" standalone=\"yes\"?>\r\n"
    static func text(_ name: String, _ lines: [String]) -> Node { .leaf(name, Array((head + lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)) }
    static func file(_ root: [Node]) -> Data {
        func write(_ n: [Node]) -> [UInt8] {
            n.flatMap { n -> [UInt8] in
                let b = n.bytes ?? write(n.children), kind = n.bytes == nil ? "Branch" : "Leaf"
                return Array(kind.utf8) + [0] + n.raw + [0] + Bank.be32(b.count) + b
            }
        }
        let b = write(root)
        return Data(Array("Root\0\u{1}\0".utf8) + Bank.be32(b.count) + b)
    }

    static func varlen(_ v: Int) -> [UInt8] { var out = [UInt8(v & 127)], x = v >> 7; while x > 0 { out.insert(UInt8(x & 127) | 128, at: 0); x >>= 7 }; return out }
    static func track(_ events: [Event], end: Int, running: Bool = true) -> [UInt8] {
        var out: [UInt8] = [], last = 0, status: UInt8 = 0
        for (t, b) in events.enumerated().sorted(by: { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }).map(\.element) {
            out += varlen(t - last) + (running && b[0] < 0xF0 && b[0] == status ? Array(b.dropFirst()) : b); last = t
            status = b[0] < 0xF0 ? b[0] : 0
        }
        return out + varlen(end - last) + [0xFF, 0x2F, 0]
    }
    static func midi(_ tracks: [[UInt8]], format: Int = 1) -> [UInt8] {
        Array("MThd".utf8) + Bank.be32(6) + Bank.be16(format) + Bank.be16(tracks.count) + Bank.be16(384) + tracks.flatMap { Array("MTrk".utf8) + Bank.be32($0.count) + $0 }
    }
    static func setup(_ sound: [Int], tempo: Int?, meter: (Int, Int) = (4, 2), volume: Int = 100, expression: Int? = 127, name: String = "") -> [UInt8] {
        var e: [Event] = [(0, [0xFF, 3, UInt8(name.utf8.count)] + Array(name.utf8)), (0, [0xFF, 0x58, 4, UInt8(meter.0), UInt8(meter.1), 24, 8])]
        if let t = tempo { e.append((0, [0xFF, 0x51, 3] + Bank.be32(t).suffix(3))) }
        e += [(0, [0xF0, 7, 0x42, 0x7F, 0x78, 1, 2, 3, 0xF7]), (24, [0xB0, 0, UInt8(sound[0])]), (24, [0xB0, 32, UInt8(sound[1])]), (24, [0xC0, UInt8(sound[2])]), (24, [0xB0, 7, UInt8(volume)]), (24, [0xB0, 10, 64])]
        if let x = expression { e.append((24, [0xB0, 11, UInt8(x)])) }
        e.append((30, [0xF0, 5, 0x42, 0x7F, 0x78, 9, 0xF7]))
        return track(e, end: 1536)
    }
    static func notes(_ n: [[Int]], extra: [Event] = [], length: Int, running: Bool = true) -> [UInt8] {
        // Ends come first where one note follows another.
        let all: [(Int, Int, Event)] = n.flatMap { [($0[0] + $0[1], 0, (1536 + $0[0] + $0[1], [0x80, UInt8($0[2]), 64])), ($0[0], 2, (1536 + $0[0], [0x90, UInt8($0[2]), UInt8($0[3])]))] } + extra.map { ($0.tick, 1, (1536 + $0.tick, $0.bytes)) }
        return track(all.enumerated().sorted { ($0.element.0, $0.element.1, $0.offset) < ($1.element.0, $1.element.1, $1.offset) }.map(\.element.2), end: 1536 + length, running: running)
    }

    static func clipText(_ type: String, loops: Bool, sources: [(Int, String, String)] = [], table: ((Int) -> Int)? = nil) -> Node {
        var x = ["<CLIP type=\"PadClip\" version=\"0\" release=\"4\">", "  <RESOURCE name=\"Main.mid\"/>", "  <PARAMS>", "    <Sync start=\"\(loops ? 4 : 1)\" startrec=\"4\" sync=\"\(loops ? 2 : 3)\"/>",
                 "    <Loop number=\"\(loops ? -1 : 0)\" length=\"\(loops ? -1 : 0)\"/>", "    <Pattern type=\"\(type)\"/>", "    <Mystery a=\"&lt;1&gt;\" b='2'/>"]
        // The same number of sources gives the same settings, so that tracks differ and a style stays the same.
        let kind = sources.reduce(0) { $0 + $1.0 } % 4
        if type != "Drum" { x += ["    <KeyRange enabled=\"true\"/>", "    <KeyLow value=\"\([0, 21, 21, 36][kind])\"/>", "    <KeyHigh value=\"\([127, 108, 80, 96][kind])\"/>", "    <NTT value=\"\([3, 1, 0, 0][kind])\"/>", "    <NTR value=\"\(kind == 3 && type == "Accompaniment" ? 1 : 0)\"/>"] }
        x += sources.isEmpty ? ["    <ORIGINAL_CHORD/>"] : ["    <ORIGINAL_CHORD>"] + sources.map { "      <CV\($0.0) root=\"\($0.1)\" chord=\"\($0.2)\"/>" } + ["    </ORIGINAL_CHORD>"]
        if let table { x += ["    <CHORD_TABLE>"] + KorgTree.chordNames.enumerated().map { "      <\($1) cv=\"\(table($0))\"/>" } + ["    </CHORD_TABLE>"] }
        return text("ClipDescription.xml", x + ["  </PARAMS>", "</CLIP>"])
    }
    static func clip(_ name: String, _ tracks: [[UInt8]], _ about: Node, ending: String = ".pdc") -> Node { .branch(name + ending, [.leaf("Main.mid", midi(tracks)), about]) }
    static func scene(_ name: String, _ clips: [Node], beats: Int = 4, power: Int = 2) -> Node {
        let numbers = ["Bass.pdc": 1, "Drum.pdc": 2, "Perc.pdc": 3, "Acc1.pdc": 4, "Acc2.pdc": 5, "Acc3.pdc": 6, "Acc4.pdc": 7, "Acc5.pdc": 8, "Chords.csc": 10]
        return .branch(name + ".scn", clips + [text("SceneDescription.xml", ["<SCENE>"] + clips.map { "  <RESOURCE name=\"\($0.name)\" type=\"\($0.name.hasSuffix("csc") ? "ChordClip" : "PadClip")\" track=\"\(numbers[$0.name] ?? 9)\"/>" }
            + ["  <PARAMS>", "    <TimeSignature numerator=\"\(beats)\" denominator=\"\(power)\" beatsubdivisions=\"1\"/>", "    <OctaveTuning tracks=\"0\"/>", "  </PARAMS>", "</SCENE>"])])
    }
    static func chords(_ cvs: [[(Int, String)]], length: Int = 1536) -> Node {
        clip("Chords", [setup([0, 0, 0], tempo: nil)] + cvs.map { track($0.map { (1536 + $0.0, [0xFF, 1, UInt8($0.1.utf8.count)] + Array($0.1.utf8)) }, end: 1536 + length) }, text("ClipDescription.xml", ["<CLIP type=\"ChordClip\"/>"]), ending: ".csc")
    }
    static func pad(_ name: String, type: String = "Accompaniment", key: Int = 72) -> Node {
        clip(name, [setup([121, 1, 9], tempo: 500_000, meter: (3, 2)), notes([[96, 100, key, 80]], length: 1152)], clipText(type, loops: false, sources: type == "Drum" ? [] : [(1, "C", "Maj")]))
    }

    static func style(_ name: [UInt8] = Array("Groove".utf8), _ scenes: [Node], us: Int = 500_000, pads: [Node] = [pad("Clap", type: "Drum"), pad("Hit")]) -> Data {
        func shown(_ b: [UInt8]) -> [UInt8] { b.flatMap { $0 == 38 ? Array("&amp;".utf8) : [$0] } }
        let ids = Dictionary(uniqueKeysWithValues: KorgStageWriter.scenes.map { ($0.name + ".scn", $0) })
        let session = text("SessionDescription.xml", ["<SESSION>"] + scenes.compactMap { s in ids[s.name].map { "  <RESOURCE scenenum=\"\($0.number)\" role=\"\($0.role)\" name=\"\(s.name)\"/>" } } + ["  <PARAMS/>", "</SESSION>"])
        var core = Node.branch("", [.branch("Main.ssn", scenes + [session]), .leaf("MFX.mid", midi([track([(0, [0xF0, 3, 0x42, 1, 0xF7])], end: 10)], format: 0)),
                                    text("ClipDescription.xml", ["<CLIP type=\"StyleClip\">", "  <RESOURCE name=\"Main.ssn\" complement=\"MFX.mid\"/>", "  <PARAMS>", "    <Tempo bpm=\"\(60_000_000 / us)\"/>", "  </PARAMS>", "</CLIP>"])])
        core.raw = name + Array(".stc".utf8)
        let list = Node.leaf("SceneDescription.xml", Array((head + "<SCENE>\r\n  <RESOURCE name=\"").utf8) + shown(core.raw) + Array(("\" type=\"StyleClip\" track=\"9\"/>\r\n" + pads.map { "  <RESOURCE name=\"\($0.name)\" type=\"PadClip\" track=\"11\"/>\r\n" }.joined() + "  <PARAMS/>\r\n</SCENE>\r\n\r\n").utf8))
        let set = Node.branch("Keys.ksc", ["Lower", "Upper1", "Upper2", "Upper3", "MFX"].enumerated().map { i, n in .leaf(n + ".mid", midi([setup([121, 3, 10 + i], tempo: nil)], format: 0)) } + [text("ClipDescription.xml", ["<CLIP/>"])])
        return file([.branch("Main.ssn", [.branch("SongStyle1.scn", [core] + pads + [list]), .branch("Sets.ksa", [.branch("ks1", [set])]), text("SessionDescription.xml", ["<SESSION/>"])]),
                     text("StageDescription.xml", ["<STAGE version=\"2\">", "  <PARAMS>", "    <Tempo value=\"\(us)\"/>", "    <Track1Params mute=\"0\" fxGroup=\"0\"/>", "  </PARAMS>", "</STAGE>"])])
    }

    static let names = ["Bass", "Drum", "Perc", "Acc1", "Acc2", "Acc3", "Acc4", "Acc5"]

    /// A made-up style. The same number gives the same one.
    static func random(_ seed: Int) -> Data {
        var r = StageRandom(seed)
        let us = 60_000_000 / (60 + r(120)), waltz = r.chance(15)
        var places = KorgStageWriter.scenes.map(\.name), scenes: [Node] = []
        for i in stride(from: places.count - 1, to: 0, by: -1) { places.swapAt(i, r(i + 1)) }
        let chosen = Set(places.prefix(2 + r(5)))
        for place in KorgStageWriter.scenes.filter({ chosen.contains($0.name) }) {
            let limit = place.id.element.chordVariations, count = r.chance(35) ? 1 : 1 + r(limit), beats = waltz ? 3 : r.chance(8) ? 6 : 4, power = beats == 6 ? 3 : 2, bar = beats * 1536 >> power
            let bars = (0..<count).map { _ in 1 + r(3) }, shared = (0..<24).map { _ in 1 + r(count) }
            var clips: [Node] = []
            for (t, name) in names.enumerated() where r.chance(65) || clips.isEmpty && t == 7 {
                let drums = t == 1 || t == 2, guitar = t > 3 && r.chance(8), type = guitar ? "Guitar" : t == 1 ? "Drum" : t == 0 || t == 2 ? "Bass" : "Accompaniment"
                let own = r.chance(30) ? 1 : count, running = r.chance(80)
                var tracks = [setup([121, r(60), r(128)], tempo: us, meter: (beats, power), volume: 40 + r(88), expression: r.chance(70) ? r(128) : nil, name: r.chance(20) ? "x" : "")], sources: [(Int, String, String)] = []
                for k in 0..<own {
                    if own > 1, r.chance(8) {
                        // No notes, but controllers, as real files have them.
                        let length = bars[k] * bar
                        tracks.append(notes([], extra: (0...r(3)).map { _ in (r(length), r.pick([[0xB0, 74, UInt8(r(128))], [0xB0, 10, UInt8(r(128))], [0xB0, 11, UInt8(r(128))], [0xD0, UInt8(r(128))], [0xE0, 0, UInt8(r(128))]])) }, length: length, running: running)); continue
                    }
                    if own > 1, r.chance(15) { tracks.append(track([], end: 1536 + (r.chance(50) ? 0 : bars[k] * bar))); continue }
                    let length = (r.chance(12) ? max(1, bars[k] - 1) : bars[k]) * bar
                    var list: [[Int]] = [], extra: [Event] = []
                    for _ in 0..<(1 + r(9)) {
                        let at = r(length - 1), key = guitar ? 24 + r(12) : 30 + r(12)
                        list.append([at, min(length - at, 1 + r(500)), key, 1 + r(127)])
                    }
                    for _ in 0..<r(4) { extra.append((r(length), r.pick([[0xB0, 11, UInt8(r(128))], [0xB0, 1, UInt8(r(128))], [0xE0, UInt8(r(128)), UInt8(r(128))], [0xD0, UInt8(r(128))], [0xB0, 74, UInt8(r(128))], [0xFF, 6, 1, 65], [0xF0, 3, 0x42, 5, 0xF7]]))) }
                    // An end without a note, and a note without an end.
                    if r.chance(10) { extra.append((0, [0x80, 100, 0])) }
                    if r.chance(6) { extra.append((length - 1 - r(min(length - 1, 100)), [0x90, 101, 50])) }
                    tracks.append(notes(list, extra: extra, length: length, running: running))
                    if !drums, r.chance(90) { sources.append((k + 1, r.pick(["A", "C", "D", "F"]), r.pick(["Min", "Maj", "Dom7"]))) }
                }
                let mine = r.chance(12) ? (0..<24).map { _ in 1 + r(count) } : own == 1 ? [Int](repeating: 1, count: 24) : shared
                clips.append(clip(name, tracks, clipText(type, loops: place.id.element == .variation, sources: sources, table: r.chance(6) ? nil : { mine[$0] })))
            }
            if [.intro, .ending].contains(place.id.element), r.chance(50) { clips.append(chords([[(0, "A min"), (768, "Bb 7 / D")], [(0, "B 6 / F#")]])) }
            scenes.append(scene(place.name, clips, beats: beats, power: power))
        }
        return style(r.pick([Array("Groove".utf8), Array("Up & Down".utf8), Array("A/B 2.0".utf8), Array("Fr".utf8) + [0xE9]]), scenes, us: us, pads: r.chance(70) ? [pad("Clap", type: "Drum"), pad("Hit & Run")].filter { !$0.name.contains("&") } : [])
    }
}
