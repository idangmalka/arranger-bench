import Foundation

/// Safety copies of unsaved work, one folder per running copy of the app.
///
///     Recovery/<session>/lock             held with flock() for as long as that copy runs
///     Recovery/<session>/Recovery.abench  its latest safety copy
///     Set Aside/                          copies that could not be opened
///
/// The kernel drops the lock when a process ends, however it ends. A folder whose lock is free therefore belongs to a
/// copy that is gone, and a folder whose lock is held is never read, moved or deleted by anyone else.
public final class RecoveryStore: @unchecked Sendable {
    /// Work left by a copy of the app that is gone. While this value lives, no other copy can claim it.
    public final class Orphan {
        public let url: URL, date: Date
        fileprivate let folder: URL
        fileprivate var fd: Int32
        fileprivate init(url: URL, folder: URL, fd: Int32, date: Date) { self.url = url; self.folder = folder; self.fd = fd; self.date = date }
        deinit { if fd >= 0 { close(fd) } }
    }
    static let file = "Recovery.abench"
    private let base: URL, root: URL
    /// Nil as long as no folder could be made.
    private var folder: URL?, fd: Int32 = -1, trouble: Error?
    private let state = NSLock(), writer = DispatchQueue(label: "bench.recovery", qos: .utility)
    /// Grows when the work was saved or dropped, so that a copy still being written is thrown away.
    private var era = 0, waiting = 0

    /// `base` is the app's own folder in Application Support. If no copies can be kept there, `failure` says why, and each
    /// `write` tries again.
    public init(base: URL) {
        self.base = base; root = base.appendingPathComponent("Recovery", isDirectory: true)
        do { (folder, fd) = try Self.makeFolder(root) } catch { trouble = error }
    }
    deinit { if fd >= 0 { close(fd) } }

    /// Why unsaved work is not protected at the moment. Nil if all is well, and again after the next copy that succeeds.
    public var failure: Error? { state.withLock { trouble } }

    private static func makeFolder(_ root: URL) throws -> (URL, Int32) {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        // Locked under a hidden name first, so that nobody can see the folder before its lock is held.
        let id = UUID().uuidString, draft = root.appendingPathComponent(".\(id)")
        try fm.createDirectory(at: draft, withIntermediateDirectories: true)
        guard let fd = lock(draft) else { try? fm.removeItem(at: draft); throw FormatError("Safety copies cannot be kept on this disk.") }
        let folder = root.appendingPathComponent(id)
        do { try fm.moveItem(at: draft, to: folder) } catch { close(fd); try? fm.removeItem(at: draft); throw error }
        return (folder, fd)
    }

    /// Makes sure that there is a folder and that its lock is held. Someone may have deleted either while the app runs.
    private func holdFolder() throws {
        if let f = folder {
            var a = stat(), b = stat()
            if fstat(fd, &a) == 0, stat(f.appendingPathComponent("lock").path, &b) == 0, a.st_ino == b.st_ino, a.st_dev == b.st_dev { return }
            if fd >= 0 { close(fd) }
            fd = -1
            // The folder may still be there with the last copy in it, and only its lock is gone.
            if let again = Self.lock(f) { fd = again; return }
            folder = nil
        }
        (folder, fd) = try Self.makeFolder(root)
    }

    /// Where the safety copy is, or would be.
    public var url: URL { state.withLock { (folder ?? root.appendingPathComponent("none")).appendingPathComponent(Self.file) } }

    /// Nil if another process holds the folder, or it went away meanwhile.
    private static func lock(_ folder: URL) -> Int32? {
        let path = folder.appendingPathComponent("lock").path
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        var a = stat(), b = stat()
        // The file may have been deleted between opening and locking it.
        guard flock(fd, LOCK_EX | LOCK_NB) == 0, fstat(fd, &a) == 0, stat(path, &b) == 0, a.st_ino == b.st_ino else { close(fd); return nil }
        return fd
    }

