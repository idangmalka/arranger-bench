@testable import BenchCore
import XCTest

final class RealSetSoundsTests: XCTestCase {
    /// SOUND_SET=/path/to/some.SET prints how far its sounds can be played, whether the numbers of an oscillator bring it to pitch,
    /// and how many tracks of its styles would play if all its banks were there. Does nothing otherwise.
    func testRealSounds() async throws {
        guard let path = ProcessInfo.processInfo.environment["SOUND_SET"] else { throw XCTSkip("needs SOUND_SET") }
        let folder = KorgFolder.scan([URL(fileURLWithPath: path)]), set = try XCTUnwrap(SetSounds(folder)), t = Date(), parts = try await set.parts()
        print("REAL read in \(-t.timeIntervalSinceNow) s, \(parts.library.count) recordings, \(parts.map.multisamples.count) multisamples, \(parts.index.sounds.count) sounds")
        var some = 0, none = 0, kits = 0, kitKeys = 0, padKeys = 0, slowest = 0.0, bytes = 0, plain = 0, right = 0
        for s in parts.index.sounds.values {
            let t = Date(), x = try await set.instrument(s, Set(s.isKit ? 36...60 : 48...72), parts)
            slowest = max(slowest, -t.timeIntervalSinceNow); bytes = max(bytes, x?.bank.count ?? 0)
            if s.isKit { kits += 1; padKeys += s.pads.count; kitKeys += x?.keys.count ?? 0; continue }
            if x == nil { none += 1 } else { some += 1 }
            for v in s.voices where v.trigger == 0 && v.delay <= 40 {
                let move = 12 * v.octave + v.transpose
                guard let id = v.high.id, let m = parts.multis[id].map({ parts.map.multisamples[$0] }), let z = m.zones.first(where: { $0.high >= 60 }), let i = z.sample, let f = parts.found[i] else { continue }
                let e = parts.entries[f], c = parts.map.samples[i].coefficients, a = try await set.store.zone(e.s, in: parts.library.banks[e.ref.bank], coefficients: c.map { ($0.c0, $0.c1) })
                guard let d = PitchDetector.detect(a.forAnalysis, sampleRate: a.sampleRate), !d.isUncertain else { continue }
                // How many semitones a key is off, without and with the oscillator's own numbers.
                let off = 69 + 12 * log2(d.frequency / 440) - Double(z.root) + Double(z.tune ?? 0) / 100
                if move == 0 { plain += 1; if abs(off) < 0.5 { right += 1 } } else { print("REAL moved by \(v.octave) octaves, \(v.transpose) semitones, \(v.tune) cents:", String(format: "%.2f -> %.2f", off, off + Double(move) + Double(v.tune) / 100)) }
            }
        }
        print("REAL \(some) sounds play, \(none) do not; \(kits) kits, \(kitKeys) of \(padKeys) keys; slowest \(slowest) s, largest \(bytes >> 20) MB; \(right) of \(plain) unmoved ones in tune")
        var all = parts, tracks = 0, user = 0, whole = 0, partly = 0
        all.found = all.found.map { $0 ?? 0 }
        for u in folder.styles { for var s in try KorgSet.readStyles(Data(contentsOf: u)).map(\.style) {
            s.nameSounds(from: parts.index)
            for t in s.parts.values.flatMap(\.tracks) where !t.notes.isEmpty {
                tracks += 1
                guard let a = SetSounds.address(t), let x = parts.index.sounds[a], x.isComplete else { continue }
                let (hits, lost) = SetSounds.hits(x, all), used = Set(t.notes.filter(t.isHeard).map(\.key)), there = Set(hits.flatMap { $0.keys }).subtracting(lost)
                user += 1; if used.isSubset(of: there) { whole += 1 } else if x.isKit, !used.isDisjoint(with: there) { partly += 1 }
            }
        } }
        print("REAL styles: \(tracks) tracks, \(user) with user sounds; with every bank at hand \(whole) could play wholly and \(partly) kits in part")
    }
}
