import AVFoundation
import Foundation
import os

/// Plays one recording at its own pitch, at once. Not for multisamples; `SamplePlayer` does those.
@MainActor public final class Auditioner: ObservableObject {
    /// The `id` of the zone that is heard, until it ends or is stopped.
    @Published public private(set) var playing: UUID?
    let output: AuditionOutput
    private var number = 0, asked = Date(), timer: Timer?

    /// `silent` never touches the sound device: for screenshots and tests. After `rest` seconds without sound the device is let go.
    public init(silent: Bool = false, rest: Double = 10) { output = AuditionOutput(silent: silent, rest: rest) }

    /// Fades out whatever is playing over 5 ms and starts this one.
    public func play(_ z: Zone, from frame: Int = 0, looping: Bool = false, failed: @escaping (Error) -> Void = { _ in }) {
        guard z.frames > 0 else { return stop() }
        number += 1
        let mine = number
        playing = z.id; asked = Date()
        func fail(_ e: Error) { guard mine == number else { return }; stop(); failed(e) }
        output.play(z, from: (0..<z.frames).contains(frame) ? frame : 0, looping: looping, number: mine) { e in Task { @MainActor in fail(e) } }
        timer?.invalidate()
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.number == mine, self.playing != nil else { return }
                switch self.output.progress(mine) {
                case .waiting:
                    // A sound device can hang for ever, and nothing would say why it stays quiet.
                    if Date().timeIntervalSince(self.asked) > 5 { fail(FormatError("The sound device isn't responding. Pick another output in System Settings > Sound.")) }
                case .running: break
                case .done: self.ended()
                }
            }
        }
        // Also while a menu is open or a slider is held.
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    public func stop() { number += 1; output.stop(number); ended() }
    /// Turns the loop on or off without starting again.
    public func setLooping(_ on: Bool) { output.setLooping(on) }
    /// Seconds into the recording, for the playhead.
    public var position: Double? { playing == nil ? nil : output.position(number) }

    private func ended() { timer?.invalidate(); timer = nil; if playing != nil { playing = nil }; output.restSoon(number) }
}

/// The engine behind `Auditioner`. Each voice hands its audio straight to the mixer, so a start copies nothing, a fade is
/// exact to the frame and a loop has no gap. Player nodes can do none of these.
final class AuditionOutput: @unchecked Sendable {
    enum Progress { case waiting, running, done }
    private let queue = DispatchQueue(label: "bench.auditioner", qos: .userInteractive)
    let engine = AVAudioEngine()
    /// One sounds and one fades. The third is there for whoever clicks faster than a fade.
    private let voices = (0..<3).map { _ in AuditionVoice() }
    private let lock = NSLock()
    private var latest = 0, watcher: NSObjectProtocol?, connected = false
    private let silent: Bool, rest: Double

    init(silent: Bool, rest: Double) {
        self.silent = silent; self.rest = rest
        guard !silent else { return }
        // The engine stops by itself when the sound device changes.
        watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.queue.async {
                guard let self, self.connected else { return }
                self.engine.connect(self.engine.mainMixerNode, to: self.engine.outputNode, format: nil)
                if self.voices.contains(where: \.isSounding) { try? self.engine.start() }
            }
        }
    }
    deinit { if let watcher { NotificationCenter.default.removeObserver(watcher) }; if connected { engine.stop() } }

    private func isLatest(_ n: Int) -> Bool { lock.withLock { latest == n } }

    func play(_ z: Zone, from frame: Int, looping: Bool, number: Int, failed: @escaping @Sendable (Error) -> Void) {
        lock.withLock { latest = number }
        queue.async { [self] in
            // Someone has already gone on to another recording.
            guard isLatest(number) else { return }
            do {
                try start()
                guard isLatest(number) else { return }
                for v in voices { v.fade() }
                let v = voices.first { !$0.isSounding } ?? voices.min { $0.level < $1.level }!
                if v.rate != z.sampleRate {
                    guard let f = AVAudioFormat(standardFormatWithSampleRate: Double(z.sampleRate), channels: 2) else { throw FormatError("“\(z.name)” has an unusable sample rate.") }
                    v.stop()
                    engine.connect(v.node, to: engine.mainMixerNode, format: f)
                    v.rate = z.sampleRate
                }
                v.start(z, from: frame, looping: looping, number: number)
            } catch { failed(error) }
        }
    }
    private func start() throws {
        if !connected {
            for v in voices { engine.attach(v.node) }
            if silent {
                engine.stop()
                try engine.enableManualRenderingMode(.offline, format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!, maximumFrameCount: 512)
            }
            for v in voices { engine.connect(v.node, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)) }
            connected = true
        }
        if !engine.isRunning { try engine.start() }
    }
    func stop(_ number: Int) {
        lock.withLock { latest = number }
        queue.async { [self] in for v in voices { v.fade() } }
    }
    /// A running engine costs power and can keep the Mac awake. The next `play` starts it again.
    func restSoon(_ number: Int) {
        queue.asyncAfter(deadline: .now() + rest) { [weak self] in
            guard let self, self.isLatest(number), self.engine.isRunning else { return }
            for v in self.voices { v.stop() }
            self.engine.pause()
        }
    }
    func setLooping(_ on: Bool) { let n = lock.withLock { latest }; queue.async { [self] in for v in voices { v.setLooping(on, number: n) } } }

    func progress(_ number: Int) -> Progress { voices.lazy.compactMap { $0.progress(number) }.first ?? .waiting }
    func position(_ number: Int) -> Double? { voices.lazy.compactMap { $0.position(number) }.first }

    /// What would have been heard. Only for a silent output.
    func render(_ frames: Int) throws -> [[Float]] {
        try queue.sync {
            try start()
            var out: [[Float]] = [[], []]
            let b = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount)!
            while out[0].count < frames {
                guard try engine.renderOffline(AVAudioFrameCount(min(frames - out[0].count, 512)), to: b) == .success else { throw FormatError("Nothing was rendered.") }
                for c in 0..<2 { out[c] += UnsafeBufferPointer(start: b.floatChannelData![c], count: Int(b.frameLength)) }
            }
            return out
        }
    }
}

