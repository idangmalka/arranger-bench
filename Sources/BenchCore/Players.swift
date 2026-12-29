import Accelerate
import AVFoundation
import Foundation

// Opening the audio device can block for a long time if a device misbehaves. Both players therefore
// leave it untouched until the first note, and do all audio work on a private queue, never on the caller's thread.

/// Plays a multisample by handing Apple's sampler the same SoundFont the app exports.
/// A map too big for one sampler is cut into stretches of keys, and several samplers hold the ones played last.
public final class SamplePlayer: @unchecked Sendable {
    private final class Slot {
        let sampler = AVAudioUnitSampler()
        /// The keys it holds, or nil if that belongs to an older version of the samples.
        var keys: ClosedRange<Int>?
        var used = 0
    }
    private let queue = DispatchQueue(label: "bench.sample-player", qos: .userInteractive)
    let engine = AVAudioEngine()
    private let mix = AVAudioMixerNode()
    /// Three loud notes already pass full scale, and the sound device would clip them.
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    private var connected = false, rate = 0.0, format: AVAudioFormat?
    private var loaded: Multisample?, blocks: [SoundFont.PreviewBlock] = [], sounds: [Bool] = []
    private var slots: [Slot] = [], limit = 1, uses = 0
    /// Where each key that is down is playing.
    private var held: [Int: Slot] = [:]
    private var bend = 0, modulation = 0
    /// Rounds of sound finished so far, counted by the sound thread. Never freed, because that thread may outlive the player.
    private let rounds: UnsafeMutablePointer<Int> = { let p = UnsafeMutablePointer<Int>.allocate(capacity: 1); p.initialize(to: 0); return p }()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bench-preview-\(UUID().uuidString)")

    public init() { engine.attach(mix); engine.attach(limiter) }
    deinit { cleanUp() }
    /// Call before quitting; the preview copy can be large.
    public func cleanUp() { try? FileManager.default.removeItem(at: folder) }

