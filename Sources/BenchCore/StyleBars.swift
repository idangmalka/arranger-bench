import Foundation

/// Puts bars in, takes them out or plays them twice, for all tracks of a chord variation.
public enum BarJob: String, CaseIterable, Sendable, Identifiable {
    case insert = "Insert Empty Bars", cut = "Cut Bars", duplicate = "Duplicate Bars"
    public var id: String { rawValue }
}

public extension ChordVariation {
    /// The longest section a Korg style can have.
    static let mostBars = 32

    /// Why this can't be done. `bars` counts from 0. For `insert` they are the new bars, so they can begin just after the last one.
    func refusal(_ job: BarJob, _ range: Range<Int>) -> String? {
        if range.isEmpty || range.lowerBound < 0 { return "Choose at least one bar." }
        if job == .insert ? range.lowerBound > bars : range.upperBound > bars { return "There are only \(bars) bar\(bars == 1 ? "" : "s")." }
        if job == .cut, range.count >= bars { return "At least one bar has to stay." }
        if job != .cut, bars + range.count > max(bars, Self.mostBars) { return "A Korg style has at most \(Self.mostBars) bars in a section." }
        return nil
    }

    /// Does nothing where `refusal` gives a reason.
    mutating func apply(_ job: BarJob, _ range: Range<Int>, ppq: Int) {
        guard refusal(job, range) == nil else { return }
        let bar = barTicks(ppq), a = range.lowerBound * bar, b = range.upperBound * bar, end = length(ppq)
        for t in tracks.indices {
            let d = tracks[t], c = BarTrack(notes: d.notes, controls: d.controls, expression: d.expression)
            let made = switch job { case .insert: c.inserted(a, b - a); case .cut: c.cut(a, b); case .duplicate: c.duplicated(a, b, held: b == end ? b - 1 : b) }
            if made.notes != d.notes { tracks[t].notes = made.notes }
            if made.controls != d.controls { tracks[t].controls = made.controls }
        }
        bars += job == .cut ? -range.count : range.count
        // The last bars are gone, so what was held there is let go at the new end.
        if job == .cut, b == end { for t in tracks.indices { tracks[t].controls = Self.clip(tracks[t].controls, a) } }
    }
}

public extension Style {
    /// Does it in several chord variations of a section. Gives those that are too short for it, or would get too long, and stay as they are.
    mutating func apply(_ job: BarJob, _ range: Range<Int>, to ids: [PartID]) -> [PartID] {
        ids.sorted().filter { p in
            guard parts[p] != nil else { return false }
            guard parts[p]!.refusal(job, range) == nil else { return true }
            parts[p]!.apply(job, range, ppq: ppq)
            return false
        }
    }
}

/// The events of one track, in the order of time. Events of one tick keep their order.
private struct BarTrack {
    var notes: [StyleNote], controls: [MIDIEvent], expression: Int?

    /// Which setting an event changes: one controller, the bend or the pressure.
    private static func key(_ e: MIDIEvent) -> Int? {
        guard case let .channel(s, a, _) = e.kind else { return nil }
        return s & 0xF0 == 0xB0 ? Int(a) : s & 0xF0 == 0xE0 ? 200 : s & 0xF0 == 0xD0 ? 201 : nil
    }
    private var ordered: [MIDIEvent] { ChordVariation.inOrder(controls) }
    /// The last event of each setting before a tick.
    private func state(before tick: Int) -> [Int: MIDIEvent] {
        var out: [Int: MIDIEvent] = [:]
        for e in ordered where e.tick < tick { if let k = Self.key(e) { out[k] = e } }
        return out
    }
    /// The setting as it is where nothing has changed it, as far as that is known.
    private func rest(_ like: MIDIEvent) -> MIDIEvent? {
        guard case let .channel(s, a, _) = like.kind else { return nil }
        switch Self.key(like) {
        case 1, 2, 64: return MIDIEvent(0, .channel(status: s, d1: a, d2: 0))
        case 11: return MIDIEvent(0, .channel(status: s, d1: a, d2: UInt8(clamp(expression ?? 127, 0, 127))))
        case 200: return MIDIEvent(0, .channel(status: s, d1: 0, d2: 64))
        case 201: return MIDIEvent(0, .channel(status: s, d1: 0, d2: 0))
        default: return nil
        }
    }
    private static func moved(_ e: MIDIEvent, _ tick: Int) -> MIDIEvent { var e = e; e.tick = tick; return e }
    /// The events that lead from one state to another.
    private func change(_ from: [Int: MIDIEvent], _ to: [Int: MIDIEvent], at tick: Int, but there: Set<Int>) -> [MIDIEvent] {
        Set(from.keys).union(to.keys).subtracting(there).sorted().compactMap { k in
            let was = from[k] ?? to[k].flatMap(rest), now = to[k] ?? from[k].flatMap(rest)
            guard let now, was?.kind != now.kind else { return nil }
            return Self.moved(now, tick)
        }
    }

