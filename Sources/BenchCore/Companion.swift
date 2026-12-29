import Foundation

/// A disk such as a FAT32 stick has no place for what macOS notes about a file, for example which app made it. The Mac then
/// puts the notes in a second file, “._name”, and a keyboard shows that as one more sample, which it cannot read.
public enum Companion {
    /// These only say where a file came from.
    private static let origin: Set<String> = ["com.apple.provenance", "com.apple.quarantine"]

    static func url(of u: URL) -> URL { u.deletingLastPathComponent().appendingPathComponent("._" + u.lastPathComponent) }

    /// Takes away the second file of something this app has just written, or has just removed. On a disk that keeps
    /// the notes itself macOS adds no such file, so one with that name came from elsewhere, and is left alone.
    public static func remove(for u: URL) {
        let c = url(of: u)
        // Asked of the folder, because the file may be gone. A disk that does not answer is left alone too.
        guard diskKeepsNotes(c.deletingLastPathComponent()) == false else { return }
        removeOrigin(c)
    }
    /// Whether the disk itself has a place for the notes, or nil if it does not say.
    static func diskKeepsNotes(_ folder: URL) -> Bool? {
        var fs = statfs()
        guard statfs(folder.path, &fs) == 0 else { return nil }
        var ask = attrlist(bitmapcount: UInt16(ATTR_BIT_MAP_COUNT), reserved: 0, commonattr: 0, volattr: attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(ATTR_VOL_CAPABILITIES), dirattr: 0, fileattr: 0, forkattr: 0)
        // The length, four words of what it can do, and four that say which of those bits mean anything.
        var words = [UInt32](repeating: 0, count: 9)
        let size = words.count * 4, bit = UInt32(VOL_CAP_INT_EXTENDED_ATTR)
        let ok = withUnsafePointer(to: &fs.f_mntonname) { $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { getattrlist($0, &ask, &words, size, 0) } } == 0
        return ok && words[6] & bit != 0 ? words[2] & bit != 0 : nil
    }
    /// Removes the file if it says where another came from and nothing more. A person's tags, or anything not understood, keep it.
    static func removeOrigin(_ c: URL) {
        let fd = open(c.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return }
        // Notes of this kind take 4 KB. Whatever is much larger holds something else.
        var data = [UInt8](repeating: 0, count: 65_536)
        let n = read(fd, &data, data.count)
        close(fd)
        guard n > 0, n < data.count, holdsOnlyOrigin(Array(data[..<n])) else { return }
        unlink(c.path)
    }
    /// Reads the AppleDouble layout: a list of parts, where the Finder's part (9) also carries the named attributes.
    static func holdsOnlyOrigin(_ d: [UInt8]) -> Bool {
        func number(_ at: Int, _ size: Int) -> Int? { at >= 0 && at + size <= d.count ? d[at..<at + size].reduce(0) { $0 << 8 | Int($1) } : nil }
        guard number(0, 4) == 0x51607, let parts = number(24, 2) else { return false }
        for p in 0..<parts {
            guard let kind = number(26 + p * 12, 4), let at = number(30 + p * 12, 4), let size = number(34 + p * 12, 4), at + size <= d.count else { return false }
            let part = d[at..<at + size]
            switch kind {
            case 2:
                // macOS always adds a resource fork, and writes into an empty one that it is empty.
                guard size == 0 || size == 286 && part.dropFirst(16).starts(with: Array("This resource fork intentionally left blank".utf8)) else { return false }
            case 9:
                // The first 32 bytes are the Finder's own, such as a colour.
                guard size >= 32, part.prefix(32).allSatisfy({ $0 == 0 }) else { return false }
                guard size > 32 else { continue }
                guard number(at + 34, 4) == 0x4154_5452, let count = number(at + 68, 2) else { return false }
                var e = at + 70
                for _ in 0..<count {
                    guard let length = number(e + 10, 1), length > 1, e + 11 + length <= d.count, origin.contains(String(decoding: d[e + 11..<e + 10 + length], as: UTF8.self)) else { return false }
                    e = (e + 11 + length + 3) & ~3
                }
            default: return false
            }
        }
        return true
    }
}