    /// `done` is called on the player's queue once the note has started, or with the error that stopped it.
    public func on(_ key: Int, velocity: Int = 100, in ms: Multisample, done: @escaping @Sendable (Error?) -> Void) {
        queue.async { [self] in
            do {
                guard !ms.zones.isEmpty else { return done(nil) }
                connect()
                if !engine.isRunning { try engine.start() }
                // Names do not affect the sound, so renaming must not reload a large bank.
                var ms = ms
                ms.name = "Preview"; ms.soundID = nil; ms.soundVersion = nil
                for i in ms.zones.indices { ms.zones[i].name = "S\(i)"; ms.zones[i].detected = nil }
                if loaded != ms { take(ms) }
                let key = clamp(key, 0, 127)
                // A key without samples is silent, not an error.
                guard sounds[key], let block = blocks.first(where: { $0.keys.contains(key) }) else { return done(nil) }
                let slot = try slots.first { $0.keys == block.keys } ?? load(block, of: ms)
                if let old = held[key], old !== slot { old.sampler.stopNote(UInt8(key), onChannel: 0) }
                uses += 1; slot.used = uses; held[key] = slot
                slot.sampler.startNote(UInt8(key), withVelocity: UInt8(clamp(velocity, 1, 127)), onChannel: 0)
                done(nil)
            } catch { done(error) }
        }
    }
    private func take(_ ms: Multisample) {
        (blocks, sounds) = SoundFont.previewBlocks(ms)
        loaded = ms
        // Stretches can share recordings, and each sampler has its own copy, so long ones get fewer samplers.
        limit = min(blocks.count, max(2, min(8, 400_000_000 / max(1, blocks.map(\.bytes).max() ?? 1))))
        for s in slots { s.keys = nil }
        while slots.count > limit { let s = slots.removeLast(); held = held.filter { $0.value !== s }; engine.detach(s.sampler) }
    }
    private func load(_ block: SoundFont.PreviewBlock, of ms: Multisample) throws -> Slot {
        guard block.ranges <= SoundFont.previewLimit else {
            throw FormatError("\(block.ranges) velocity layers meet on \(noteName(block.keys.lowerBound)). The preview can play at most \(SoundFont.previewLimit) on one key.")
        }
        let data = try SoundFont.preview(ms, keys: block.keys)
        // A sampler with no key down is used first, so that a second key does not cut off the first.
        let busy = { (s: Slot) in self.held.values.contains { $0 === s } }
        var slot = slots.min { (busy($0) ? 1 : 0, $0.keys == nil ? 0 : 1, $0.used) < (busy($1) ? 1 : 0, $1.keys == nil ? 0 : 1, $1.used) }
        if slots.count < limit, slot.map({ busy($0) || $0.keys != nil }) ?? true {
            let s = Slot()
            engine.attach(s.sampler)
            engine.connect(s.sampler, to: mix, fromBus: 0, toBus: mix.nextAvailableInputBus, format: format)
            slots.append(s); slot = s
        }
        let s = slot!
        s.keys = nil; held = held.filter { $0.value !== s }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("\(slots.firstIndex { $0 === s }!).sf2")
        try data.write(to: file)
        try s.sampler.loadSoundBankInstrument(at: file, program: 0, bankMSB: 0x79, bankLSB: 0)
        // The sampler drops a note that comes before it has made sound with the new bank once. The first round may have begun too early.
        let from = rounds.pointee, until = Date() + 0.3
        while rounds.pointee < from + 2, Date() < until { usleep(500) }
        s.keys = block.keys
        turnWheels(s)
        return s
    }
    /// Runs at the rate of the sound device: converting after the limiter would let peaks grow again.
    private func connect() {
        let now = engine.outputNode.outputFormat(forBus: 0).sampleRate
        guard !connected || now != rate && now > 0 else { return }
        if connected { engine.stop() }
        format = now > 0 ? AVAudioFormat(standardFormatWithSampleRate: now, channels: 2) : nil
        for (i, s) in slots.enumerated() { engine.connect(s.sampler, to: mix, fromBus: 0, toBus: i, format: format) }
        engine.connect(mix, to: limiter, format: format)
        engine.connect(limiter, to: engine.mainMixerNode, format: format)
        rate = now; loaded = nil
        guard !connected else { return }
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002, 0)
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.05, 0)
        // The limiter lets the first steep edge through, so whatever is still too loud is cut off here.
        AudioUnitAddRenderNotify(limiter.audioUnit, { rounds, flags, _, _, frames, io in
            guard flags.pointee.contains(.unitRenderAction_PostRender) else { return noErr }
            rounds.assumingMemoryBound(to: Int.self).pointee += 1
            guard let io else { return noErr }
            var low: Float = -1, high: Float = 1
            for b in UnsafeMutableAudioBufferListPointer(io) {
                guard let x = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                vDSP_vclip(x, 1, &low, &high, x, 1, vDSP_Length(min(Int(frames), Int(b.mDataByteSize) / 4)))
            }
            return noErr
        }, rounds)
        connected = true
    }
    /// The pitch wheel, from -1 to 1 for two half steps down to up, and the modulation wheel, 0 to 127. They stay where they are put.
    public func wheels(bend: Int, modulation: Int) {
        queue.async { [self] in self.bend = clamp(bend, -1, 1); self.modulation = clamp(modulation, 0, 127); for s in slots { turnWheels(s) } }
    }
    private func turnWheels(_ s: Slot) {
        s.sampler.sendPitchBend(wheel(bend), onChannel: 0)
        s.sampler.sendController(1, withValue: UInt8(modulation), onChannel: 0)
    }
    public func off(_ key: Int) {
        queue.async { [self] in
            let key = clamp(key, 0, 127)
            held.removeValue(forKey: key)?.sampler.stopNote(UInt8(key), onChannel: 0)
        }
    }
}

private func wheel(_ bend: Int) -> UInt16 { UInt16(clamp(8192 + bend * 8192, 0, 16383)) }

