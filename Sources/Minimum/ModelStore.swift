import Foundation
import CryptoKit

/// The two model files Minimum runs on. They are not shipped inside the app: the setup screen downloads
/// them on first launch into ~/Library/Application Support/Minimum/Models, from one pinned Hugging Face
/// commit, and each file must match its SHA-256 fingerprint before Minimum will use it.
enum ModelStore {
    struct File {
        /// What the file is called on this Mac.
        let name: String
        /// What it is called where it is downloaded from.
        let remote: String
        let repo: String
        let commit: String
        let bytes: Int64
        let sha256: String
        /// Names earlier versions of Minimum kept it under; such a copy is renamed, not downloaded again.
        var legacyNames: [String] = []
        var url: URL { URL(string: "https://huggingface.co/\(repo)/resolve/\(commit)/\(remote)")! }
    }

    static let files: [File] = [
        File(name: Engine.modelFile,
             remote: "DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic.Q4_K_S.gguf",
             repo: "mradermacher/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic-GGUF",
             commit: "8b9d295420a253e789ab41c3f6099d06a0a492be",
             bytes: 2_631_774_272,
             sha256: "e8842aed765ab07566a6950f92abfae4955508a5e257518f179a08945c576236",
             legacyNames: ["DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic.Q4_K_S.gguf"]),
        File(name: Engine.speechFile,
             remote: "ggml-base.en-q5_1.bin",
             repo: "ggerganov/whisper.cpp",
             commit: "5359861c739e955e79d9a303bcbc70fb988958b1",
             bytes: 59_721_011,
             sha256: "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f",
             legacyNames: ["ggml-base.en-q5_1.bin"]),
    ]

    static var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    static let dir: URL = {
        var d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Minimum/Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // 2.7 GB that can always be downloaded again has no place in a Time Machine backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? d.setResourceValues(values)
        return d
    }()

    static func path(_ f: File) -> URL { dir.appendingPathComponent(f.name) }
    static func partPath(_ f: File) -> URL { dir.appendingPathComponent(f.name + ".part") }
    private static var markerURL: URL { dir.appendingPathComponent(".verified.json") }

    // MARK: - Verified files

    /// A file counts as installed once its fingerprint has matched. The match is remembered against the
    /// file's size, modification date and inode, so a launch never re-reads 2.6 GB; a file that was
    /// replaced or edited no longer matches the record and has to pass the fingerprint check again.
    private struct Stamp: Codable, Equatable { let size: Int64; let mtime: Double; let inode: UInt64 }

