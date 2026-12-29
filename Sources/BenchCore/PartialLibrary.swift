import Foundation

public extension BankIndex {
    /// Stands in for a bank that has not been read yet, or cannot be. It keeps the bank's place, so a `SampleRef` made early stays right.
    static func empty(_ url: URL) -> BankIndex { BankIndex(url: url, stamp: FileStamp(size: 0, modified: 0), samples: [], missing: []) }
}

public extension BankLibrary {
    /// A library of banks that are already indexed, in this order.
    static func holding(_ banks: [BankIndex], failures: [(url: URL, error: any Error)] = []) -> BankLibrary { BankLibrary(banks: banks, failures: failures) }
}