/// Loops one chord variation on the General MIDI synth built into macOS, or some of its tracks on samplers with a set's own sounds.
public final class StylePlayer: @unchecked Sendable {
    let queue = DispatchQueue(label: "bench.style-player", qos: .userInteractive)
    let engine = AVAudioEngine()
    private let synth = AVAudioUnitMIDIInstrument(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_MusicDevice, componentSubType: kAudioUnitSubType_DLSSynth,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    private final class Voice { let sampler = AVAudioUnitSampler(); var holds: SetSounds.Instrument? }
    /// By track, made when first needed. Only the keys of what a voice holds go to it.
    private var voices: [Int: Voice] = [:]
    /// The person's own sounds of the section on screen. They play with and without a loop, and are loaded with the first note.
    private var standing: [Int: SetSounds.Instrument] = [:]
    private let mix = AVAudioMixerNode()
    /// Own samples are often as loud as a file can hold, and several tracks together would be cut off.
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    private var connected = false
    private var sequencer: AVAudioSequencer?
    /// Every key the running loop can be holding, by channel.
    private var sounding: [UInt8: Set<UInt8>] = [:]
    private struct Clock { var start: Date, offset: Double, seconds: Double }
    private let lock = NSLock()
    private var clock: Clock?

    public init() { engine.attach(synth); engine.attach(mix); engine.attach(limiter) }

    /// Tells which own sounds belong to the tracks on screen. Opens no sound device.
    public func own(_ sounds: [Int: SetSounds.Instrument]) { queue.async { [self] in standing = sounds } }

    /// 0..<1 through the loop, or nil when no sound is running. Safe to call from any thread.
    public var progress: Double? {
        lock.withLock { clock.map { ($0.offset + Date().timeIntervalSince($0.start) / $0.seconds).truncatingRemainder(dividingBy: 1) } }
    }

    private func prepare() throws {
        if !connected {
            engine.connect(synth, to: mix, format: nil); engine.connect(mix, to: limiter, format: nil); engine.connect(limiter, to: engine.mainMixerNode, format: nil)
            AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002, 0)
            AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.05, 0)
            connected = true
        }
        if !engine.isRunning { try engine.start() }
    }

    /// Restarts at the same place in the loop if already playing, so edits are heard at once.
    public func play(_ style: Style, part: PartID, muted: Set<Int> = [], click: Bool = false, sounds: [Int: SetSounds.Instrument] = [:], done: @escaping @Sendable (Error?) -> Void) {
        queue.async { [self] in
            do { try start(style, part, muted, click, sounds); done(nil) } catch { halt(); done(error) }
        }
    }

    private func start(_ style: Style, _ part: PartID, _ muted: Set<Int>, _ click: Bool, _ sounds: [Int: SetSounds.Instrument]) throws {
        // RX noises and guitar commands would be wrong notes on the Mac's instruments. Without them here, no later step can play one.
        // Of two hits on one key at one moment one is enough: stopping a key once must be sure to silence it.
        var style = style
        for t in StyleTrack.allCases { if let d = style.parts[part]?.tracks[t.rawValue] { style.parts[part]!.tracks[t.rawValue].notes = Style.tidied(d.notes.filter(d.isHeard)) } }
        guard let cv = style.parts[part] else { return }
        try prepare()
        // The old loop goes on while new sounds are loaded.
        load(sounds)
        let resume = progress ?? 0
        halt(keepClock: true)
        let own = voices.keys.sorted().filter { voices[$0]!.holds != nil && !muted.contains($0) }
        let beats = Double(cv.length(style.ppq)) / Double(style.ppq)
        let s = AVAudioSequencer(audioEngine: engine)
        // One MIDI track for the Mac's synth, then one for each sampler.
        var rest = style
        for i in own { rest.parts[part]!.tracks[i].notes.removeAll { plays(i, $0.key) } }
        let files = [Self.preview(rest, part, muted, click)] + own.map { i in
            var one = style; one.parts[part]!.tracks[i].notes.removeAll { !plays(i, $0.key) }
            var f = Self.preview(one, part, Set(0..<8).subtracting([i]), false)
            // The tempo is in the first track. A sampler holds one sound and needs no choice of program or channel.
            f.events.removeAll { if case let .channel(st, a, _) = $0.kind { st & 0xF0 == 0xC0 || st & 0xF0 == 0xB0 && (a == 0 || a == 32) } else { true } }
            f.events = f.events.map { if case let .channel(st, a, b) = $0.kind { MIDIEvent($0.tick, .channel(status: st & 0xF0, d1: a, d2: b)) } else { $0 } }
            return f
        }
        try s.load(from: MIDIFile.data(files), options: [])
        guard s.tracks.count == files.count else { throw FormatError("The preview could not be prepared.") }
        for (n, t) in s.tracks.enumerated() {
            t.destinationAudioUnit = n == 0 ? synth : voices[own[n - 1]]!.sampler
            t.loopRange = AVBeatRange(start: 0, length: beats)
            t.isLoopingEnabled = true
            t.numberOfLoops = AVMusicTrackLoopCount.forever.rawValue
        }
        // Starting mid-loop skips the sound choices at tick 0, so send them directly.
        for t in StyleTrack.allCases {
            let d = cv.tracks[t.rawValue]
            for (unit, ch) in outs(t) {
                // Clear what the previous section left behind: modulation, pan, pedal, bend.
                unit.sendController(121, withValue: 0, onChannel: ch)
                unit.sendController(10, withValue: 64, onChannel: ch)
                unit.sendController(7, withValue: UInt8(clamp(d.volume ?? 100, 0, 127)), onChannel: ch)
                if unit === synth { unit.sendProgramChange(UInt8(clamp(d.program ?? 0, 0, 127)), bankMSB: t.isDrums ? 120 : 121, bankLSB: 0, onChannel: ch) }
                unit.sendController(11, withValue: UInt8(clamp(d.expression ?? 127, 0, 127)), onChannel: ch)
            }
        }
        s.currentPositionInBeats = resume * beats
        s.prepareToPlay()
        try s.start()
        sequencer = s
        for t in StyleTrack.allCases where !muted.contains(t.rawValue) {
            sounding[UInt8(t.channel)] = Set(cv.tracks[t.rawValue].notes.map { UInt8(clamp($0.key, 0, 127)) })
        }
        // Notes already sounding at this point would otherwise stay silent until the loop comes round.
        let now = Int(resume * Double(cv.length(style.ppq)))
        // Controllers from earlier in the loop still apply here, so send the last value of each.
        for t in StyleTrack.allCases where now > 0 {
            var last: [Int: (UInt8, UInt8, UInt8)] = [:]
            for e in ChordVariation.inOrder(cv.tracks[t.rawValue].controls) where e.tick < now {
                guard case let .channel(st, a, b) = e.kind, [0xB0, 0xD0, 0xE0].contains(st & 0xF0), !(st & 0xF0 == 0xB0 && (a == 0 || a == 32)) else { continue }
                last[Int(st & 0xF0) << 8 | (st & 0xF0 == 0xB0 ? Int(a) : 0)] = (st & 0xF0, a, b)
            }
            for (st, a, b) in last.values { for (unit, ch) in outs(t) { unit.sendMIDIEvent(st | ch, data1: a, data2: b) } }
        }
        // They start a moment after the release above: at the same instant the synth drops them.
        if now > 0 {
            for t in StyleTrack.allCases where !muted.contains(t.rawValue) && !t.isDrums && cv.tracks[t.rawValue].own?.isKit != true {
                for n in cv.tracks[t.rawValue].notes where n.tick < now && n.tick + n.length > now + 1 {
                    let (unit, ch) = out(t, n.key)
                    MusicDeviceMIDIEvent(unit.audioUnit, UInt32(0x90 | ch), UInt32(clamp(n.key, 0, 127)), UInt32(clamp(n.velocity, 1, 127)), 100)
                }
            }
        }
        lock.withLock { clock = Clock(start: Date(), offset: resume, seconds: beats * 60 / clamp(style.bpm, 20, 400)) }
    }

    /// While rebuilding, the old clock stays readable so that recording misses nothing.
    private func halt(keepClock: Bool = false) {
        if !keepClock { lock.withLock { clock = nil } }
        guard connected else { return }
        // A long sample that a single key started rings on after the key, so it is ended here also when no loop ran.
        for v in voices.values where v.holds != nil { v.sampler.reset() }
        // Only silence what was playing: a needless All Notes Off can land after the next start and cut its first notes.
        guard let running = sequencer else { return }
        running.stop()
        sequencer = nil
        // Release each note by name. All Notes Off is handled late by the synth and would also cut the notes that follow it.
        for (ch, keys) in sounding { for k in keys { synth.stopNote(k, onChannel: ch) } }
        sounding = [:]
    }
    /// Gives each track its sound. A sampler that has none left, or fails, leaves its track to the synth.
    private func load(_ sounds: [Int: SetSounds.Instrument], only: Bool = false) {
        var fresh = false
        for (i, v) in voices where !only && sounds[i] == nil && v.holds != nil { v.sampler.reset(); v.holds = nil }
        for (i, x) in sounds where voices[i]?.holds != x {
            let v = voices[i] ?? Voice()
            if voices[i] == nil { voices[i] = v; engine.attach(v.sampler); engine.connect(v.sampler, to: mix, fromBus: 0, toBus: mix.nextAvailableInputBus, format: nil) }
            v.holds = nil
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("bench-\(UUID().uuidString).sf2")
            defer { try? FileManager.default.removeItem(at: file) }
            guard (try? x.bank.write(to: file)) != nil, (try? v.sampler.loadSoundBankInstrument(at: file, program: 0, bankMSB: 0x79, bankLSB: 0)) != nil else { continue }
            v.holds = x; fresh = true
        }
        guard fresh else { return }
        // A sampler drops notes that come before it has made sound with the new bank once.
        func now() -> AVAudioTime? { engine.outputNode.lastRenderTime }
        var last = now()?.sampleTime, rounds = 0
        let until = Date() + 0.3
        while rounds < 3, Date() < until { usleep(500); let t = now()?.sampleTime; if t != last { last = t; rounds += 1 } }
    }
    /// A sampler hears its notes on the first channel: on the tenth it stays silent.
    private typealias Out = (unit: AVAudioUnitMIDIInstrument, ch: UInt8)
    private func plays(_ track: Int, _ key: Int) -> Bool { voices[track]?.holds?.keys.contains(key) == true }
    /// Without a loop nobody has said which sounds belong to the style that is open now, so single keys then play the synth.
    private func out(_ t: StyleTrack, _ key: Int) -> Out {
        if sequencer == nil {
            guard let x = standing[t.rawValue] else { return (synth, UInt8(t.channel)) }
            if voices[t.rawValue]?.holds != x { load([t.rawValue: x], only: true) }
        }
        return plays(t.rawValue, key) ? (voices[t.rawValue]!.sampler, 0) : (synth, UInt8(t.channel))
    }
    /// All that can sound for a track.
    private func outs(_ t: StyleTrack) -> [Out] { [(synth, UInt8(t.channel))] + (voices[t.rawValue].map { $0.holds == nil ? [] : [($0.sampler, UInt8(0))] } ?? []) }

    public func stop() { queue.async { [self] in halt() } }

    /// macOS only has the GM bank, so Korg-specific banks fall back to it for listening.
    private static func preview(_ style: Style, _ part: PartID, _ muted: Set<Int>, _ click: Bool) -> MIDIFile {
        var s = style
        for t in StyleTrack.allCases {
            s.parts[part]?.tracks[t.rawValue].bankMSB = t.isDrums ? 120 : 121
            s.parts[part]?.tracks[t.rawValue].bankLSB = 0
            s.parts[part]?.tracks[t.rawValue].controls.removeAll {
                if case let .channel(st, a, _) = $0.kind { return st & 0xF0 == 0xB0 && (a == 0 || a == 32) }
                return true
            }
        }
        var f = s.midi(only: part, muted: muted)
        if click, let cv = s.parts[part] {
            let beat = max(1, cv.barTicks(s.ppq) / cv.beats)
            for (n, t) in stride(from: 0, to: cv.length(s.ppq), by: beat).enumerated() {
                let key: UInt8 = n % cv.beats == 0 ? 76 : 77
                f.events.append(MIDIEvent(t, .channel(status: 0x99, d1: key, d2: 100)))
                f.events.append(MIDIEvent(t + beat / 4, .channel(status: 0x89, d1: key, d2: 0)))
            }
            f.events = f.events.enumerated().sorted { ($0.element.tick, $0.offset) < ($1.element.tick, $1.offset) }.map(\.element)
        }
        return f
    }

    /// Live playing from a MIDI keyboard.
    public func live(_ key: Int, velocity: Int, track: StyleTrack, program: Int?) {
        let k = UInt8(clamp(key, 0, 127))
        queue.async { [self] in
            guard (try? prepare()) != nil else { return }
            // What was held when the sound changed is let go in both places.
            if velocity > 0 {
                let (unit, ch) = out(track, key)
                if sequencer == nil, unit === synth { unit.sendProgramChange(UInt8(clamp(program ?? 0, 0, 127)), bankMSB: track.isDrums ? 120 : 121, bankLSB: 0, onChannel: ch) }
                unit.startNote(k, withVelocity: UInt8(clamp(velocity, 1, 127)), onChannel: ch)
            } else { for (unit, ch) in outs(track) { unit.stopNote(k, onChannel: ch) } }
        }
    }

    /// The same two wheels as in `SamplePlayer`, for one track. A loop that starts anew brings its own positions.
    public func wheels(bend: Int, modulation: Int, track: StyleTrack) {
        queue.async { [self] in
            guard engine.isRunning else { return }
            for (unit, ch) in outs(track) {
                unit.sendPitchBend(wheel(bend), onChannel: ch)
                unit.sendController(1, withValue: UInt8(clamp(modulation, 0, 127)), onChannel: ch)
            }
        }
    }

    /// Changes a track's expression at once, without rebuilding the loop.
    public func setExpression(_ value: Int, track: StyleTrack) {
        queue.async { [self] in if sequencer != nil { for (unit, ch) in outs(track) { unit.sendController(11, withValue: UInt8(clamp(value, 0, 127)), onChannel: ch) } } }
    }

    public func audition(_ key: Int, track: StyleTrack, program: Int?) {
        let k = UInt8(clamp(key, 0, 127))
        queue.async { [self] in
            guard (try? prepare()) != nil else { return }
            let (unit, ch) = out(track, key)
            // The last one may still ring, and clicks must not pile up.
            if sequencer == nil, unit !== synth { unit.reset() }
            if unit === synth { unit.sendProgramChange(UInt8(clamp(program ?? 0, 0, 127)), bankMSB: track.isDrums ? 120 : 121, bankLSB: 0, onChannel: ch) }
            unit.startNote(k, withVelocity: 96, onChannel: ch)
            queue.asyncAfter(deadline: .now() + 0.25) { unit.stopNote(k, onChannel: ch) }
        }
    }
}

