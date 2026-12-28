import CoreMIDI
import Foundation

/// Listens to every connected MIDI keyboard. Notes arrive on the main queue; velocity 0 means released.
public final class MIDIInput: @unchecked Sendable {
    private var client = MIDIClientRef(), port = MIDIPortRef()
    private var connected = Set<MIDIEndpointRef>()
    private let onNote: @MainActor (_ key: Int, _ velocity: Int) -> Void
    private let onDevices: @MainActor ([String]) -> Void

    public init(onDevices: @escaping @MainActor ([String]) -> Void, onNote: @escaping @MainActor (Int, Int) -> Void) {
        self.onNote = onNote; self.onDevices = onDevices
    }
    deinit { if client != 0 { MIDIClientDispose(client) } }

    /// Can take a moment while the MIDI server starts, so it runs in the background.
    public func start() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard MIDIClientCreateWithBlock("Arranger Bench" as CFString, &client, { [weak self] m in
                if m.pointee.messageID == .msgSetupChanged { self?.connect() }
            }) == noErr else { return }
            MIDIInputPortCreateWithProtocol(client, "Input" as CFString, ._1_0, &port) { [weak self] list, _ in
                guard let self else { return }
                var notes: [(Int, Int)] = []
                for p in list.unsafeSequence() {
                    let words = withUnsafeBytes(of: p.pointee.words) { raw in (0..<min(Int(p.pointee.wordCount), 64)).map { raw.load(fromByteOffset: $0 * 4, as: UInt32.self) } }
                    notes += Self.notes(in: words)
                }
                guard !notes.isEmpty else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { for n in notes { self.onNote(n.0, n.1) } } }
            }
            connect()
        }
    }

    private func connect() {
        DispatchQueue.main.async { [self] in
            var names: [String] = [], now = Set<MIDIEndpointRef>()
            for i in 0..<MIDIGetNumberOfSources() {
                let s = MIDIGetSource(i)
                now.insert(s)
                if !connected.contains(s) { MIDIPortConnectSource(port, s, nil) }
                var n: Unmanaged<CFString>?
                MIDIObjectGetStringProperty(s, kMIDIPropertyDisplayName, &n)
                names.append(n?.takeRetainedValue() as String? ?? "MIDI device")
            }
            connected = now
            MainActor.assumeIsolated { onDevices(names) }
        }
    }

    /// Reads note events from Universal MIDI Packet words (MIDI 1.0 channel voice messages).
    static func notes(in words: [UInt32]) -> [(key: Int, velocity: Int)] {
        var out: [(Int, Int)] = [], i = 0
        while i < words.count {
            let w = words[i], type = w >> 28
            if type == 2 {
                let status = w >> 20 & 0xF, key = Int(w >> 8 & 0x7F), vel = Int(w & 0x7F)
                if status == 9 { out.append((key, vel)) } else if status == 8 { out.append((key, 0)) }
            }
            i += [0, 1, 2, 6, 7].contains(type) ? 1 : [3, 4, 8, 9, 10].contains(type) ? 2 : [11, 12].contains(type) ? 3 : 4
        }
        return out
    }
}
