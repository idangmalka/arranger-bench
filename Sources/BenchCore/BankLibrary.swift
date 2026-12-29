import Foundation

/// One recording in a library: which bank, and which sample in it.
public struct SampleRef: Hashable, Sendable, Codable {
    public var bank: Int, sample: Int
    public init(bank: Int, sample: Int) { self.bank = bank; self.sample = sample }
}

/// Every recording of a set's PCM folder, known by its header only.
public struct BankLibrary: Sendable {
    public private(set) var banks: [BankIndex]
    public private(set) var failures: [(url: URL, error: any Error)]
    init(banks: [BankIndex], failures: [(url: URL, error: any Error)] = []) { self.banks = banks; self.failures = failures }
    public var count: Int { banks.reduce(0) { $0 + $1.samples.count } }
    public var refs: [SampleRef] { banks.indices.flatMap { b in banks[b].samples.indices.map { SampleRef(bank: b, sample: $0) } } }
    public subscript(_ r: SampleRef) -> BankSample { banks[r.bank].samples[r.sample] }

    /// Indexes all files, in the order given. A bad file is reported and the others still open.
    /// `onBank` hears of each bank as soon as it is read, so a window can fill in while a slow stick is still being read.
    /// Banks known from last time are taken as they are if their size, date and table of contents have not changed.
    /// Cancelling the task ends this at once, even if the disk has stopped answering.
    /// A disk that goes away makes the whole call throw `.unavailable`, because half a library would look complete.
    public static func index(_ urls: [URL], known: [BankIndex] = [], width: Int = 8, onBank: ((_ position: Int, _ bank: BankIndex) -> Void)? = nil) async throws -> BankLibrary {
        let disk = DiskQueue(width: width), old = Dictionary(known.map { ($0.url.path, $0) }) { a, _ in a }
        var slots = [Result<BankIndex, any Error>?](repeating: nil, count: urls.count)
        let disks = Dictionary(urls.map { $0.deletingLastPathComponent() }.map { ($0, Self.disk(of: $0)) }) { a, _ in a }
        try await withThrowingTaskGroup(of: (Int, Result<BankIndex, any Error>).self) { group in
            for (i, u) in urls.enumerated() {
                group.addTask {
                    do {
                        return (i, .success(try await disk.run { cancel in
                            let f = try RangedFile(u)
                            if var k = old[u.path], k.matches(f, cancel) { k.url = u; return k }
                            try cancel.check()
                            return try BankIndex.read(f, u, cancel)
                        }))
                    } catch let e as CancellationError { throw e } catch { return (i, .failure(error)) }
                }
            }
            for try await (i, r) in group {
                if case .failure(BankError.unavailable) = r {
                    let folder = urls[i].deletingLastPathComponent(), now = Self.disk(of: folder)
                    if now == nil || now != disks[folder] { throw BankError.unavailable(folder.lastPathComponent) }
                }
                slots[i] = r
                if case .success(let b) = r { onBank?(i, b) }
            }
        }
        var out = BankLibrary(banks: [], failures: [])
        for (u, s) in zip(urls, slots) {
            switch s { case .success(let b)?: out.banks.append(b); case .failure(let e)?: out.failures.append((u, e)); case nil: break }
        }
        // The disk may have been gone before this began.
        if let u = urls.first, out.banks.isEmpty, out.failures.allSatisfy({ if case BankError.unavailable = $0.error { true } else { false } }) {
            throw BankError.unavailable(u.deletingLastPathComponent().lastPathComponent)
        }
        return out
    }
}

public extension BankLibrary {
    /// Every name in every bank, from one read per file. Nil for a file that is not a sample bank.
    static func names(_ urls: [URL], width: Int = 8) async throws -> [[String]?] {
        let disk = DiskQueue(width: width)
        return try await withThrowingTaskGroup(of: (Int, [String]?).self) { group in
            for (i, u) in urls.enumerated() { group.addTask {
                do { return (i, try await disk.run { _ in try BankIndex.names(u) }) } catch let e as CancellationError { throw e } catch { return (i, nil) }
            } }
            var out = [[String]?](repeating: nil, count: urls.count)
            for try await (i, n) in group { out[i] = n }
            return out
        }
    }
}

public extension BankLibrary {
    /// A hash of each recording's audio bytes. Equal ones hold the same audio, if their encoding is the same too.
    /// Reads every bank whole, so it is for the background. `progress` hears how many recordings are done, from any thread.
    /// A bank that changed or went away meanwhile ends it with an error.
    func fingerprints(width: Int = 4, progress: @Sendable (Int) -> Void) async throws -> [SampleRef: UInt64] {
        let disk = DiskQueue(width: width, quality: .utility)
        return try await withThrowingTaskGroup(of: (Int, [UInt64]).self) { group in
            for (i, b) in banks.enumerated() {
                group.addTask {
                    (i, try await disk.run { cancel in
                        let f = try RangedFile(b.url)
                        guard f.stamp == b.stamp else { throw BankError.changed(f.name) }
                        return try b.samples.map { s in
                            try BankIndex.chunk(s, f, cancel).withUnsafeBytes { Fingerprint.of(UnsafeRawBufferPointer(rebasing: $0[(s.audio - s.chunk)...])) }
                        }
                    })
                }
            }
            var out: [SampleRef: UInt64] = [:]
            out.reserveCapacity(count)
            for try await (i, hashes) in group {
                for (k, h) in hashes.enumerated() { out[SampleRef(bank: i, sample: k)] = h }
                progress(out.count)
            }
            return out
        }
    }
}