public enum GM {
    public static let programs = """
    Acoustic Piano,Bright Piano,Electric Grand,Honky-tonk,Electric Piano 1,Electric Piano 2,Harpsichord,Clavinet,\
    Celesta,Glockenspiel,Music Box,Vibraphone,Marimba,Xylophone,Tubular Bells,Dulcimer,\
    Drawbar Organ,Percussive Organ,Rock Organ,Church Organ,Reed Organ,Accordion,Harmonica,Tango Accordion,\
    Nylon Guitar,Steel Guitar,Jazz Guitar,Clean Guitar,Muted Guitar,Overdriven Guitar,Distortion Guitar,Guitar Harmonics,\
    Acoustic Bass,Finger Bass,Pick Bass,Fretless Bass,Slap Bass 1,Slap Bass 2,Synth Bass 1,Synth Bass 2,\
    Violin,Viola,Cello,Contrabass,Tremolo Strings,Pizzicato Strings,Harp,Timpani,\
    String Ensemble 1,String Ensemble 2,Synth Strings 1,Synth Strings 2,Choir Aahs,Voice Oohs,Synth Voice,Orchestra Hit,\
    Trumpet,Trombone,Tuba,Muted Trumpet,French Horn,Brass Section,Synth Brass 1,Synth Brass 2,\
    Soprano Sax,Alto Sax,Tenor Sax,Baritone Sax,Oboe,English Horn,Bassoon,Clarinet,\
    Piccolo,Flute,Recorder,Pan Flute,Blown Bottle,Shakuhachi,Whistle,Ocarina,\
    Square Lead,Saw Lead,Calliope Lead,Chiff Lead,Charang Lead,Voice Lead,Fifths Lead,Bass + Lead,\
    New Age Pad,Warm Pad,Polysynth Pad,Choir Pad,Bowed Pad,Metallic Pad,Halo Pad,Sweep Pad,\
    Rain,Soundtrack,Crystal,Atmosphere,Brightness,Goblins,Echoes,Sci-fi,\
    Sitar,Banjo,Shamisen,Koto,Kalimba,Bagpipe,Fiddle,Shanai,\
    Tinkle Bell,Agogo,Steel Drums,Woodblock,Taiko,Melodic Tom,Synth Drum,Reverse Cymbal,\
    Fret Noise,Breath Noise,Seashore,Bird Tweet,Telephone,Helicopter,Applause,Gunshot
    """.split(separator: ",").map(String.init)

