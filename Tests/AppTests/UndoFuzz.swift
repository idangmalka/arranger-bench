@testable import ArrangerBench
@testable import BenchCore
import XCTest
@MainActor final class UndoFuzzTests: XCTestCase {
    func testUndoAndRedoWalkTheWholeHistory() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("undo-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("BENCH_SNAPSHOT", dir.path, 1); defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<40 {
            let m = AppModel(); var seen: [([Multisample], Style)] = [(m.banks, m.style)]
            for i in 0..<150 {
                switch Int.random(in: 0..<14) {
                case 0: m.editSamples("a") { _ = $0.add([smallZone("s\(i)", frames: 50)]) }
                case 1: m.addMultisample(copy: Bool.random())
                case 2: m.removeMultisample()
                case 3: m.drumMap()
                case 4: m.bank = Int.random(in: 0..<m.banks.count)
                case 5: m.select(PartID(.variation, Int.random(in: 1...4), Int.random(in: 1...6)))
                case 6: m.createPart()
                case 7: m.editPart("n") { $0.tracks[2].notes.append(StyleNote(tick: i, length: 5, key: 40, velocity: 80)) }
                case 8: if let z = m.current.zones.randomElement() { m.remove([z.id]) }
                case 9: m.editStyle("b") { s in _ = s.apply(BarJob.allCases.randomElement()!, 0..<1, to: [m.part]) }
                case 10: m.take(StyleCopy(StyleCopy.What.allCases.randomElement()!, from: m.part, to: PartID(.variation, Int.random(in: 1...4), Int.random(in: 1...6)), track: .bass), from: nil)
                case 11: m.editStyle("c") { $0.setChordTable((0..<24).map { _ in Int.random(in: 1...6) }, for: m.part) }
                case 12: m.editPart("e") { $0.tracks[2].add(.controller(11), value: i % 128, at: i, on: .bass) }
                default: m.editSamples("x") { $0.autoMap() }
                }
                if seen.last!.0 != m.banks || seen.last!.1 != m.style { seen.append((m.banks, m.style)) }
                XCTAssertTrue(m.banks.indices.contains(m.bank))
            }
            for s in seen.dropLast().reversed() { m.undo(); XCTAssertTrue(s.0 == m.banks && s.1 == m.style) }
            XCTAssertFalse(m.canUndo); XCTAssertFalse(m.isDirty)
            for s in seen.dropFirst() { m.redo(); XCTAssertTrue(s.0 == m.banks && s.1 == m.style) }
            XCTAssertFalse(m.canRedo)
        }
    }
    func testManyLongRecordingsStopAtThreeGigabytes() async throws {
        guard let f = ProcessInfo.processInfo.environment["BUG_LONG"] else { throw XCTSkip("needs BUG_LONG") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("long-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        setenv("BENCH_SNAPSHOT", dir.path, 1); defer { try? FileManager.default.removeItem(at: dir) }
        let songs = dir.appendingPathComponent("songs"); try FileManager.default.createDirectory(at: songs, withIntermediateDirectories: true)
        for i in 0..<10 { try FileManager.default.copyItem(atPath: f, toPath: songs.appendingPathComponent("\(i).flac").path) }
        let m = AppModel(); m.open([songs]); repeat { try await Task.sleep(for: .seconds(0.3)) } while m.busy
        print("OPENED", m.banks.flatMap(\.zones).count, m.notice?.lines ?? [])
        XCTAssertEqual(m.banks.flatMap(\.zones).count, 7)
    }
}