private extension BankLibrary {
    /// The number of the disk a folder is on. It changes when a stick is pulled out but its mount folder stays behind.
    static func disk(of folder: URL) -> Int32? { var s = stat(); return stat(folder.path, &s) == 0 ? s.st_dev : nil }
}

/// Decoded audio, fetched when asked for and forgotten when room is needed.
public actor SampleStore {
    public struct Audio: Sendable {
        public let channels: [[Float]], rate: Int
        var bytes: Int { channels.reduce(0) { $0 + $1.count * 4 } }
    }
    private struct Key: Hashable { var url: URL, chunk: Int, stamp: FileStamp, c0: Double, c1: Double }
    private struct Job { var task: Task<Audio, any Error>, waiting: Int, number: Int }

    public private(set) var usedBytes = 0, loads = 0
    public let limit: Int
    private let disk: DiskQueue
    private var kept: [Key: (audio: Audio, used: Int)] = [:], jobs: [Key: Job] = [:], clock = 0

    /// `limit` is how much decoded audio to keep. A stick is slower with many readers than with a few.
    public init(limit: Int = 256 << 20, width: Int = 2) { self.limit = limit; disk = DiskQueue(width: width) }

    /// The audio of one recording. Requests for the same one share a single read, which stops when nobody wants it any more.
    /// After an error nothing is remembered, so asking again once the stick is back works.
    public func audio(_ s: BankSample, in bank: BankIndex, coefficients: (Double, Double)? = nil) async throws -> Audio {
        try Task.checkCancellation()
        let key = Key(url: bank.url, chunk: s.chunk, stamp: bank.stamp, c0: coefficients?.0 ?? 0, c1: coefficients?.1 ?? 0)
        clock += 1
        if let hit = kept[key] { kept[key]!.used = clock; return hit.audio }
        let job: Job
        if var j = jobs[key] { j.waiting += 1; jobs[key] = j; job = j } else {
            loads += 1
            let disk = disk
            // Only the reference data is captured, not every sample of the bank.
            let source = BankIndex(url: bank.url, stamp: bank.stamp, samples: [], missing: [])
            job = Job(task: Task { try await disk.run { Audio(channels: try source.decode(s, coefficients: coefficients, $0), rate: s.rate) } }, waiting: 1, number: clock)
            jobs[key] = job
        }
        do {
            let a = try await withTaskCancellationHandler { try await job.task.value } onCancel: { Task { await self.leave(key, job.number) } }
            if jobs[key]?.number == job.number { jobs[key] = nil; keep(a, key) }
            try Task.checkCancellation()
            return a
        } catch {
            if jobs[key]?.number == job.number, !Task.isCancelled { jobs[key] = nil }
            throw Task.isCancelled ? CancellationError() : error
        }
    }

    /// For a change of volume or low memory.
    public func removeAll() { kept = [:]; usedBytes = 0 }

    private func leave(_ key: Key, _ number: Int) {
        guard var j = jobs[key], j.number == number else { return }
        j.waiting -= 1
        if j.waiting == 0 { j.task.cancel(); jobs[key] = nil } else { jobs[key] = j }
    }
    private func keep(_ a: Audio, _ key: Key) {
        guard a.bytes <= limit, kept[key] == nil else { return }
        while usedBytes + a.bytes > limit, let oldest = kept.min(by: { $0.value.used < $1.value.used })?.key {
            usedBytes -= kept.removeValue(forKey: oldest)!.audio.bytes
        }
        clock += 1
        kept[key] = (a, clock); usedBytes += a.bytes
    }

    /// The 8-bit codes of a compressed recording, as stored. Not kept, because they are read once, to find the decoder's numbers.
    public func codes(_ s: BankSample, in bank: BankIndex) async throws -> [UInt8] {
        let source = BankIndex(url: bank.url, stamp: bank.stamp, samples: [], missing: [])
        return try await disk.run { try source.codes(s, $0) }
    }

    /// A sample ready for the editor, as `KorgPCM.read` would give it.
    public func zone(_ s: BankSample, in bank: BankIndex, coefficients: (Double, Double)? = nil) async throws -> Zone {
        let a = try await audio(s, in: bank, coefficients: coefficients)
        var z = Zone(name: s.name, sampleRate: a.rate, channels: a.channels)
        z.loop = LoopEnd.best(start: s.loopStart, storedEnd: s.loopEnd, channels: a.channels)
        return z
    }
}
