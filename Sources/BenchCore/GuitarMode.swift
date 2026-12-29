import Foundation

/// The commands of a Guitar Mode track, by key, as listed in Korg's manuals (the same in all of them). The keyboard turns them
/// into notes on a virtual guitar whose fingerings Korg does not publish, so they are shown and carried. What the
/// Mac plays for them is only a guess, see `Strum`.
public enum GuitarMode {
    /// In this range a guitar track holds ordinary notes.
    public static let melody = 48...95
    private static let commands = [
        "Full Down", "Full Down Mute", "Full Up", "Full Up Mute", "Full Down Mute Body", "Full Down Slow",
        "Full Down Slow Mute", "Full Up Slow", "Up Mute 4-Strings", "Down 4-Strings", "Down Mute 4-Strings", "Up 4-Strings",
        "String 6 (E)", "Chord Root", "String 5 (A)", "Chord Fifth", "String 4 (D)", "String 3 (G)",
        "Mute All Strings", "String 2 (B)", "Power Chord", "String 1 (E)", "Full Down/Up", "Down/Up 4-Strings",
    ]
    /// Nil for ordinary notes, and for the keys between C#0 and B0, which Korg gives no meaning.
    public static func name(_ key: Int) -> String? {
        switch key {
        case 0..<12: "Chord on " + SourceChord(root: key, type: "Maj").name
        case 12: "Chord Shape"
        case 24..<48: commands[key - 24]
        case 96...127: "RX Noise"
        default: nil
        }
    }
    /// What the velocity adds: the chord of a progression, or the strings and the position of a chord shape.
    public static func detail(key: Int, velocity: Int) -> String? {
        if (0..<12).contains(key), KorgSet.chordTypes.indices.contains(velocity - 1) { return SourceChord(root: key, type: KorgSet.chordTypes[velocity - 1]).name }
        guard key == 12, (0...90).contains(velocity) else { return nil }
        let shape = max(0, velocity - 1), strings = [(1, 6), (2, 6), (1, 5), (3, 6), (2, 5), (1, 4), (4, 6), (3, 5), (2, 4), (1, 3), (5, 6), (4, 5), (3, 4), (2, 3), (1, 2)][shape / 6]
        return "strings \(strings.0) to \(strings.1), position \(shape % 6)"
    }
}

public extension TrackData {
    /// False for what only the keyboard can play: RX noises, and the commands of a guitar track.
    func isHeard(_ n: StyleNote) -> Bool { !n.isNoise && (!isGuitar || GuitarMode.melody.contains(n.key)) }
}