    private static func stamp(_ url: URL) -> Stamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (a[.size] as? NSNumber)?.int64Value,
              let date = a[.modificationDate] as? Date,
              let inode = (a[.systemFileNumber] as? NSNumber)?.uint64Value else { return nil }
        return Stamp(size: size, mtime: date.timeIntervalSince1970, inode: inode)
    }

    private static let lock = NSLock()
    private static func readMarker() -> [String: Stamp] {
        guard let d = try? Data(contentsOf: markerURL) else { return [:] }
        return (try? JSONDecoder().decode([String: Stamp].self, from: d)) ?? [:]
    }

    static func markVerified(_ f: File) {
        lock.lock(); defer { lock.unlock() }
        var m = readMarker()
        m[f.name] = stamp(path(f))
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: markerURL, options: .atomic) }
    }

    static func isVerified(_ f: File) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let now = stamp(path(f)), now.size == f.bytes else { return false }
        return readMarker()[f.name] == now
    }

    /// The verified copy of a file, if there is one.
    static func verifiedPath(named name: String) -> String? {
        guard let f = files.first(where: { $0.name == name }), isVerified(f) else { return nil }
        return path(f).path
    }

    static var allReady: Bool { files.allSatisfy(isVerified) }

    /// A copy kept under an earlier name (and its partial download) moves to today's name, and its
    /// fingerprint record moves with it: a rename keeps the size, date and inode the record checks.
    static func migrateLegacyNames() {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        var marker = readMarker()
        var changed = false
        for f in files {
            for old in f.legacyNames where old != f.name {
                let from = dir.appendingPathComponent(old)
                if fm.fileExists(atPath: from.path) {
                    if fm.fileExists(atPath: path(f).path) { try? fm.removeItem(at: from) }
                    else if (try? fm.moveItem(at: from, to: path(f))) != nil, let s = marker[old] { marker[f.name] = s; changed = true }
                }
                let fromPart = dir.appendingPathComponent(old + ".part")
                if fm.fileExists(atPath: fromPart.path) {
                    if fm.fileExists(atPath: partPath(f).path) || fm.fileExists(atPath: path(f).path) { try? fm.removeItem(at: fromPart) }
                    else { try? fm.moveItem(at: fromPart, to: partPath(f)) }
                }
                if marker.removeValue(forKey: old) != nil { changed = true }
            }
        }
        if changed, let d = try? JSONEncoder().encode(marker) { try? d.write(to: markerURL, options: .atomic) }
    }

    /// Files earlier versions downloaded that today's version no longer uses (an older model, say),
    /// which are safe to delete. Only names listed here are ever removed: a file the app does not
    /// recognise may belong to a newer copy of Minimum on the same Mac, so it is left alone.
    static let retiredNames: [String] = []

    /// After an update that changes the model, the old files are dead weight and are removed.
    /// Files kept under an earlier name are renamed first, so they are never thrown away.
    static func pruneStale() {
        migrateLegacyNames()
        let fm = FileManager.default
        for name in retiredNames.flatMap({ [$0, $0 + ".part"] }) {
            try? fm.removeItem(at: dir.appendingPathComponent(name))
        }
    }

    /// Bytes already on disk towards the download: verified files plus partial downloads.
    static var bytesOnDisk: Int64 {
        files.reduce(0) { sum, f in
            if isVerified(f) { return sum + f.bytes }
            return sum + min(stamp(partPath(f))?.size ?? 0, f.bytes)
        }
    }

    static var freeBytes: Int64 {
        let v = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// A file of the right size that has lost its record (copied in, or the record was deleted) is
    /// fingerprinted on the spot instead of being downloaded again.
    static func adoptUnverified(progress: (Int64) -> Void) -> Bool {
        var adopted = false
        for f in files where !isVerified(f) {
            guard stamp(path(f))?.size == f.bytes else { continue }
            if (try? hash(path(f), upTo: f.bytes, progress: progress)) == f.sha256 {
                markVerified(f); adopted = true
            } else {
                try? FileManager.default.removeItem(at: path(f))
            }
        }
        return adopted
    }

    static func hash(_ url: URL, upTo limit: Int64, into sha: inout SHA256, progress: (Int64) -> Void) throws {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var read: Int64 = 0
        while read < limit {
            let chunk = try autoreleasepool { try h.read(upToCount: Int(min(8 << 20, limit - read))) } ?? Data()
            if chunk.isEmpty { break }
            sha.update(data: chunk)
            read += Int64(chunk.count)
            progress(read)
        }
    }

    static func hash(_ url: URL, upTo limit: Int64, progress: (Int64) -> Void) throws -> String {
        var sha = SHA256()
        try hash(url, upTo: limit, into: &sha, progress: progress)
        return hex(sha.finalize())
    }

    static func hex(_ d: SHA256.Digest) -> String { d.map { String(format: "%02x", $0) }.joined() }
}

// MARK: - Downloader

/// Downloads whatever ModelStore is missing, one file after the other, into `.part` files that a later
/// attempt (or a later launch) picks up from. Every byte is fingerprinted as it is written; a file that
/// does not match is thrown away. Progress is reported about four times a second.
final class ModelDownloader: NSObject, URLSessionDataDelegate {
    struct Progress {
        var done: Int64, total: Int64, bytesPerSecond: Double
        var secondsLeft: Double? { bytesPerSecond > 1 ? Double(total - done) / bytesPerSecond : nil }
    }
    enum Event {
        case progress(Progress)
        case verifying
        case finished
        case failed(String)
        case paused
    }

    var onEvent: ((Event) -> Void)?
    private(set) var running = false

    private let queue = OperationQueue()
    private var session: URLSession!
    private var task: URLSessionDataTask?
    private var current: ModelStore.File?
    private var handle: FileHandle?
    private var sha = SHA256()
    private var fileDone: Int64 = 0         // bytes of the current file on disk
    private var completedBefore: Int64 = 0  // bytes of files already finished
    private var restartedFromZero = false
    private var activity: NSObjectProtocol?
    private var paused = false

    // Speed: bytes received in a sliding window of recent samples.
    private var samples: [(t: TimeInterval, bytes: Int64)] = []
    private var lastReport: TimeInterval = 0

    override init() {
        super.init()
        queue.maxConcurrentOperationCount = 1
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
    }

