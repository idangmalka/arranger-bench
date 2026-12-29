import Foundation

/// Why bytes could not be had from a bank. The cases differ in what a person can do about them.
public enum BankError: LocalizedError, Equatable, Sendable {
    /// The disk is gone or does not answer. The same request can work again once it is back.
    case unavailable(String)
    /// The file is not the one that was indexed. It has to be indexed again.
    case changed(String)
    case damaged(String)
    /// Known, but this app cannot turn it into sound without more information.
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let n): return "“\(n)” can't be reached. If it is on a USB stick, plug the stick back in."
        case .changed(let n): return "“\(n)” changed since it was read. Open the folder again."
        case .damaged(let n): return "“\(n)” is damaged."
        case .unsupported(let n): return "“\(n)” is stored in a form this app can't read."
        }
    }
}

/// Tells a file from another version of itself. FAT keeps times to two seconds, so readers also check the table of contents and the sample header.
public struct FileStamp: Hashable, Sendable, Codable {
    public let size: Int
    public let modified: Int64
}

/// Reads parts of a file with `pread`.
///
/// Mapping the file would be shorter, but on a stick that is pulled out a mapped page raises SIGBUS, which ends the app.
/// `pread` returns an error instead. A file is held open only for as long as one request takes, so the stick can be ejected,
/// and a set of hundreds of banks stays far below the limit of 256 open files that apps start with.
final class RangedFile {
    let name: String, path: String, stamp: FileStamp
    private(set) var reads = 0, bytesRead = 0
    private let fd: Int32

    init(_ url: URL) throws {
        name = url.lastPathComponent; path = url.path
        // O_NONBLOCK only matters for things that are not files, which would otherwise wait for ever.
        fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw BankError.unavailable(url.lastPathComponent) }
        var s = stat()
        guard fstat(fd, &s) == 0 else { close(fd); throw BankError.unavailable(url.lastPathComponent) }
        guard s.st_mode & S_IFMT == S_IFREG else { close(fd); throw BankError.damaged(url.lastPathComponent) }
        stamp = FileStamp(size: Int(s.st_size), modified: Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec))
    }
    deinit { close(fd) }

    /// Headers lie far apart, so reading ahead would only fetch audio nobody asked for.
    func expectScatteredReads() { _ = fcntl(fd, F_RDAHEAD, 0) }

    /// Reads exactly `count` bytes. Long reads go in steps, so that cancelling does not have to wait for a slow stick.
    func read(at offset: Int, count: Int, _ cancel: CancelFlag? = nil) throws -> [UInt8] {
        guard offset >= 0, count >= 0, count <= stamp.size - offset else { throw BankError.damaged(name) }
        return try [UInt8](unsafeUninitializedCapacity: count) { buf, done in
            done = 0
            while done < count {
                try cancel?.check()
                let n = pread(fd, buf.baseAddress! + done, min(count - done, 1 << 20), off_t(offset + done))
                if n < 0, errno == EINTR { continue }
                guard n >= 0 else { throw BankError.unavailable(name) }
                // Shorter than it was a moment ago.
                guard n > 0 else { throw BankError.changed(name) }
                done += n; reads += 1; bytesRead += n
            }
        }
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var on = false
    func cancel() { lock.withLock { on = true } }
    func check() throws { if lock.withLock({ on }) { throw CancellationError() } }
}

/// Runs work that waits for a disk on threads of its own, never on Swift's small shared pool.
final class DiskQueue: Sendable {
    private let queue: OperationQueue

    init(width: Int, quality: QualityOfService = .userInitiated) {
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = width
        queue.qualityOfService = quality
    }

    /// Returns as soon as the task is cancelled, even if the disk has stopped answering. The late result is dropped.
    func run<T: Sendable>(_ work: @escaping @Sendable (CancelFlag) throws -> T) async throws -> T {
        let flag = CancelFlag(), once = Once<T>()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                once.wait(c)
                queue.addOperation { once.finish(Result { try flag.check(); return try work(flag) }) }
            }
        } onCancel: { flag.cancel(); once.finish(.failure(CancellationError())) }
    }

    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: CheckedContinuation<T, Error>?, result: Result<T, Error>?
        func wait(_ c: CheckedContinuation<T, Error>) {
            let ready = lock.withLock { () -> Result<T, Error>? in if result == nil { waiting = c }; return result }
            if let ready { c.resume(with: ready) }
        }
        func finish(_ r: Result<T, Error>) {
            let c = lock.withLock { () -> CheckedContinuation<T, Error>? in
                guard result == nil else { return nil }
                result = r
                defer { waiting = nil }
                return waiting
            }
            c?.resume(with: r)
        }
    }
}
