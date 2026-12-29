@testable import ArrangerBench
@testable import BenchCore
import XCTest
final class MemoryBug: XCTestCase {
    func testAFolderOfLongRecordingsHasALimit() throws {
        guard let f = ProcessInfo.processInfo.environment["BUG_LONG"] else { throw XCTSkip("needs BUG_LONG") }
        let u = URL(fileURLWithPath: f)
        for n in [1, 2, 4, 8] {
            let r = parallelMap([URL](repeating: u, count: n)) { try? AudioFiles.read($0) }
            var i = task_vm_info_data_t(), c = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4)
            _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &c) } }
            print("MEM files=\(n) opened=\(r.compactMap { $0 }.count) footprint=\(i.phys_footprint >> 20) MB")
        }
    }
}
