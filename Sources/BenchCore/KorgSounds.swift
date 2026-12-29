import Foundation

/// Names for the numbers of Korg's built-in sounds, from the lists in `KorgSoundList`. A number that is not listed gets no name.
public enum KorgSounds {
    public typealias Address = KorgSetIndex.Address
    private static let marks: [(mark: Character, model: KeyboardModel)] = [("5", .pa5x), ("4", .pa4x), ("1", .pa1000), ("7", .pa700), ("3", .pa3x), ("9", .pa900), ("6", .pa600), ("0", .pa300)]
    /// The list used for a keyboard. Korg's KRONOS and Triton have other sounds, and styles are never made for them.
    public static func listed(for m: KeyboardModel) -> KeyboardModel { m.isPa ? m : .pa5x }

    static let all: [KeyboardModel: [Address: String]] = {
        var out: [KeyboardModel: [Address: String]] = [:], bank = (0, 0)
        for line in KorgSoundList.text.split(separator: "\n") {
            if line.first == "@" {
                let n = line.dropFirst().split(separator: ".").compactMap { Int($0) }
                if n.count == 2 { bank = (n[0], n[1]) }
                continue
            }
            let parts = line.split(separator: "|")
            guard let first = parts.first, let program = Int(first) else { continue }
            for p in parts.dropFirst() {
                guard let gap = p.firstIndex(of: " ") else { continue }
                let name = String(p[p.index(after: gap)...])
                for (mark, model) in marks where p[..<gap].contains(mark) { out[model, default: [:]][Address(msb: bank.0, lsb: bank.1, program: program)] = name }
            }
        }
        return out
    }()

    /// What the manual of this keyboard calls the sound. Nil if its list does not hold the number.
    public static func name(_ a: Address, on m: KeyboardModel) -> String? { all[listed(for: m)]?[a] }
    /// The first other model whose list holds the number, the newest first.
    static func elsewhere(_ a: Address, than m: KeyboardModel) -> (model: KeyboardModel, name: String)? {
        marks.lazy.filter { $0.model != listed(for: m) }.compactMap { x in all[x.model]?[a].map { (x.model, $0) } }.first
    }
}

/// What to call the sound of a track, and where that comes from.
public struct SoundLabel: Equatable, Sendable {
    public var title: String
    /// The number, always, and what is known about it.
    public var about: String
    /// Only for a number without a name: what Korg's lists say near it.
    public var hint: String?
    public enum Origin: Sendable { case list, set, general, own, none }
    /// Whether the name comes from Korg's list, the opened set or General MIDI.
    public var origin = Origin.none
}

public extension Style {
    private static let kits = [0: "Standard", 8: "Room", 16: "Power", 24: "Electronic", 25: "Analog", 32: "Jazz", 40: "Brush", 48: "Orchestra"]

    func soundLabel(_ t: StyleTrack, _ d: TrackData, on model: KeyboardModel) -> SoundLabel {
        if let o = d.own {
            var d = d; d.own = nil
            let x = soundLabel(t, d, on: model)
            return SoundLabel(title: o.name, about: "Your own sound. An exported style names \(d.program == nil ? "no sound" : "“\(x.title)”") here. \(d.program == nil ? "" : x.about)", origin: .own)
        }
        guard let p = d.program else { return SoundLabel(title: "Not chosen", about: "No sound is chosen.") }
        let number = "\(d.bankMSB ?? 0).\(d.bankLSB ?? 0).\(p)", list = KorgSounds.listed(for: model), at = "Bank \(d.bankMSB ?? 0).\(d.bankLSB ?? 0), program \(p)."
        let general = t.isDrums ? Self.kits[p].map { "\($0) kit" } ?? "Drum kit \(p)" : GM.programs[clamp(p, 0, 127)]
        guard let m = d.bankMSB else { return SoundLabel(title: general, about: "Program \(p), with no bank number.") }
        let a = KorgSetIndex.Address(msb: m, lsb: d.bankLSB ?? 0, program: p)
        if let own = soundName(a) { return SoundLabel(title: own, about: "\(at) The name comes from the set.", origin: .set) }
        // From 64 up, the second bank number points to sounds a user loaded, whose names are not in the file.
        if a.isUser { return SoundLabel(title: "User sound", about: "\(at) It was loaded by a user, and its name is not in this file.") }
        // The General MIDI sounds keep the names of the menu.
        if a.lsb == 0, t.isDrums ? m == 120 && Self.kits[p] != nil : m == 121 { return SoundLabel(title: general, about: at, origin: .general) }
        // Bank 0 is the XG bank in Korg's lists. A real .STG style also had 0 where the same track elsewhere names bank 99, 100 or 121,
        // so there it says nothing certain. Only in a .STY bank the numbers are known to mean what the lists say.
        let isPlain = m != 0 || korg != nil && !t.isDrums
        if isPlain, let n = KorgSounds.name(a, on: model) {
            return SoundLabel(title: n, about: "\(at) The name comes from the sound list in Korg's \(list.rawValue) manual.", origin: .list)
        }
        var hint: String?
        if !isPlain {
            let bank = t.isDrums ? 120 : 121, near = KorgSetIndex.Address(msb: bank, lsb: a.lsb, program: p)
            hint = "Bank 0 does not say for certain which sound is meant."
            if let n = KorgSounds.name(a, on: model) { hint! += " In Korg's list for the \(list.rawValue), these numbers are “\(n)”." }
            if let n = KorgSounds.name(near, on: model) { hint! += " If 0 stands for Korg's usual bank \(bank), the sound is “\(n)”." }
            hint! += " Check it on the keyboard."
        } else if m == 99 || m == 100 && a.lsb == 0 {
            hint = "Korg's Pa1000 and Pa700 manuals give this bank to Local \(m == 99 ? "sounds" : "drum kits"), without their names."
        } else if let x = KorgSounds.elsewhere(a, than: model) {
            hint = "It is not in Korg's list for the \(list.rawValue). On the \(x.model.rawValue) it is “\(x.name)”."
        } else { hint = "It is not in Korg's list for the \(list.rawValue)." }
        return SoundLabel(title: "Korg \(number)", about: at, hint: hint)
    }
}
