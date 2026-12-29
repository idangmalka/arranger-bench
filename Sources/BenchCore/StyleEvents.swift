import Foundation

/// One line of a track's event list: a note, or a controller, bend, pressure or change of sound.
public struct StyleEvent: Identifiable, Equatable, Sendable {
    public enum ID: Hashable, Sendable {
        case note(UUID)
        /// The place in `TrackData.controls`. It holds until that list changes.
        case control(Int)
    }
    public enum Kind: Hashable, Sendable { case note, noise, controller(Int), bend, pressure, keyPressure(Int), other }
    public var id: ID, tick: Int, kind: Kind
    /// A note's key. For everything else see `value`.
    public var key: Int?, length: Int?
    /// A note's velocity, a controller's value, or a bend from -8192 to 8191.
    public var value: Int?

    /// The controllers that Korg styles use, for the menu that adds one.
    public static let controllers = [1, 2, 10, 11, 16, 64, 71, 74, 80, 81]
    public static func controllerName(_ n: Int) -> String {
        let names = [1: "Modulation", 2: "Breath", 7: "Volume", 10: "Pan", 11: "Expression", 64: "Sustain pedal", 71: "Resonance", 74: "Brightness"]
        return names[n].map { "\($0) (CC \(n))" } ?? "CC \(n)"
    }
    public var name: String {
        switch kind {
        case .note: "Note"
        case .noise: "RX noise"
        case .controller(let n): Self.controllerName(n)
        case .bend: "Pitch bend"
        case .pressure: "Pressure"
        case .keyPressure(let k): "Pressure on \(noteName(k))"
        case .other: "Sound change"
        }
    }
    public var values: ClosedRange<Int> { switch kind { case .note, .noise: 1...127; case .bend: -8192...8191; default: 0...127 } }
}

public extension TrackData {
    /// Everything on the track in the order of time. At one moment, controllers come before the notes they shape.
    var events: [StyleEvent] {
        let c = controls.enumerated().compactMap { i, e -> StyleEvent? in
            guard case let .channel(s, a, b) = e.kind else { return nil }
            let (kind, value): (StyleEvent.Kind, Int) = switch s & 0xF0 {
            case 0xB0: (.controller(Int(a)), Int(b))
            case 0xE0: (.bend, Int(b) << 7 + Int(a) - 8192)
            case 0xD0: (.pressure, Int(a))
            case 0xA0: (.keyPressure(Int(a)), Int(b))
            default: (.other, Int(a))
            }
            return StyleEvent(id: .control(i), tick: e.tick, kind: kind, value: value)
        }
        let n = notes.map { StyleEvent(id: .note($0.id), tick: $0.tick, kind: $0.isNoise ? .noise : .note, key: $0.key, length: $0.length, value: $0.velocity) }
        return (c + n.sorted { ($0.tick, $0.key!) < ($1.tick, $1.key!) }).enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }.map(\.element)
    }

    /// Gives one event new values, within what MIDI allows. The kind of event stays.
    mutating func update(_ id: StyleEvent.ID, tick: Int? = nil, key: Int? = nil, length: Int? = nil, value: Int? = nil) {
        switch id {
        case .note(let u):
            guard let i = notes.firstIndex(where: { $0.id == u }) else { return }
            if let tick { notes[i].tick = max(0, tick) }
            if let key { notes[i].key = clamp(key, 0, 127) }
            if let length { notes[i].length = max(1, length) }
            if let value { notes[i].velocity = clamp(value, 1, 127) }
        case .control(let i):
            guard controls.indices.contains(i), case let .channel(s, a, b) = controls[i].kind else { return }
            if let tick { controls[i].tick = max(0, tick) }
            guard let value else { return }
            switch s & 0xF0 {
            case 0xA0, 0xB0: controls[i].kind = .channel(status: s, d1: a, d2: UInt8(clamp(value, 0, 127)))
            case 0xE0: let v = clamp(value, -8192, 8191) + 8192; controls[i].kind = .channel(status: s, d1: UInt8(v & 127), d2: UInt8(v >> 7))
            case 0xC0, 0xD0: controls[i].kind = .channel(status: s, d1: UInt8(clamp(value, 0, 127)), d2: b)
            default: break
            }
        }
    }
    mutating func remove(_ ids: Set<StyleEvent.ID>) {
        notes.removeAll { ids.contains(.note($0.id)) }
        controls = controls.enumerated().filter { !ids.contains(.control($0.offset)) }.map(\.element)
    }
    /// Adds a controller, a bend or a pressure. Gives its place in the list.
    @discardableResult mutating func add(_ kind: StyleEvent.Kind, value: Int, at tick: Int, on t: StyleTrack) -> StyleEvent.ID? {
        let c = UInt8(t.channel)
        let new: MIDIEvent.Kind
        switch kind {
        case .controller(let n): new = .channel(status: 0xB0 | c, d1: UInt8(clamp(n, 0, 127)), d2: 0)
        case .bend: new = .channel(status: 0xE0 | c, d1: 0, d2: 64)
        case .pressure: new = .channel(status: 0xD0 | c, d1: 0, d2: 0)
        default: return nil
        }
        controls.append(MIDIEvent(max(0, tick), new))
        update(.control(controls.count - 1), value: value)
        return .control(controls.count - 1)
    }
}

public extension ChordVariation {
    /// Bar, beat and tick, each written as people count them: the first bar is 1, the first beat is 1 and the first tick is 0.
    func position(_ tick: Int, _ ppq: Int) -> String {
        let beat = max(1, barTicks(ppq) / beats)
        return "\(tick / barTicks(ppq) + 1).\(tick % barTicks(ppq) / beat + 1).\(tick % barTicks(ppq) % beat)"
    }
    /// Reads "3", "3.2" or "3.2.120". Nil if it means nothing or lies outside the section.
    func tick(_ text: String, _ ppq: Int) -> Int? {
        guard let n = Self.numbers(text, 3) else { return nil }
        let beat = max(1, barTicks(ppq) / beats), b = n.count > 1 ? n[1] : 1, t = n.count > 2 ? n[2] : 0
        guard (1...bars).contains(n[0]), (1...beats).contains(b), (0..<beat).contains(t) else { return nil }
        return (n[0] - 1) * barTicks(ppq) + (b - 1) * beat + t
    }
    /// A length in beats and ticks: "1.0" is one beat.
    func span(_ ticks: Int, _ ppq: Int) -> String { let beat = max(1, barTicks(ppq) / beats); return "\(ticks / beat).\(ticks % beat)" }
    func ticks(_ text: String, _ ppq: Int) -> Int? {
        let beat = max(1, barTicks(ppq) / beats)
        guard let n = Self.numbers(text, 2), n[0] <= 4096, n.count < 2 || n[1] < beat else { return nil }
        let all = n[0] * beat + (n.count > 1 ? n[1] : 0)
        return all > 0 ? all : nil
    }
    private static func numbers(_ text: String, _ most: Int) -> [Int]? {
        let p = text.trimmingCharacters(in: .whitespaces).split(omittingEmptySubsequences: false) { ".,:".contains($0) }, n = p.compactMap { Int($0) }
        return !n.isEmpty && n.count == p.count && n.count <= most && n.allSatisfy { $0 >= 0 } ? n : nil
    }
}