/// One recording being heard. The lock is held for a few instructions at a time, and `os_unfair_lock` lends the holder the
/// priority of the audio thread that waits for it.
private final class AuditionVoice: @unchecked Sendable {
    private struct State {
        var left: [Float] = [], right: [Float] = [], rate = 44100.0
        var frame = 0, loop: SampleLoop?, looping = false
        var gain: Float = 1, step: Float = 0, on = false, number = 0
    }
    private let lock = OSAllocatedUnfairLock(uncheckedState: State())
    private(set) var node: AVAudioSourceNode!
    /// Of the connection to the mixer. Used on the output's queue only.
    var rate = 44100

    init() {
        node = AVAudioSourceNode { [lock] silence, _, count, list in
            let out = UnsafeMutableAudioBufferListPointer(list), n = Int(count)
            let l = out[0].mData!.assumingMemoryBound(to: Float.self), r = out[out.count > 1 ? 1 : 0].mData!.assumingMemoryBound(to: Float.self)
            let heard = lock.withLockUnchecked { Self.fill(&$0, l, r, n) }
            if !heard { silence.pointee = true }
            return noErr
        }
    }
    private static func fill(_ s: inout State, _ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, _ n: Int) -> Bool {
        guard s.on else { l.update(repeating: 0, count: n); r.update(repeating: 0, count: n); return false }
        var i = 0
        let frames = s.left.count
        s.left.withUnsafeBufferPointer { a in s.right.withUnsafeBufferPointer { b in
            while i < n {
                if s.looping, let loop = s.loop, s.frame == loop.end { s.frame = loop.start }
                if s.frame >= frames || s.gain <= 0 && s.step < 0 { s.on = false; break }
                // Wrong decoder numbers can give far more than full scale.
                l[i] = min(max(a[s.frame], -1), 1) * s.gain; r[i] = min(max(b[s.frame], -1), 1) * s.gain
                if s.step != 0 { s.gain = min(max(s.gain + s.step, 0), 1); if s.gain == 1 { s.step = 0 } }
                s.frame += 1; i += 1
            }
        } }
        while i < n { l[i] = 0; r[i] = 0; i += 1 }
        return true
    }

    func start(_ z: Zone, from frame: Int, looping: Bool, number: Int) {
        var s = State(left: z.channels[0], right: z.isStereo ? z.channels[1] : z.channels[0], rate: Double(z.sampleRate), frame: frame, loop: z.validLoop, looping: looping, on: true, number: number)
        // In the middle of a recording the wave does not start at zero.
        if frame > 0 { s.gain = 0; s.step = Float(1 / (0.005 * s.rate)) }
        replace(s)
    }
    func fade() { lock.withLockUnchecked { if $0.on { $0.step = -Float(1 / (0.005 * $0.rate)) } } }
    func stop() { replace(State()) }
    func setLooping(_ on: Bool, number: Int) { lock.withLockUnchecked { if $0.number == number { $0.looping = on } } }
    /// The old audio is freed here, never on the audio thread.
    private func replace(_ s: State) { let old = lock.withLockUnchecked { x -> State in let o = x; x = s; return o }; _ = old }

    var isSounding: Bool { lock.withLockUnchecked { $0.on } }
    var level: Float { lock.withLockUnchecked { $0.gain } }
    func progress(_ n: Int) -> AuditionOutput.Progress? { lock.withLockUnchecked { $0.number == n ? $0.on ? .running : .done : nil } }
    func position(_ n: Int) -> Double? { lock.withLockUnchecked { $0.number == n && $0.on ? Double($0.frame) / $0.rate : nil } }
}