    /// Writes a copy in the background. Copies are written one at a time, and a newer one replaces any still waiting.
    public func write(_ project: Project, done: @escaping @Sendable (Bool) -> Void) {
        let (at, turn) = state.withLock { waiting += 1; return (era, waiting) }
        writer.async { [self] in
            guard state.withLock({ at == era && turn == waiting }) else { return done(false) }
            struct Stale: Error {}
            do {
                let to = try state.withLock { () -> URL in
                    try holdFolder()
                    return folder!.appendingPathComponent(Self.file)
                }
                // Adds to the last copy, so only audio that is new gets written.
                try project.save(to: to, expecting: .any) { finish in
                    try state.withLock { guard at == era else { throw Stale() }; try finish() }
                }
                state.withLock { trouble = nil }
                done(true)
            } catch is Stale { done(false) } catch {
                // What was given up meanwhile fails because its folder is gone, which is no trouble.
                state.withLock { if at == era { trouble = error } }
                done(false)
            }
        }
    }
    /// The work is saved or given up: forget this copy's own safety copy, and nobody else's.
    public func clear() {
        let old = state.withLock { () -> URL? in
            era += 1
            return folder.flatMap(Self.withdraw)
        }
        if let old { writer.async { try? FileManager.default.removeItem(at: old) } }
    }
    /// The app is quitting with the person's consent.
    public func end() { state.withLock { era += 1; if let folder { _ = Self.withdraw(folder); try? FileManager.default.removeItem(at: folder) } } }

    /// Makes the copy in a folder count no more, in one step, and returns what is left to delete. Deleting it right away
    /// takes a while, and could fail halfway if a new copy is just being written into it.
    private static func withdraw(_ folder: URL) -> URL? {
        let copy = folder.appendingPathComponent(file), old = folder.appendingPathComponent(".old-\(UUID().uuidString)")
        if rename(copy.path, old.path) == 0 { return old }
        try? FileManager.default.removeItem(at: copy)
        return nil
    }

    /// Work of copies that are gone, newest first. Also sweeps away empty folders.
    public func orphans() -> [Orphan] {
        let fm = FileManager.default, mine = state.withLock { folder?.lastPathComponent }
        var out: [Orphan] = []
        for name in (try? fm.contentsOfDirectory(atPath: root.path)) ?? [] where name != mine {
            let f = root.appendingPathComponent(name), u = f.appendingPathComponent(Self.file)
            // A hidden folder is one that another copy is just making, unless it holds work: then making it was cut short.
            if name.hasPrefix("."), !fm.fileExists(atPath: u.path) { continue }
            guard let fd = Self.lock(f) else { continue }
            guard fm.fileExists(atPath: u.path) else { try? fm.removeItem(at: f); close(fd); continue }
            out.append(Orphan(url: u, folder: f, fd: fd, date: (try? fm.attributesOfItem(atPath: u.appendingPathComponent("project.json").path)[.modificationDate] as? Date) ?? .distantPast))
        }
        return out.sorted { $0.date > $1.date }
    }
    /// Takes over the folder of work that was just restored. It stays on disk until this copy saves or replaces it.
    public func adopt(_ o: Orphan) {
        state.withLock {
            era += 1
            if let folder { _ = Self.withdraw(folder); try? FileManager.default.removeItem(at: folder) }
            if fd >= 0 { close(fd) }
            folder = o.folder; fd = o.fd; o.fd = -1
        }
    }
    /// For a copy that could not be opened. It is kept, because a newer version may still read it.
    public func setAside(_ o: Orphan) throws -> URL {
        let dir = base.appendingPathComponent("Set Aside", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent("Recovered \(UUID().uuidString.prefix(8)).abench")
        try FileManager.default.moveItem(at: o.url, to: to)
        try? FileManager.default.removeItem(at: o.folder)
        return to
    }
    public func discard(_ o: Orphan) {
        // The Trash forgives a wrong click.
        if (try? FileManager.default.trashItem(at: o.url, resultingItemURL: nil)) != nil { try? FileManager.default.removeItem(at: o.folder) }
    }
    /// Versions up to 0.2.1 shared one file. Call only when no other copy of the app runs, since an old one takes no lock.
    public func importLegacy() {
        let fm = FileManager.default, old = base.appendingPathComponent(Self.file)
        guard fm.fileExists(atPath: old.path) else { return }
        let id = UUID().uuidString, draft = root.appendingPathComponent(".\(id)")
        // Locked while it is filled, so that nobody takes it halfway.
        guard (try? fm.createDirectory(at: draft, withIntermediateDirectories: true)) != nil else { return }
        guard let fd = Self.lock(draft) else { try? fm.removeItem(at: draft); return }
        defer { close(fd) }
        // Two new copies may try this at once. A rename succeeds for only one of them.
        guard (try? fm.moveItem(at: old, to: draft.appendingPathComponent(Self.file))) != nil else { try? fm.removeItem(at: draft); return }
        // If this fails, or the app ends before it, `orphans` finds the work under its hidden name.
        try? fm.moveItem(at: draft, to: root.appendingPathComponent(id))
    }
}