    func start() {
        queue.addOperation { [self] in
            guard !running else { return }
            running = true
            paused = false
            samples = []
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                              reason: "Downloading the Minimum model")
            let need = ModelStore.totalBytes - ModelStore.bytesOnDisk
            // Keep half a gigabyte spare beyond the download itself.
            if ModelStore.freeBytes < need + 512 << 20 {
                let gb = { (b: Int64) in String(format: "%.1f GB", Double(b) / 1e9) }
                finish(.failed("Not enough free space. Minimum needs \(gb(need + 512 << 20)) and this Mac has \(gb(ModelStore.freeBytes)) free."))
                return
            }
            next()
        }
    }

    func pause() {
        queue.addOperation { [self] in
            guard running else { return }
            paused = true
            task?.cancel()
        }
    }

    /// Runs on `queue`.
    private func next() {
        try? handle?.close(); handle = nil
        completedBefore = ModelStore.files.filter(ModelStore.isVerified).reduce(0) { $0 + $1.bytes }
        guard let f = ModelStore.files.first(where: { !ModelStore.isVerified($0) }) else {
            finish(.finished); return
        }
        current = f
        let part = ModelStore.partPath(f)
        let fm = FileManager.default
        if !fm.fileExists(atPath: part.path) { fm.createFile(atPath: part.path, contents: nil) }

        // Pick up a partial file: fingerprint what is already there, then ask only for the rest.
        sha = SHA256()
        var have = (try? fm.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value ?? 0
        if have > f.bytes { try? fm.removeItem(at: part); fm.createFile(atPath: part.path, contents: nil); have = 0 }
        if have > 0 {
            onEvent?(.verifying)
            do { try ModelStore.hash(part, upTo: have, into: &sha) { _ in } }
            catch { sha = SHA256(); have = 0; try? Data().write(to: part) }
        }
        fileDone = have
        guard let h = try? FileHandle(forWritingTo: part) else { finish(.failed("Minimum couldn't write to its Models folder.")); return }
        try? h.truncate(atOffset: UInt64(have))
        _ = try? h.seekToEnd()
        handle = h

        if have == f.bytes { complete(f); return }

        var req = URLRequest(url: f.url)
        req.setValue("Minimum/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1")", forHTTPHeaderField: "User-Agent")
        if have > 0 { req.setValue("bytes=\(have)-", forHTTPHeaderField: "Range") }
        restartedFromZero = false
        task = session.dataTask(with: req)
        task?.resume()
        report(force: true)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse else { completionHandler(.cancel); return }
        switch http.statusCode {
        case 206:
            completionHandler(.allow)
        case 200:
            // The server ignored the range: start this file again from the first byte.
            if fileDone > 0 {
                sha = SHA256(); fileDone = 0
                try? handle?.truncate(atOffset: 0)
                restartedFromZero = true
            }
            completionHandler(.allow)
        case 416:
            // Asked past the end: the partial file is suspect, so drop it.
            if let f = current { try? FileManager.default.removeItem(at: ModelStore.partPath(f)) }
            completionHandler(.cancel)
        default:
            completionHandler(.cancel)
            finish(.failed("The download server answered with error \(http.statusCode). Try again in a moment."))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let h = handle else { return }
        do { try h.write(contentsOf: data) } catch {
            dataTask.cancel()
            finish(.failed("Minimum couldn't save the download. Check there's free space on this Mac."))
            return
        }
        sha.update(data: data)
        fileDone += Int64(data.count)
        let now = ProcessInfo.processInfo.systemUptime
        samples.append((now, Int64(data.count)))
        report()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard running, task === self.task else { return }
        self.task = nil
        if paused { try? handle?.close(); handle = nil; finish(.paused); return }
        if let error {
            let code = (error as? URLError)?.code
            let offline: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .timedOut,
                                               .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed]
            if code == .cancelled { if let f = current, !FileManager.default.fileExists(atPath: ModelStore.partPath(f).path) { next() } ; return }
            finish(.failed(code.map(offline.contains) == true
                           ? "The connection dropped. Minimum keeps what it has, so Try again picks up where it stopped."
                           : "The download stopped: \(error.localizedDescription)"))
            return
        }
        guard let f = current else { return }
        complete(f)
    }

    /// Runs on `queue` once the current file has every byte.
    private func complete(_ f: ModelStore.File) {
        try? handle?.synchronize(); try? handle?.close(); handle = nil
        guard fileDone == f.bytes, ModelStore.hex(sha.finalize()) == f.sha256 else {
            try? FileManager.default.removeItem(at: ModelStore.partPath(f))
            finish(.failed("The download didn't match the Minimum 1.0 model, so it was discarded. Try again."))
            return
        }
        let fm = FileManager.default
        try? fm.removeItem(at: ModelStore.path(f))
        do { try fm.moveItem(at: ModelStore.partPath(f), to: ModelStore.path(f)) }
        catch { finish(.failed("Minimum couldn't put the model in place: \(error.localizedDescription)")); return }
        ModelStore.markVerified(f)
        next()
    }

    private func report(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        guard force || now - lastReport >= 0.25 else { return }
        lastReport = now
        // Speed over the last four seconds, so a brief stall doesn't send the estimate wild.
        samples.removeAll { now - $0.t > 4 }
        let window = max(0.5, now - (samples.first?.t ?? now))
        let speed = samples.count > 1 ? Double(samples.reduce(0) { $0 + $1.bytes }) / window : 0
        onEvent?(.progress(Progress(done: completedBefore + fileDone, total: ModelStore.totalBytes, bytesPerSecond: speed)))
    }

    private func finish(_ e: Event) {
        running = false
        try? handle?.close(); handle = nil
        task = nil
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        onEvent?(e)
    }

    /// Called on quit: stops the transfer; the partial file stays for next time.
    func cancelForQuit() {
        task?.cancel()
        session.invalidateAndCancel()
    }
}