    /// Notes that began before go on as long as they did. A pedal or a bend does not reach into the new bars, which are silent.
    func inserted(_ at: Int, _ width: Int) -> (notes: [StyleNote], controls: [MIDIEvent]) {
        let held = state(before: at).filter { k, e in (k == 64 || k == 200) && (k == 64 ? { if case let .channel(_, _, v) = e.kind { v >= 64 } else { false } }() : e.kind != rest(e)?.kind) }
        let all = ordered, off = held.keys.sorted().compactMap { k in rest(held[k]!).map { Self.moved($0, at) } }, there = Set(all.filter { $0.tick == at }.compactMap(Self.key))
        // At the very end nothing follows that would need them again.
        let on = all.contains { $0.tick >= at } || notes.contains { $0.tick >= at } ? held.keys.sorted().filter { !there.contains($0) }.map { Self.moved(held[$0]!, at + width) } : []
        return (notes.map { n in var n = n; if n.tick >= at { n.tick += width }; return n },
                all.filter { $0.tick < at } + off + on + all.filter { $0.tick >= at }.map { Self.moved($0, $0.tick + width) })
    }

    /// What begins in these bars is gone. A note that rings into them ends there, or goes on after them if it did.
    func cut(_ a: Int, _ b: Int) -> (notes: [StyleNote], controls: [MIDIEvent]) {
        let all = ordered, there = Set(all.filter { $0.tick == b }.compactMap(Self.key))
        let made: [StyleNote] = notes.compactMap { n in
            var n = n
            if n.tick >= b { n.tick -= b - a; return n }
            if n.tick >= a { return nil }
            let end = n.tick + n.length
            if end > a { n.length = (end < b ? a : end - (b - a)) - n.tick }
            return n
        }
        let after = all.filter { $0.tick >= b }
        return (made, all.filter { $0.tick < a } + change(state(before: a), state(before: b), at: a, but: there) + after.map { Self.moved($0, $0.tick - (b - a)) })
    }

    /// Plays the bars again right after themselves. Each controller starts the second time as it did the first. A note that sounds
    /// through all of them is held through the copy too. In Korg's files, one that lasts to the end of a section stops a tick before it.
    func duplicated(_ a: Int, _ b: Int, held: Int) -> (notes: [StyleNote], controls: [MIDIEvent]) {
        let w = b - a, all = ordered, inside = all.filter { $0.tick >= a && $0.tick < b }, there = Set(inside.filter { $0.tick == a }.compactMap(Self.key))
        var made: [StyleNote] = [], copies: [StyleNote] = []
        for n in notes {
            var m = n
            if n.tick >= b { m.tick += w } else if n.tick >= a { copies.append(n.copy(tick: n.tick + w, length: n.length)) } else if n.tick + n.length >= held { m.length += w }
            made.append(m)
        }
        // A note that rings past these bars would now run into itself.
        for i in made.indices where made[i].tick >= a && made[i].tick < b && made[i].tick + made[i].length > b {
            let n = made[i]
            if let next = copies.filter({ $0.key == n.key && $0.isNoise == n.isNoise && $0.tick < n.tick + n.length }).map(\.tick).min() { made[i].length = next - n.tick }
        }
        return (made + copies, all.filter { $0.tick < b } + change(state(before: b), state(before: a), at: b, but: there) + inside.map { Self.moved($0, $0.tick + w) } + all.filter { $0.tick >= b }.map { Self.moved($0, $0.tick + w) })
    }
}
