/// Plays notes from the Mac's own keyboard, on the same keys as Logic Pro's Musical Typing.
/// Works with key codes, which name a place on the keyboard, so it is the same in every language.
public struct MusicalTyping: Equatable, Sendable {
    public enum Command: Equatable, Sendable { case note(Int), octave(Int), velocity(Int), bend(Int), modulation(Int), sustain }

    /// A to ' are the white keys, C to F, and the row above has the black ones. Counted from the lowest C.
    public static let notes: [UInt16: Int] = [0: 0, 13: 1, 1: 2, 14: 3, 2: 4, 3: 5, 17: 6, 5: 7, 16: 8, 4: 9, 32: 10, 38: 11, 40: 12, 31: 13, 37: 14, 35: 15, 41: 16, 39: 17]
    /// The places of 1 and 2, of 3 to 8, of Z and X, and of C and V.
    public static let bends: [UInt16] = [18, 19], modulations: [UInt16] = [20, 21, 23, 22, 26, 28], octaves: [UInt16] = [6, 7], velocities: [UInt16] = [8, 9]
    public static let tab: UInt16 = 48
    public static let span = 17, start = 60, levels = [0, 25, 51, 76, 102, 127]
    private static let bases = 12...108

    /// The C that the A key plays.
    public private(set) var base = start
    public private(set) var velocity = 100
    /// -1, 0 or 1: down, middle, up.
    public var bend = 0
    /// 0 to 127.
    public var modulation = 0
    public var sustain = false
    public init() {}

    public static func command(_ code: UInt16) -> Command? {
        if let n = notes[code] { return .note(n) }
        if let i = bends.firstIndex(of: code) { return .bend(i == 0 ? -1 : 1) }
        if let i = modulations.firstIndex(of: code) { return .modulation(levels[i]) }
        if let i = octaves.firstIndex(of: code) { return .octave(i == 0 ? -1 : 1) }
        if let i = velocities.firstIndex(of: code) { return .velocity(i == 0 ? -1 : 1) }
        return code == tab ? .sustain : nil
    }
    /// All keys that write something. Those without a job must stay silent too, or they would start a search or jump in a list.
    public static func isCharacter(_ code: UInt16) -> Bool { code <= 50 && ![36, 48, 49].contains(code) }

    /// Moves by whole octaves, and stops at the ends.
    public mutating func moveOctave(_ by: Int) { base = min(max(base + 12 * by, Self.bases.lowerBound), Self.bases.upperBound) }
    /// Goes to the octave that puts a key near the middle.
    public mutating func center(on key: Int) { base = min(max(Int((Double(key - Self.span / 2) / 12).rounded()) * 12, Self.bases.lowerBound), Self.bases.upperBound) }
    public mutating func changeVelocity(_ by: Int) { setVelocity(velocity + 10 * by) }
    public mutating func setVelocity(_ v: Int) { velocity = min(max(v, 1), 127) }
}

public extension Zone {
    /// This recording alone on every key: as it was recorded on middle C, higher and lower on the others.
    var onAllKeys: Multisample {
        var z = self
        z.root = 60; z.tune = 0; z.low = 0; z.high = 127; z.velLow = 1; z.velHigh = 127; z.fixedPitch = false
        return Multisample(name: name, zones: [z])
    }
}
