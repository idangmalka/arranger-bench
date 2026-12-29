@testable import ArrangerBench
@testable import BenchCore
import XCTest

/// Samples of the person's own on the tracks of a style, and My Sounds, where they stay.
@MainActor final class OwnSoundTests: XCTestCase {
    private var dir: URL!
    private let v1 = PartID(.variation, 1), v2 = PartID(.variation, 2)
    override func setUp() async throws { dir = FileManager.default.temporaryDirectory.appendingPathComponent("ownapp-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    /// As after a start of the app: with the same My Sounds as the others here, and its list read.
    private func app() async -> AppModel {
        let m = AppModel(); m.shelf = SoundShelf(folder: dir.appendingPathComponent("My Sounds")); m.ask = { q in XCTFail("asked: \(q.title)"); return 1 }
        m.loadShelf(); await settled { m.own.isListed }
        return m
    }
    private func file(_ name: String, seed: Double = 0.05) throws -> URL {
        let u = dir.appendingPathComponent(name); var z = smallZone(name); z.channels = [(0..<8000).map { Float(sin(Double($0) * seed)) * 0.4 }]
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try AudioFiles.wav(z).write(to: u); return u
    }
    private func idle(_ m: AppModel) async { repeat { try? await Task.sleep(for: .milliseconds(60)) } while m.busy; try? await Task.sleep(for: .milliseconds(60)) }
    private func own(_ m: AppModel, _ t: StyleTrack, _ p: PartID? = nil) -> OwnSound? { m.style.parts[p ?? v1]?.tracks[t.rawValue].own }
    private func sampled(_ m: AppModel, _ name: String = "Lute") { m.editSamples("t") { $0.name = name; $0.zones = [smallZone("a")] } }

    func testImportedSamplesAreThereAtTheNextStart() async throws {
        let m = await app(); m.workspace = .styles
        m.pickSamples = { [unowned self] in try? [file("Drums/Kick.wav"), file("Drums/Snare.wav", seed: 0.09)] }
        m.importSounds(for: .drum); await idle(m)
        let o = try XCTUnwrap(own(m, .drum)); XCTAssertTrue(o.isKit); XCTAssertEqual(m.workspace, .styles); XCTAssertEqual(m.banks.count, 1)
        XCTAssertEqual(m.current.zones.map(\.low).sorted(), [36, 38], "named drums go to their General MIDI keys")
        XCTAssertNotNil(own(m, .drum, v2), "also where the track has no notes yet")
        await settled { !m.ownTracks.isEmpty }
        m.undo(); XCTAssertNil(own(m, .drum)); XCTAssertFalse(m.hasSamples, "one step takes back both"); XCTAssertEqual(m.workspace, .styles)
        m.redo(); XCTAssertEqual(own(m, .drum), o); XCTAssertTrue(m.hasSamples)
        m.finish()

        let n = await app(); XCTAssertEqual(n.own.entries.map(\.id), [o.id]); XCTAssertFalse(n.hasSamples)
        n.workspace = .styles; n.useSound(o.id, on: .perc); await idle(n)
        XCTAssertEqual(own(n, .perc)?.id, o.id); XCTAssertEqual(n.sounds[o.id]?.zones.count, 2); XCTAssertFalse(n.hasSamples, "it need not be open in Samples"); XCTAssertEqual(n.track, .perc)
        XCTAssertEqual(n.drumName(36), "Kick")
        n.openSound(o.id); await idle(n); XCTAssertEqual(n.current.soundID, o.id); XCTAssertTrue(n.sounds.isEmpty, "the open one is the one that plays"); XCTAssertEqual(n.workspace, .samples)
    }
    func testFromSamplesToATrackAndBack() async throws {
        let m = await app(); sampled(m)
        m.useCurrentSound(on: .acc2)
        XCTAssertEqual(m.workspace, .styles); XCTAssertEqual(m.track, .acc2); XCTAssertEqual(own(m, .acc2)?.name, "Lute")
        m.editSamples("Rename") { $0.name = "Oud" }; XCTAssertEqual(own(m, .acc2)?.name, "Oud"); XCTAssertEqual(m.style.soundLabel(.acc2, m.cv!.tracks[StyleTrack.acc2.rawValue], on: .pa5x).title, "Oud")
        // Deleting it from Samples takes nothing from the style, and undo brings it back.
        let id = m.current.soundID!; m.removeMultisample(); XCTAssertEqual(m.sounds[id]?.zones.count, 1); XCTAssertNotNil(m.sound(id))
        m.undo(); XCTAssertTrue(m.sounds.isEmpty); m.redo(); XCTAssertNotNil(m.sounds[id])
        m.stopUsingSound(on: .acc2); XCTAssertNil(own(m, .acc2)); XCTAssertTrue(m.sounds.isEmpty)
    }
    func testAnEditIsHeardAndKept() async throws {
        let m = await app(); sampled(m); m.useCurrentSound(on: .bass); await settled { !m.ownTracks.isEmpty }
        let first = m.ownTracks[StyleTrack.bass.rawValue], v = m.current.soundVersion
        m.editSamples("Louder") { $0.zones[0].gain(db: 1) }; XCTAssertNotEqual(m.current.soundVersion, v); XCTAssertEqual(m.ownTracks[StyleTrack.bass.rawValue], first, "the old one goes on until the new one is ready")
        await settled { m.ownTracks[StyleTrack.bass.rawValue] != first && !m.ownTracks.isEmpty }
        m.finish(); let kept = try m.shelf!.read(m.current.soundID!).sound; XCTAssertEqual(kept.zones[0].channels, m.current.zones[0].channels)
        // Undo takes My Sounds back as well.
        let n = await app(); n.openSound(m.current.soundID!); await idle(n); n.editSamples("t") { $0.name = "X" }; n.writeShelf(); await settled { n.own.entries.first?.name == "X" && n.own.pending.isEmpty }
        n.undo(); XCTAssertEqual(n.own.pending.count, 1); n.finish(); XCTAssertEqual(try n.shelf!.read(n.current.soundID!).sound.name, "Lute")
    }
    func testACopyAndAnEmptiedOneAreNoLongerTheSameSound() async {
        let m = await app(); sampled(m); let id = m.current.soundID!; m.useCurrentSound(on: .bass)
        m.addMultisample(copy: true); XCTAssertNotNil(m.current.soundID); XCTAssertNotEqual(m.current.soundID, id); XCTAssertEqual(own(m, .bass)?.id, id)
        m.showMultisample(0); m.remove(Set(m.current.zones.map(\.id))); XCTAssertNil(m.current.soundID); XCTAssertNotNil(m.sounds[id], "the style goes on with what it had")
    }
    func testNewFilesDoNotChangeASoundInUse() async throws {
        let m = await app(); sampled(m); let id = m.current.soundID!; m.useCurrentSound(on: .bass); m.workspace = .samples
        m.open([try file("More.wav", seed: 0.09)]); await idle(m)
        XCTAssertEqual(m.banks.count, 2); XCTAssertEqual(m.sound(id)?.zones.count, 1); XCTAssertEqual(m.current.name, "More")
        let a = try XCTUnwrap(m.notice?.action); XCTAssertEqual(a.title, "Add to “Lute”"); a.run()
        XCTAssertEqual(m.banks.count, 1); XCTAssertEqual(m.sound(id)?.zones.count, 2); XCTAssertEqual(m.current.soundID, id)
    }
    func testTwoProjectsThatChangeOneSoundPartWays() async throws {
        let a = await app(); sampled(a); a.finish(); let id = a.current.soundID!
        let b = await app(); b.workspace = .styles; b.useSound(id, on: .bass); await idle(b); b.openSound(id); await idle(b)
        let c = await app(); c.openSound(id); await idle(c); c.editSamples("t") { $0.name = "Changed" }; c.finish()
        b.loadShelf(); await settled { b.own.entries.first?.name == "Changed" }
        b.editSamples("t") { $0.name = "Mine" }
        XCTAssertNotEqual(b.current.soundID, id); XCTAssertEqual(own(b, .bass)?.id, b.current.soundID, "the track goes with it"); b.finish()
        XCTAssertEqual(b.shelf!.list().entries.map(\.name), ["Changed", "Mine"])
        // Taking the changed one leaves the older one where it is still used.
        let d = await app(); d.replaceForTest(style: b.style, sounds: b.banks.filter { $0.soundID != nil }); XCTAssertNotNil(d.sound(b.current.soundID!))
    }
    func testANewerVersionLeavesOtherTracksAlone() async throws {
        let a = await app(); sampled(a); a.useCurrentSound(on: .bass); a.finish(); let id = a.current.soundID!, project = Project(banks: [Multisample(name: "x")], style: a.style, model: .pa5x, sounds: [a.current])
        let c = await app(); c.openSound(id); await idle(c); c.editSamples("t") { $0.name = "New" }; c.finish()
        let d = await app(); d.replaceForTest(style: project.style, sounds: project.sounds!)
        d.useSound(id, on: .acc1); await idle(d)
        XCTAssertEqual(own(d, .acc1)?.name, "New"); XCTAssertEqual(own(d, .bass)?.name, "Lute"); XCTAssertNotEqual(own(d, .bass)?.id, id); XCTAssertEqual(d.sounds.count, 2)
    }
    func testDeletingFromMySoundsAsksAndLeavesTheStyle() async throws {
        let m = await app(); sampled(m); m.useCurrentSound(on: .bass); m.writeShelf(); await settled { m.own.entries.count == 1 }
        var asked = ""; m.ask = { asked = $0.text; return 1 }; m.forgetSound(m.own.entries[0]); XCTAssertTrue(asked.contains("Bass")); XCTAssertEqual(m.own.entries.count, 1)
        // The Trash is the person's own, so the file is taken away here instead.
        try FileManager.default.removeItem(at: m.shelf!.folder.appendingPathComponent("\(m.current.soundID!.uuidString).abench"))
        m.editSamples("t") { $0.name = "Again" }; m.writeShelf(); await settled { m.own.entries.isEmpty && !m.own.writing }
        XCTAssertEqual(m.shelf!.list().entries, [], "a deleted sound does not come back by itself"); XCTAssertNotNil(own(m, .bass))
        m.keepInMySounds(); m.finish(); XCTAssertEqual(m.shelf!.list().entries.map(\.name), ["Again"])
    }
    func testOldProjectsFillNothingUnasked() async {
        let m = await app(); m.replaceForTest(style: .template(), sounds: [], banks: [Multisample(name: "Old", zones: [smallZone("a")])])
        XCTAssertNil(m.current.soundID); XCTAssertEqual(m.soundChoices.map(\.name), ["Old"])
        m.editSamples("t") { $0.zones[0].tune = 5 }; XCTAssertNotNil(m.current.soundID); XCTAssertTrue(m.own.pending.isEmpty)
        m.replaceForTest(style: .template(), sounds: [], banks: [Multisample(name: "Old", zones: [smallZone("a")])])
        m.useSound(m.soundChoices[0].id, on: .bass); XCTAssertEqual(own(m, .bass)?.id, m.current.soundID); XCTAssertNotNil(m.current.soundID)
    }
    private func kept(_ m: AppModel) async { m.writeShelf(); await settled { m.own.pending.isEmpty && !m.own.writing } }
    func testAnOlderProjectNeverOverwritesWhatAnotherMade() async throws {
        let m = await app(); sampled(m); await kept(m); let old = m.current, id = old.soundID!
        m.editSamples("t") { $0.name = "Newer" }; await kept(m)
        m.replaceForTest(style: .template(), sounds: [], banks: [old]); m.editSamples("t") { $0.name = "Older, changed" }
        XCTAssertNotEqual(m.current.soundID, id); await kept(m); XCTAssertEqual(try m.shelf!.read(id).sound.name, "Newer")
        // Also while the newer one still waits to be written.
        let n = m.current; m.editSamples("t") { $0.name = "Waiting" }; m.replaceForTest(style: .template(), sounds: [], banks: [n]); m.editSamples("t") { $0.name = "Third" }; m.finish()
        XCTAssertEqual(try m.shelf!.read(n.soundID!).sound.name, "Waiting"); XCTAssertEqual(m.shelf!.list().entries.count, 3)
    }
    func testADamagedProjectLeavesTheWholeSoundAlone() async throws {
        let m = await app(); m.editSamples("t") { $0.name = "Lute"; $0.zones = [smallZone("a"), smallZone("b", level: 0.2)] }; await kept(m); let id = m.current.soundID!
        let u = dir.appendingPathComponent("p.abench"); try Project(banks: m.banks, style: .template(), model: .pa5x).save(to: u)
        let audio = try FileManager.default.contentsOfDirectory(at: u.appendingPathComponent("Audio"), includingPropertiesForKeys: nil); try FileManager.default.removeItem(at: audio[0])
        m.ask = { _ in 2 }; m.open([u]); await idle(m); XCTAssertEqual(m.current.zones.count, 1); m.editSamples("t") { $0.name = "Half" }; m.finish()
        XCTAssertEqual(try m.shelf!.read(id).sound.zones.count, 2); XCTAssertEqual(m.shelf!.list().entries.count, 2)
    }
    func testAnotherCopysVersionStaysWhenThisOneQuits() async throws {
        let a = await app(); sampled(a); await kept(a); let id = a.current.soundID!
        let b = await app(); b.openSound(id); await idle(b); b.editSamples("t") { $0.name = "B" }; b.finish()
        a.editSamples("t") { $0.name = "A" }; a.writeShelf(); a.editSamples("t") { $0.name = "A2" }; a.finish()
        XCTAssertEqual(try a.shelf!.read(id).sound.name, "B"); XCTAssertEqual(a.shelf!.list().entries.map(\.name), ["A2", "B"], "and neither is lost")
        let c = await app(); c.openSound(id); await idle(c); let d = await app(); d.openSound(id); await idle(d); d.editSamples("t") { $0.name = "D" }; await kept(d)
        c.editSamples("t") { $0.name = "C" }; c.writeShelf(); c.editSamples("t") { $0.name = "C2" }; await settled { !c.own.writing }; await kept(c)
        XCTAssertEqual(try c.shelf!.read(id).sound.name, "D"); XCTAssertEqual(c.shelf!.list().entries.map(\.name), ["A2", "C2", "D"]); XCTAssertNotEqual(c.current.soundID, id)
        c.editSamples("t") { $0.name = "C3" }; await kept(c); XCTAssertEqual(c.shelf!.list().entries.map(\.name), ["A2", "C3", "D"])
    }
    func testTakingTheNewerVersionIsAnEdit() async throws {
        let m = await app(); sampled(m); await kept(m); let old = m.current, id = old.soundID!
        m.editSamples("t") { $0.zones[0].tune = 9 }; await kept(m)
        var s = Style.template(); for p in s.parts.keys { s.parts[p]!.tracks[StyleTrack.bass.rawValue].own = old.own }
        m.replaceForTest(style: s, sounds: [old]); XCTAssertFalse(m.isDirty)
        m.useSound(id, on: .bass); await idle(m); XCTAssertTrue(m.isDirty); XCTAssertEqual(m.sound(id)?.zones[0].tune, 9); m.undo(); XCTAssertEqual(m.sound(id)?.zones[0].tune, 0)
        // The older one was only looked at beside the newer, so a change to it is a sound of its own.
        m.openSound(id, ofStyle: true); m.editSamples("t") { $0.name = "Old line" }; await kept(m); XCTAssertEqual(try m.shelf!.read(id).sound.zones[0].tune, 9); XCTAssertEqual(m.shelf!.list().entries.count, 2)
    }
    func testAFailedWriteIsTriedAgain() async throws {
        let m = await app(); let good = m.shelf!; try Data().write(to: dir.appendingPathComponent("blocked")); m.shelf = SoundShelf(folder: dir.appendingPathComponent("blocked/My Sounds"))
        sampled(m); m.writeShelf(); await settled { !m.own.writing }; XCTAssertEqual(m.notice?.title, "“Lute” is not in My Sounds yet"); XCTAssertFalse(m.isKept)
        m.shelf = good; m.editSamples("t") { $0.name = "Oud" }; await kept(m); XCTAssertEqual(good.list().entries.map(\.name), ["Oud"])
    }
    func testUndoTakesBackASoundThatCameWithAProject() async throws {
        let m = await app(); sampled(m); await kept(m); let b = m.banks; m.replaceForTest(style: .template(), sounds: [], banks: b)
        m.editSamples("t") { $0.name = "X" }; m.editSamples("t") { $0.name = "Y" }; XCTAssertEqual(m.current.soundID, b[0].soundID); await kept(m)
        m.undo(); m.undo(); await kept(m); XCTAssertEqual(m.shelf!.list().entries.map(\.name), ["Lute"])
    }
    func testAKitOnAGuitarTrackSaysSo() async {
        let m = await app(); m.editSamples("t") { $0.name = "Kit"; $0.zones = [smallZone("Kick"), smallZone("Snare")]; $0.mapDrums() }
        m.editStyle("t") { s in for p in s.parts.keys { s.parts[p]!.tracks[StyleTrack.acc1.rawValue].isGuitar = true } }
        m.useCurrentSound(on: .acc1); XCTAssertNil(own(m, .acc1)); XCTAssertEqual(m.notice?.title, "Acc 1 keeps its guitar here")
    }
    /// Both have Lute open, and `b` has changed it since.
    private func clash() async throws -> (a: AppModel, id: UUID, first: Multisample) {
        let a = await app(); sampled(a); a.useCurrentSound(on: .bass); await kept(a); let id = a.current.soundID!
        let b = await app(); b.openSound(id); await idle(b); b.editSamples("t") { $0.name = "Theirs" }; await kept(b)
        return (a, id, a.current)
    }
    func testAConflictFoundInAnotherProjectKeepsTheEdit() async throws {
        let (m, id, first) = try await clash()
        m.editSamples("t") { $0.name = "Mine" }; m.replaceForTest(style: .template(), sounds: [], banks: [first])
        m.writeShelf(); await settled { !m.own.writing }; await kept(m)
        XCTAssertEqual(m.shelf!.list().entries.map(\.name), ["Mine", "Theirs"]); XCTAssertEqual(m.current.soundID, id, "the open project was never part of this"); XCTAssertFalse(m.isDirty)
    }
    func testUndoAndSavingAfterAConflict() async throws {
        let (m, id, _) = try await clash()
        m.editSamples("t") { $0.name = "V2" }; m.editSamples("u") { $0.name = "V3" }; m.undo()
        let u = dir.appendingPathComponent("saved.abench"); m.pickSaveURL = { u }; m.save(); await idle(m); XCTAssertFalse(m.isDirty)
        m.writeShelf(); await settled { !m.own.writing }; await kept(m)
        let new = m.current.soundID!; XCTAssertNotEqual(new, id); XCTAssertEqual(own(m, .bass), m.current.own); XCTAssertTrue(m.isDirty, "the file on the disk still names the other one")
        func names() -> [String] { m.shelf!.list().entries.map(\.name) }
        XCTAssertEqual(names(), ["Theirs", "V2"])
        m.redo(); XCTAssertEqual(m.current.soundID, new); XCTAssertEqual(own(m, .bass)?.name, "V3"); await kept(m); XCTAssertEqual(names(), ["Theirs", "V3"])
        m.undo(); m.undo(); XCTAssertEqual(m.current.name, "Lute"); XCTAssertEqual(own(m, .bass)?.id, new); XCTAssertTrue(m.isDirty); await kept(m); XCTAssertEqual(names(), ["Lute", "Theirs"])
        m.editSamples("t") { $0.name = "V4" }; await kept(m); XCTAssertEqual(names(), ["Theirs", "V4"], "and no third one")
    }
    func testEditingTheNewestJustReadMakesNoSecondSound() async throws {
        let a = await app(); sampled(a); await kept(a); let id = a.current.soundID!
        let c = await app(), b = await app(); b.openSound(id); await idle(b); b.editSamples("t") { $0.name = "Theirs" }; await kept(b)
        c.openSound(id); await idle(c); c.editSamples("t") { $0.name = "Next" }; await kept(c)
        XCTAssertEqual(c.current.soundID, id); XCTAssertEqual(c.shelf!.list().entries.map(\.name), ["Next"])
    }
    func testGoingToAnotherSectionAndQuicklyBackKeepsTheKeys() async {
        let m = await app(), t = StyleTrack.acc1.rawValue
        m.editSamples("t") { $0.name = "Big"; $0.zones = (0..<100).flatMap { i in (0..<3).map { v in var z = smallZone("p", frames: 200); z.low = 20 + i; z.high = 20 + i; z.root = 20 + i; z.velLow = v * 42 + 1; z.velHigh = v * 42 + 42; return z } } }
        m.editStyle("t") { s in s.parts[self.v1]!.tracks[t].notes = [StyleNote(tick: 0, length: 100, key: 20, velocity: 90)]; s.parts[self.v2]!.tracks[t].notes = [StyleNote(tick: 0, length: 100, key: 119, velocity: 90)] }
        m.select(v1); m.useCurrentSound(on: .acc1); m.editStyle("t") { s in s.parts[self.v2]!.tracks[t].own = s.parts[self.v1]!.tracks[t].own }
        await settled { m.ownTracks[t]?.missing.contains(20) == false }; let ready = m.ownTracks
        m.select(v2); m.select(v1); try? await Task.sleep(for: .milliseconds(800)); XCTAssertEqual(m.ownTracks, ready)
    }
    func testARefusedKitIsNoEdit() async throws {
        let a = await app(); a.editSamples("t") { $0.name = "Kit"; $0.zones = [smallZone("Kick"), smallZone("Snare")]; $0.mapDrums() }; await kept(a)
        let m = await app(); var s = Style.template(); for p in s.parts.keys { s.parts[p]!.tracks[StyleTrack.acc1.rawValue].isGuitar = true }
        m.replaceForTest(style: s, sounds: []); m.useSound(a.current.soundID!, on: .acc1); await idle(m)
        XCTAssertFalse(m.canUndo); XCTAssertFalse(m.isDirty); XCTAssertTrue(m.sounds.isEmpty); XCTAssertEqual(m.notice?.title, "Acc 1 keeps its guitar here")
    }
    func testAQuickUndoKeepsPlayingTheOldOne() async throws {
        let m = await app(); sampled(m); m.useCurrentSound(on: .bass); await settled { !m.ownTracks.isEmpty }; let was = m.ownTracks
        m.editSamples("t") { $0.zones[0].gain(db: 1) }; m.undo(); try await Task.sleep(for: .milliseconds(600)); XCTAssertEqual(m.ownTracks, was)
    }
    func testASoundThatDoesNotFitSaysSoOnce() async {
        let m = await app(); m.editSamples("t") { $0.name = "Big"; $0.zones = (0..<100).map { i in (0..<3).map { v in var z = smallZone("p", frames: 200); z.low = 20 + i; z.high = 20 + i; z.root = 20 + i; z.velLow = v * 42 + 1; z.velHigh = v * 42 + 42; return z } }.flatMap { $0 } }
        m.useCurrentSound(on: .acc1); await settled { !m.ownTracks.isEmpty }
        XCTAssertEqual(m.notice?.title, "“Big” is too big to play on every key in Styles"); let x = m.ownTracks[StyleTrack.acc1.rawValue]!; XCTAssertFalse(x.missing.contains(60)); XCTAssertTrue(x.missing.contains(119))
        // A note on a key that was left out brings it in.
        m.editPart("t") { $0.tracks[StyleTrack.acc1.rawValue].notes = [StyleNote(tick: 0, length: 100, key: 119, velocity: 90)] }
        await settled { m.ownTracks[StyleTrack.acc1.rawValue]?.missing.contains(119) == false }
    }
    func testGoingToSamplesToExport() async {
        let m = await app(); sampled(m); m.useCurrentSound(on: .bass); m.removeMultisample(); m.workspace = .styles
        m.exportOwnSounds(); XCTAssertEqual(m.workspace, .samples); XCTAssertEqual(m.export, .samples); XCTAssertEqual(m.current.name, "Lute")
    }
}
private extension AppModel {
    /// As if a project had been opened.
    func replaceForTest(style s: Style, sounds l: [Multisample], banks b: [Multisample] = [Multisample(name: Multisample.unnamed)]) { replaceAll(Project(banks: b, style: s, model: .pa5x, sounds: l), url: nil) }
}
