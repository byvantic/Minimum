import Foundation
import CryptoKit

/// The model files Minimum runs on: the language model and the speech model. They are not shipped inside
/// the app: the setup screen downloads them on first launch into ~/Library/Application Support/Minimum/Models,
/// and each file must match its SHA-256 fingerprint before Minimum will use it.
///
/// The language model is one of two things, saved in `model.json`: a size of Minimum 1.0 (T, S, M or L, each from one
/// pinned Hugging Face commit; S is the default), or a model the person chose themselves. Only ever one is on disk.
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
        var url: URL {
            let path = remote.split(separator: "/").map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            return URL(string: "https://huggingface.co/\(repo)/resolve/\(commit)/\(path.joined(separator: "/"))")!
        }
    }

    // MARK: - Minimum 1.0's sizes

    /// Minimum 1.0 comes in five sizes. T (tiny) is the smallest and quickest; S runs well on any Apple-silicon Mac
    /// and is the default; M, L and XL are larger models for Macs with more memory. Each is kept on this Mac as
    /// "Minimum 1.0 <size>.gguf" (a model published in parts as "Minimum 1.0 <size>-00001-of-00002.gguf" and so on,
    /// the naming llama.cpp follows to find the other parts), whatever it is called where it comes from.
    enum Tier: String, Codable, CaseIterable {
        case t = "T", s = "S", m = "M", l = "L", xl = "XL"
        var name: String { "\(Engine.modelName) \(rawValue)" }
        var fileName: String { "\(name).gguf" }
    }

    struct TierSpec {
        let tier: Tier
        /// The model's file, or its parts in order (llama.cpp is handed the first). Empty until a model has been
        /// pinned for this size; the interface lists it as coming soon.
        let files: [File]
        var file: File? { files.first }
        var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
        let quant: String
        /// Whether its chat template writes <think> blocks.
        let thinks: Bool
        /// Whether Balanced uses the opener tuned for Minimum 1.0 S (see ReplyLoop).
        let steered: Bool
        /// One line for the setup screen and Settings.
        let blurb: String
    }

    /// A pinned build of one size: where it comes from, its exact size and fingerprint. Its name on this Mac follows the size.
    static func pinned(_ t: Tier, repo: String, commit: String, remote: String, bytes: Int64, sha256: String,
                       legacyNames: [String] = []) -> [File] {
        [File(name: t.fileName, remote: remote, repo: repo, commit: commit, bytes: bytes, sha256: sha256,
              legacyNames: legacyNames + [(remote as NSString).lastPathComponent])]
    }

    /// A pinned build published in parts: each is kept as "Minimum 1.0 XL-00001-of-00002.gguf" and so on.
    static func pinnedParts(_ t: Tier, repo: String, commit: String, parts: [(remote: String, bytes: Int64, sha256: String)]) -> [File] {
        parts.enumerated().map { i, p in
            File(name: String(format: "%@-%05d-of-%05d.gguf", t.name, i + 1, parts.count), remote: p.remote, repo: repo,
                 commit: commit, bytes: p.bytes, sha256: p.sha256, legacyNames: [(p.remote as NSString).lastPathComponent])
        }
    }

    /// To change a size: pin its file with `pinned(...)` or `pinnedParts(...)` (repository, commit, path, size and
    /// SHA-256 from Hugging Face), set its rounding and whether it thinks, and update the credits in README.md and
    /// THIRD-PARTY-NOTICES.txt. `thinks` must match what llama.cpp finds: a chat template with <think> blocks.
    static let tiers: [TierSpec] = [
        TierSpec(tier: .t,
                 files: pinned(.t, repo: "mradermacher/Huihui-Qwen3.5-2B-abliterated-GGUF",
                               commit: "7f5aee7d2dc4df18bd67eab85ea81e0bc2e98a2c",
                               remote: "Huihui-Qwen3.5-2B-abliterated.Q4_K_S.gguf",
                               bytes: 1_207_730_624,
                               sha256: "911cc8eeba571b6f518b1db62938e42e2ae0d74adde9271f9895ba9ac775c712"),
                 quant: "Q4_K_S", thinks: true, steered: false,
                 blurb: "The smallest and quickest. Suits 8 GB Macs."),
        TierSpec(tier: .s,
                 files: pinned(.s, repo: "mradermacher/DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic-GGUF",
                               commit: "8b9d295420a253e789ab41c3f6099d06a0a492be",
                               remote: "DeepSeek-V4-Pro-Qwen3.5-4B-UNCENSORED-heretic.Q4_K_S.gguf",
                               bytes: 2_631_774_272,
                               sha256: "e8842aed765ab07566a6950f92abfae4955508a5e257518f179a08945c576236",
                               // 1.0 and 1.1 kept it as "Minimum 1.0.gguf".
                               legacyNames: ["Minimum 1.0.gguf"]),
                 quant: "Q4_K_S", thinks: true, steered: true,
                 blurb: "Quick and light. Suits 16 GB Macs."),
        TierSpec(tier: .m,
                 files: pinned(.m, repo: "mradermacher/DeepSeek-V4-Pro-Qwen3.5-9B-UNCENSORED-heretic-GGUF",
                               commit: "a713868aa6cd2df2225dee8f77d1b8b07414d742",
                               remote: "DeepSeek-V4-Pro-Qwen3.5-9B-UNCENSORED-heretic.Q4_K_S.gguf",
                               bytes: 5_488_555_872,
                               sha256: "c11a17c15fa15300955139c3acdfd7eccc8b3192e33986299fe78dfb9de2032c"),
                 // The same family as S, so the Balanced opener suits it too.
                 quant: "Q4_K_S", thinks: true, steered: true,
                 blurb: "Sharper answers. Suits 24 GB Macs."),
        TierSpec(tier: .l,
                 files: pinned(.l, repo: "HauhauCS/Gemma4-12B-QAT-Uncensored-HauhauCS-Balanced",
                               commit: "ae8045ac2bd216293ca49a3065da2c942dde4b68",
                               remote: "Gemma4-12B-QAT-Uncensored-HauhauCS-Balanced-Q4_K_M.gguf",
                               bytes: 7_381_381_760,
                               sha256: "59656d7494d6376ca97e9e20b64ea2e16cd97f12ec6d47bfccba91cb785b5134"),
                 // Gemma 4's template has no <think> blocks, so Minimum runs it without thinking.
                 quant: "Q4_K_M", thinks: false, steered: false,
                 blurb: "More capable still. Suits 32 GB Macs and up."),
        TierSpec(tier: .xl,
                 files: pinnedParts(.xl, repo: "AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF",
                                    commit: "49f35b4c7e2180028143ce868754e005f9912439",
                                    parts: [("Qwen4-35B-A3B-Uncensored-AD-IQ4_XS-00001-of-00002.gguf", 22_629_933_344,
                                             "75b95aff33b71cbe5d90eb971aa3e98864f77eb46bb27321ff096f10f5f51135"),
                                            ("Qwen4-35B-A3B-Uncensored-AD-IQ4_XS-00002-of-00002.gguf", 12_800_286_912,
                                             "e9fc67c0527a3c4f3e38f58da39378a276bd32f9b4583968964c75e45ac0b1f4")]),
                 quant: "IQ4_XS", thinks: true, steered: false,
                 blurb: "The most capable. Suits 128 GB Macs and up."),
    ]

    static func spec(_ t: Tier) -> TierSpec { tiers.first { $0.tier == t }! }

    /// Every name a size of Minimum 1.0 is kept under, so a model the person chose never takes one.
    static var tierFileNames: [String] { Tier.allCases.map(\.fileName) + tiers.flatMap { $0.files.map(\.name) } }

    static let memory = ProcessInfo.processInfo.physicalMemory

    /// The size to suggest for this Mac: the largest one that leaves plenty of room. macOS and the apps beside
    /// Minimum get 4 GB first, and the model may take at most 30% of what is left, so the conversation, the
    /// speech model and everything else the person has open still fit. That comes to T on 8 GB, S on 16 GB,
    /// M on 24 GB, L from 32 GB and XL from 128 GB. Any size that fits can still be chosen.
    static func suggestedTier(memory: UInt64 = memory) -> Tier {
        let room = Double(memory) - Double(4 << 30)
        return tiers.last { !$0.files.isEmpty && Double($0.bytes) <= room * 0.30 }?.tier ?? .t
    }

    /// Whether a size can be chosen on this Mac. From 48 GB of memory, every size that physically fits (the model
    /// taking at most 85% of memory, which XL does from 48 GB). Below that: the suggested size, anything smaller,
    /// and the one above it, as long as the model takes no more than half the memory. Anything else is shown
    /// greyed out and refused.
    static func allowed(_ t: Tier, memory: UInt64 = memory) -> Bool {
        let s = spec(t)
        guard !s.files.isEmpty else { return false }
        if memory >= 48 << 30 { return Double(s.bytes) <= Double(memory) * 0.85 }
        guard Double(s.bytes) <= Double(memory) * 0.5,
              let i = Tier.allCases.firstIndex(of: t), let top = Tier.allCases.firstIndex(of: suggestedTier(memory: memory)) else { return false }
        return i <= top + 1
    }

    /// Why a size can't be chosen here, in words for the person (nil when it can).
    static func refusal(_ t: Tier, memory: UInt64 = memory) -> String? {
        guard !allowed(t, memory: memory) else { return nil }
        if spec(t).files.isEmpty { return "\(t.name) isn't available yet." }
        return "Too large for this Mac's \(String(format: "%.0f", (Double(memory) / Double(1 << 30)).rounded())) GB of memory."
    }

    // MARK: - Sizes kept beside the one in use

    /// Sizes of Minimum 1.0 downloaded ahead, or kept after switching away, so switching back needs no download.
    /// Listed in Models/kept.json; their files are never pruned. The size in use is never listed.
    private static var keptURL: URL { dir.appendingPathComponent("kept.json") }

    static var kept: [Tier] {
        let k = (try? Data(contentsOf: keptURL)).flatMap { try? JSONDecoder().decode([Tier].self, from: $0) } ?? []
        return Tier.allCases.filter(k.contains)
    }

    private static func setKept(_ k: [Tier]) {
        let list = Tier.allCases.filter(k.contains)
        if list.isEmpty { try? FileManager.default.removeItem(at: keptURL); return }
        if let d = try? JSONEncoder().encode(list) { try? d.write(to: keptURL, options: .atomic) }
    }

    static func keep(_ t: Tier) { setKept(kept + [t]) }
    static func unkeep(_ t: Tier) { setKept(kept.filter { $0 != t }) }

    /// Every file of this size is here and has passed its fingerprint check.
    static func isDownloaded(_ t: Tier) -> Bool {
        let f = spec(t).files
        return !f.isEmpty && f.allSatisfy(isVerified)
    }

    /// Deletes a kept size: its files, any partial download of them, and its place in the list.
    static func removeTier(_ t: Tier) {
        spec(t).files.forEach(remove)
        unkeep(t)
    }

    /// The model files kept beside the one in use.
    static var keptFiles: [File] { kept.flatMap { spec($0).files } }

    /// Minimum 1.0 S, the size every install before the sizes existed was running.
    static var minimumFile: File { spec(.s).file! }

    static let speechFile = File(name: Engine.speechFile,
         remote: "ggml-base.en-q5_1.bin",
         repo: "ggerganov/whisper.cpp",
         commit: "5359861c739e955e79d9a303bcbc70fb988958b1",
         bytes: 59_721_011,
         sha256: "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f",
         legacyNames: ["ggml-base.en-q5_1.bin"])

    // MARK: - Which model

    /// The language model Minimum runs, as saved in Models/model.json. A copy of Minimum that has never
    /// saved a choice (every install before bring-your-own-model) runs Minimum 1.0 S.
    struct Choice: Codable, Equatable {
        enum Kind: String, Codable { case minimum, custom }
        var kind: Kind
        /// Which size of Minimum 1.0; nil for a model the person chose.
        var tier: Tier?
        /// Where it comes from: repository, pinned commit and the file's path inside the repository.
        var repo: String
        var commit: String
        var remote: String
        /// What the file is called on this Mac.
        var file: String
        var sha256: String
        var bytes: Int64
        /// What the interface calls it.
        var name: String
        /// Whether its chat template writes <think> blocks. Nil until the downloaded file has been inspected.
        var thinking: Bool?
        /// Files of models this one replaced that were not removed (a quit in between); cleared on the next launch.
        var retired: [String]?
        /// The file of a model being switched to. Set while it downloads and until it is swapped in; one still
        /// listed at the next launch is a finished download that never became the model, and is removed.
        var pending: String?

        /// A size of Minimum 1.0, or nil while that size has no model yet.
        static func builtIn(_ t: Tier) -> Choice? {
            let s = spec(t)
            guard let f = s.file else { return nil }
            var c = Choice(kind: .minimum, repo: f.repo, commit: f.commit, remote: f.remote, file: f.name, sha256: f.sha256,
                           bytes: s.bytes, name: t.name, thinking: s.thinks)
            c.tier = t
            return c
        }

        /// Minimum 1.0 S: what a copy that has never chosen runs, and where a model that can't run falls back to.
        static var minimum: Choice { builtIn(.s)! }

        private enum Keys: String, CodingKey { case kind, tier, repo, commit, remote, file, sha256, bytes, name, thinking, retired, pending }

        /// Minimum 1.0's source is never written to disk: it is recorded as the built-in choice and its size, and read back as it.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Keys.self)
            try c.encode(kind, forKey: .kind)
            try c.encodeIfPresent(tier, forKey: .tier)
            try c.encode(file, forKey: .file)
            try c.encode(name, forKey: .name)
            try c.encodeIfPresent(thinking, forKey: .thinking)
            try c.encodeIfPresent(retired, forKey: .retired)
            try c.encodeIfPresent(pending, forKey: .pending)
            guard kind == .custom else { return }
            try c.encode(repo, forKey: .repo)
            try c.encode(commit, forKey: .commit)
            try c.encode(remote, forKey: .remote)
            try c.encode(sha256, forKey: .sha256)
            try c.encode(bytes, forKey: .bytes)
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            let kind = try c.decode(Kind.self, forKey: .kind)
            let retired = try c.decodeIfPresent([String].self, forKey: .retired)
            let pending = try c.decodeIfPresent(String.self, forKey: .pending)
            if kind == .minimum {
                // Written before the sizes existed (no tier), that was S. A size this version has no model for falls back to S too.
                let t = try c.decodeIfPresent(Tier.self, forKey: .tier) ?? .s
                var m = Choice.builtIn(t) ?? .minimum
                m.retired = retired
                m.pending = pending
                self = m
                return
            }
            self.init(kind: kind,
                      repo: try c.decode(String.self, forKey: .repo), commit: try c.decode(String.self, forKey: .commit),
                      remote: try c.decode(String.self, forKey: .remote), file: try c.decode(String.self, forKey: .file),
                      sha256: try c.decode(String.self, forKey: .sha256), bytes: try c.decode(Int64.self, forKey: .bytes),
                      name: try c.decode(String.self, forKey: .name), thinking: try c.decodeIfPresent(Bool.self, forKey: .thinking),
                      retired: retired, pending: pending)
        }

        init(kind: Kind, repo: String, commit: String, remote: String, file: String, sha256: String, bytes: Int64, name: String,
             thinking: Bool?, retired: [String]? = nil, pending: String? = nil) {
            (self.kind, self.repo, self.commit, self.remote, self.file, self.sha256, self.bytes, self.name, self.thinking, self.retired, self.pending)
                = (kind, repo, commit, remote, file, sha256, bytes, name, thinking, retired, pending)
        }

        private var builtInSpec: TierSpec? { kind == .minimum ? spec(tier ?? .s) : nil }
        /// The file llama.cpp is handed: the model, or the first of its parts.
        var asFile: File { asFiles[0] }
        /// Everything that has to be on disk for it to run.
        var asFiles: [File] {
            if let s = builtInSpec, !s.files.isEmpty { return s.files }
            return [File(name: file, remote: remote, repo: repo, commit: commit, bytes: bytes, sha256: sha256)]
        }
        var thinks: Bool { builtInSpec?.thinks ?? (thinking == true) }
        /// Whether Balanced uses the opener tuned for Minimum 1.0 S.
        var steered: Bool { builtInSpec?.steered ?? false }
        /// The size of the weights' rounding, from the file name ("Q4_K_M") for a model the person chose.
        var quant: String { builtInSpec?.quant ?? (HuggingFace.quant(in: file) ?? "") }
    }

    private static let choiceLock = NSLock()
    private static var cached: Choice?
    private static var choiceURL: URL { dir.appendingPathComponent("model.json") }

    static var active: Choice {
        choiceLock.lock(); defer { choiceLock.unlock() }
        if let c = cached { return c }
        let c = (try? Data(contentsOf: choiceURL)).flatMap { try? JSONDecoder().decode(Choice.self, from: $0) } ?? .minimum
        cached = c
        return c
    }

    /// Remembers `c` for this run and writes it to model.json. Returns whether the write worked: when it didn't
    /// (no space left, say), the choice would be gone at the next launch.
    @discardableResult
    static func setActive(_ c: Choice) -> Bool {
        choiceLock.lock(); defer { choiceLock.unlock() }
        cached = c
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(c) else { return false }
        return (try? d.write(to: choiceURL, options: .atomic)) != nil
    }

    /// Notes the file of a model being switched to (or clears it), so a quit before the swap leaves nothing behind.
    static func setPending(_ name: String?) {
        var c = active
        guard c.pending != name else { return }
        c.pending = name
        setActive(c)
    }

    static var activeFile: File { active.asFile }

    /// The files the setup screen downloads: the language model (all its parts), then the speech model.
    static var files: [File] { active.asFiles + [speechFile] }

    /// The verified path of the model to load, once every part of it is in place.
    static var activeModelPath: String? {
        let parts = active.asFiles
        guard parts.allSatisfy(isVerified) else { return nil }
        return path(parts[0]).path
    }

    /// Removes every file of a model (each part, with its partial download).
    static func remove(_ c: Choice) { c.asFiles.forEach(remove) }

    /// Makes `new` the model Minimum runs and removes the file it replaces, with its partial download.
    /// The old file is listed in model.json first, so a quit part-way through still ends with it removed.
    /// Call with the engine unloaded: a loaded copy would be running a file that no longer exists.
    /// Returns false, with nothing changed, when the choice can't be saved: the old model is not deleted
    /// for a choice that wouldn't survive a relaunch.
    /// With `keepOld`, a size of Minimum 1.0 that is replaced stays on disk as a kept size instead (a model the
    /// person chose is always replaced: Minimum keeps one of those at most).
    @discardableResult
    static func activate(_ new: Choice, keepOld: Bool = false) -> Bool {
        let before = active
        var c = new
        let incoming = Set(c.asFiles.map { $0.name.lowercased() })
        var leaving = before.asFiles.map(\.name).filter { !incoming.contains($0.lowercased()) }
        var keptOld: Tier?
        if keepOld, before.kind == .minimum, let t = before.tier, t != c.tier, isDownloaded(t) {
            keep(t); keptOld = t; leaving = []
        }
        c.retired = Array(Set((before.retired ?? []) + leaving))
        c.pending = nil
        guard setActive(c) else { setActive(before); if let t = keptOld { unkeep(t) }; return false }
        if let t = c.tier { unkeep(t) }
        pruneStale()
        return true
    }

    /// Where Minimum keeps its conversations and models. `MINIMUM_SUPPORT_DIR` points it somewhere else,
    /// so a test can download and delete models without touching the real ones.
    static let supportDir: URL = {
        let fm = FileManager.default
        var d = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Minimum", isDirectory: true)
        if let o = ProcessInfo.processInfo.environment["MINIMUM_SUPPORT_DIR"], !o.isEmpty { d = URL(fileURLWithPath: o, isDirectory: true) }
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static let dir: URL = {
        var d = supportDir.appendingPathComponent("Models", isDirectory: true)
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

    /// Drops what is remembered about a file that is being deleted.
    private static func forget(_ names: [String]) {
        lock.lock(); defer { lock.unlock() }
        var m = readMarker()
        guard names.contains(where: { m.removeValue(forKey: $0) != nil }) else { return }
        if let d = try? JSONEncoder().encode(m) { try? d.write(to: markerURL, options: .atomic) }
    }

    static func remove(_ f: File) {
        try? FileManager.default.removeItem(at: path(f))
        try? FileManager.default.removeItem(at: partPath(f))
        forget([f.name])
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

    /// After an update that changes the model, the old files are dead weight and are removed. So are the
    /// files of a model the person replaced, which model.json lists until they are gone, and the finished
    /// download of a switch that never reached its swap (`inFlight` is the one being switched to right now).
    /// Files kept under an earlier name are renamed first, so they are never thrown away.
    static func pruneStale(keeping inFlight: String? = nil) {
        migrateLegacyNames()
        var gone = retiredNames
        var unswapped: [String] = []
        var c = active
        // A kept size whose files have gone (deleted by hand) is no longer listed.
        let stillHere = kept.filter(isDownloaded)
        if stillHere != kept { setKept(stillHere) }
        let keep = Set((files + keptFiles).map { $0.name.lowercased() })
        var changed = false
        if let retired = c.retired, !retired.isEmpty {
            gone += retired.filter { !keep.contains($0.lowercased()) }
            c.retired = nil
            changed = true
        }
        if let p = c.pending, p.lowercased() != inFlight?.lowercased() {
            // Only finished files go; a partial download is kept for the next try. A size in parts is noted by
            // its first part, and every part of it goes.
            let parts = tiers.first { $0.file?.name.lowercased() == p.lowercased() }?.files.map(\.name) ?? [p]
            unswapped += parts.filter { !keep.contains($0.lowercased()) }
            c.pending = nil
            changed = true
        }
        if changed { setActive(c) }
        let fm = FileManager.default
        for name in gone.flatMap({ [$0, $0 + ".part"] }) + unswapped {
            try? fm.removeItem(at: dir.appendingPathComponent(name))
        }
        forget(gone + unswapped)
    }

    static func total(of fs: [File]) -> Int64 { fs.reduce(0) { $0 + $1.bytes } }

    /// Bytes already on disk towards a download: verified files plus partial downloads.
    static func onDisk(of fs: [File]) -> Int64 {
        fs.reduce(0) { sum, f in
            if isVerified(f) { return sum + f.bytes }
            return sum + min(stamp(partPath(f))?.size ?? 0, f.bytes)
        }
    }

    static var totalBytes: Int64 { total(of: files) }
    static var bytesOnDisk: Int64 { onDisk(of: files) }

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

/// Downloads the files it is given (by default whatever ModelStore is missing), one after the other, into
/// `.part` files that a later attempt (or a later launch) picks up from. Every byte is fingerprinted as it
/// is written; a file that does not match is thrown away. Progress is reported about four times a second.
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
    private var plan: [ModelStore.File] = []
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

    /// `files` defaults to the active model and the speech model. A model being switched to is passed alone.
    func start(_ files: [ModelStore.File]? = nil) {
        queue.addOperation { [self] in
            guard !running else { return }
            running = true
            paused = false
            samples = []
            plan = files ?? ModelStore.files
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                              reason: "Downloading the Minimum model")
            let need = ModelStore.total(of: plan) - ModelStore.onDisk(of: plan)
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
        completedBefore = plan.filter(ModelStore.isVerified).reduce(0) { $0 + $1.bytes }
        guard let f = plan.first(where: { !ModelStore.isVerified($0) }) else {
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
            finish(.failed("The download didn't match the file it should be, so it was discarded. Try again."))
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
        onEvent?(.progress(Progress(done: completedBefore + fileDone, total: ModelStore.total(of: plan), bytesPerSecond: speed)))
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
