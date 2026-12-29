@testable import BenchCore
import XCTest
/// Writes the two projects used by the live "file opened during the restore question" reproduction.
final class Fixtures: XCTestCase {
    func testMake() throws {
        guard let d = ProcessInfo.processInfo.environment["BUG_FIXTURES"] else { throw XCTSkip("needs BUG_FIXTURES") }
        for (f, n) in [("Recovery.abench", "Unsaved work"), ("other.abench", "Other")] {
            try Project(banks: [Multisample(name: n, zones: [smallZone("a")])], style: .template(), model: .pa5x).save(to: URL(fileURLWithPath: d).appendingPathComponent(f))
        }
    }
}