    public static let kits = [(0, "Standard"), (8, "Room"), (16, "Power"), (24, "Electronic"), (25, "Analog"), (32, "Jazz"), (40, "Brush"), (48, "Orchestra")]

    public static let drums: [Int: String] = [
        35: "Kick 2", 36: "Kick 1", 37: "Side Stick", 38: "Snare 1", 39: "Clap", 40: "Snare 2", 41: "Low Tom 2",
        42: "Closed Hat", 43: "Low Tom 1", 44: "Pedal Hat", 45: "Mid Tom 2", 46: "Open Hat", 47: "Mid Tom 1",
        48: "High Tom 2", 49: "Crash 1", 50: "High Tom 1", 51: "Ride 1", 52: "China", 53: "Ride Bell", 54: "Tambourine",
        55: "Splash", 56: "Cowbell", 57: "Crash 2", 58: "Vibraslap", 59: "Ride 2", 60: "High Bongo", 61: "Low Bongo",
        62: "Mute Conga", 63: "High Conga", 64: "Low Conga", 65: "High Timbale", 66: "Low Timbale", 67: "High Agogo",
        68: "Low Agogo", 69: "Cabasa", 70: "Maracas", 75: "Claves", 76: "High Block", 77: "Low Block", 80: "Mute Tri", 81: "Open Tri",
    ]
}
