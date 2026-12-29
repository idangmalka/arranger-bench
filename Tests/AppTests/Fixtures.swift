@testable import BenchCore
import XCTest

/// Waits for what is expected, because any fixed time is too short on a Mac that is busy enough.
@MainActor func settled(_ seconds: Double = 30, file: StaticString = #filePath, line: UInt = #line, _ ok: () -> Bool) async {
    let end = Date() + seconds
    while !ok() { guard Date() < end else { return XCTFail("still waiting", file: file, line: line) }; try? await Task.sleep(for: .milliseconds(10)) }
}
/// The same for tests that run the main loop themselves.
@MainActor func looped(_ seconds: Double = 30, file: StaticString = #filePath, line: UInt = #line, _ ok: () -> Bool) {
    let end = Date() + seconds
    while !ok() { guard Date() < end else { return XCTFail("still waiting", file: file, line: line) }; RunLoop.main.run(until: Date() + 0.02) }
}

/// Writes the two projects used by the live "file opened during the restore question" reproduction.
final class Fixtures: XCTestCase {
    func testMake() throws {
        guard let d = ProcessInfo.processInfo.environment["BUG_FIXTURES"] else { throw XCTSkip("needs BUG_FIXTURES") }
        for (f, n) in [("Recovery.abench", "Unsaved work"), ("other.abench", "Other")] {
            try Project(banks: [Multisample(name: n, zones: [smallZone("a")])], style: .template(), model: .pa5x).save(to: URL(fileURLWithPath: d).appendingPathComponent(f))
        }
    }
}
