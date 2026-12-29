import Foundation

/// What was read from a folder of banks last time, so that a slow stick is listed at once when it comes back.
///
/// Only a hint: `BankLibrary.index(_:known:)` still checks each file before it believes an entry.
/// Kept in the Caches folder, which macOS may empty at any time.
public enum BankIndexCache {
    private struct Saved: Codable { var version: Int; var banks: [BankIndex] }
    /// Goes up whenever `BankIndex` changes, so an old file is ignored.
    private static let version = 1

    /// Empty if nothing usable is there.
    public static func load(for folder: URL) -> [BankIndex] { load(for: folder, in: directory) }
    public static func save(_ banks: [BankIndex], for folder: URL) throws { try save(banks, for: folder, in: directory) }

    static func load(for folder: URL, in directory: URL?) -> [BankIndex] {
        guard let directory, let d = try? Data(contentsOf: file(folder, directory)),
              let s = try? PropertyListDecoder().decode(Saved.self, from: d), s.version == version else { return [] }
        // The stick may have been given another name on the desktop since, so only the part below the folder is stored.
        return s.banks.compactMap { b in
            var b = b, path = b.url.relativePath
            if path.hasPrefix("./") { path.removeFirst(2) }
            guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
            b.url = folder.appendingPathComponent(path)
            return b
        }
    }
    static func save(_ banks: [BankIndex], for folder: URL, in directory: URL?) throws {
        guard let directory else { throw CocoaError(.fileNoSuchFile) }
        let top = folder.resolvingSymlinksInPath().path + "/"
        let kept = banks.compactMap { b -> BankIndex? in
            let path = b.url.resolvingSymlinksInPath().path
            guard path.hasPrefix(top), let name = String(path.dropFirst(top.count)).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: ":"))),
                  let u = URL(string: "./" + name) else { return nil }
            var b = b; b.url = u; return b
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let e = PropertyListEncoder()
        e.outputFormat = .binary
        try e.encode(Saved(version: version, banks: kept)).write(to: file(folder, directory), options: .atomic)
    }

    private static var directory: URL? {
        #if DEBUG
        // A test run must not leave anything among the person's own files.
        if let dir = ProcessInfo.processInfo.environment["BENCH_SNAPSHOT"] { return URL(fileURLWithPath: dir).appendingPathComponent("Banks") }
        #endif
        if NSClassFromString("XCTestCase") != nil { return FileManager.default.temporaryDirectory.appendingPathComponent("arranger-bench-tests-\(getpid())/Banks") }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Arranger Bench").appendingPathComponent("Banks", isDirectory: true)
    }
    /// One file per folder, named by the disk's own number and the place on that disk.
    static func file(_ folder: URL, _ directory: URL) -> URL {
        let real = folder.resolvingSymlinksInPath(), v = try? real.resourceValues(forKeys: [.volumeUUIDStringKey, .volumeURLKey])
        var path = real.path
        if let root = v?.volume?.resolvingSymlinksInPath().path, root != "/", path.hasPrefix(root) { path = String(path.dropFirst(root.count)) }
        let key = Fingerprint.hex(Data("\(v?.volumeUUIDString ?? "")|\(path)".utf8))
        return directory.appendingPathComponent(key + ".plist")
    }
}
