import Foundation

/// Finds a model on Hugging Face from whatever the person pasted: a repository link, a link to one file, or
/// `owner/repo`. Only the public API is used and Minimum never signs in, so gated and private models are
/// turned away with a plain reason. Everything it returns is pinned to one commit and carries the file's
/// SHA-256 fingerprint, so the downloader can resume and check it exactly as it does for Minimum 1.0.
enum HuggingFace {
    struct Failure: LocalizedError {
        let message: String
        init(_ m: String) { message = m }
        var errorDescription: String? { message }
    }

    /// One .gguf file a person can run.
    struct Candidate: Equatable {
        /// The file's path inside the repository.
        let path: String
        let bytes: Int64
        let sha256: String
        var fileName: String { (path as NSString).lastPathComponent }
        var quant: String? { HuggingFace.quant(in: fileName) }
    }

    struct Resolution {
        let repo: String
        let commit: String
        /// Runnable files, smallest first.
        let files: [Candidate]
        /// The file the link itself pointed at, if it did.
        let named: Candidate?
    }

    // MARK: - Reading a link

    struct Target: Equatable {
        var repo: String
        var revision: String?
        var file: String?
        /// `owner/repo:Q4_K_M`, the way other tools write it.
        var quant: String?
    }

    static func parse(_ raw: String) -> Target? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'<>")))
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("huggingface.co/") || lower.hasPrefix("www.huggingface.co/") || lower.hasPrefix("hf.co/") { text = "https://" + text }

        var parts: [String]
        if text.lowercased().hasPrefix("http") {
            guard let url = URL(string: text), let host = url.host?.lowercased(),
                  ["huggingface.co", "www.huggingface.co", "hf.co"].contains(host) else { return nil }
            parts = url.pathComponents.filter { $0 != "/" }
        } else {
            parts = text.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
            guard parts.count == 2 else { return nil }
        }
        guard parts.count >= 2 else { return nil }
        let word = #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#
        var repo = parts[1]
        var quant: String?
        if let colon = repo.firstIndex(of: ":") { quant = String(repo[repo.index(after: colon)...]); repo = String(repo[..<colon]) }
        guard parts[0].range(of: word, options: .regularExpression) != nil, repo.range(of: word, options: .regularExpression) != nil else { return nil }
        var t = Target(repo: "\(parts[0])/\(repo)", revision: nil, file: nil, quant: quant?.isEmpty == false ? quant : nil)
        // .../blob/<rev>/<file> and .../resolve/<rev>/<file> point at one file; .../tree/<rev> at a revision.
        if parts.count >= 4, ["blob", "resolve", "tree"].contains(parts[2]) {
            t.revision = parts[3]
            if parts[2] != "tree", parts.count > 4 { t.file = parts[4...].joined(separator: "/") }
        }
        return t
    }

    // MARK: - Asking Hugging Face

    static func resolve(_ link: String) async throws -> Resolution {
        guard let target = parse(link) else {
            throw Failure("That doesn't look like a Hugging Face link. Paste one like huggingface.co/owner/model, or just owner/model.")
        }
        if ["datasets", "spaces"].contains(target.repo.split(separator: "/").first.map(String.init) ?? "") {
            throw Failure("That link is a \(target.repo.hasPrefix("datasets") ? "dataset" : "Space"), not a model.")
        }
        let info = try await fetchInfo(target)
        let all = (info["siblings"] as? [[String: Any]]) ?? []
        // Gated models list their files but refuse the download without an account.
        if let gated = info["gated"], !(gated is NSNull), (gated as? Bool) != false {
            throw Failure("That model is gated: Hugging Face asks you to accept its terms and sign in first, and Minimum can't sign in. Look for a copy that isn't gated.")
        }
        guard let commit = info["sha"] as? String, !commit.isEmpty else { throw Failure("Hugging Face didn't say which version that is. Try again.") }

        var runnable: [Candidate] = []
        var splitCount = 0
        var ggufCount = 0
        for s in all {
            guard let path = s["rfilename"] as? String, path.lowercased().hasSuffix(".gguf") else { continue }
            ggufCount += 1
            if isProjector(path) { continue }
            if isSplit(path) { splitCount += 1; continue }
            // A model is always stored with Git LFS, which is also where its fingerprint comes from.
            guard let lfs = s["lfs"] as? [String: Any], let sha = lfs["sha256"] as? String,
                  let size = (lfs["size"] as? NSNumber)?.int64Value ?? (s["size"] as? NSNumber)?.int64Value, size > 0 else { continue }
            runnable.append(Candidate(path: path, bytes: size, sha256: sha))
        }
        runnable.sort { $0.bytes < $1.bytes }

        if let wanted = target.file {
            guard wanted.lowercased().hasSuffix(".gguf") else { throw Failure("That link isn't to a .gguf file. Minimum runs GGUF models.") }
            if isSplit(wanted) { throw Failure(splitMessage) }
            guard let c = runnable.first(where: { $0.path == wanted }) else { throw Failure("That file isn't in the repository.") }
            return Resolution(repo: target.repo, commit: commit, files: [c], named: c)
        }
        if runnable.isEmpty {
            if splitCount > 0 { throw Failure(splitMessage) }
            throw Failure(ggufCount > 0 ? "Minimum couldn't use any of the files in that repository."
                                        : "That repository has no GGUF files. Minimum runs GGUF models, so look for a repository with GGUF in its name.")
        }
        if let q = target.quant {
            guard let c = runnable.first(where: { $0.quant?.caseInsensitiveCompare(q) == .orderedSame }) else {
                throw Failure("That repository has no \(q) file.")
            }
            return Resolution(repo: target.repo, commit: commit, files: [c], named: c)
        }
        return Resolution(repo: target.repo, commit: commit, files: runnable, named: nil)
    }

    private static let splitMessage = "That model is split into several files, which Minimum doesn't support yet. Look for a version that is one file."

    /// Model info with every file's size and fingerprint, at the revision the link names (the latest by default).
    private static func fetchInfo(_ t: Target) async throws -> [String: Any] {
        let rev = (t.revision ?? "main").addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? "main"
        var req = URLRequest(url: URL(string: "https://huggingface.co/api/models/\(t.repo)/revision/\(rev)?blobs=true")!, timeoutInterval: 20)
        req.setValue("Minimum/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1")", forHTTPHeaderField: "User-Agent")
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch { throw Failure("Minimum couldn't reach Hugging Face. Check your connection and try again.") }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200:
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure("Hugging Face's answer didn't make sense. Try again.") }
            return json
        case 401, 403:
            // Hugging Face answers 401 for a repository that doesn't exist too, so as not to give private ones away.
            throw Failure("Minimum couldn't find that model. Check the link. If it's private, Minimum can't open it, because it doesn't sign in to Hugging Face.")
        case 404:
            throw Failure("Minimum couldn't find that on Hugging Face. Check the link.")
        case 429:
            throw Failure("Hugging Face is busy. Try again in a minute.")
        default:
            throw Failure("Hugging Face answered with error \(code). Try again in a moment.")
        }
    }

    // MARK: - File names

    /// `-00001-of-00004.gguf`: one piece of a model that is stored in parts.
    static func isSplit(_ path: String) -> Bool {
        path.range(of: #"-\d{5}-of-\d{5}\.gguf$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A vision projector (mmproj) is not a language model.
    static func isProjector(_ path: String) -> Bool { path.lowercased().contains("mmproj") }

    /// The rounding of the weights, from a file name: Q4_K_M, IQ4_XS, Q8_0, BF16 and so on.
    static func quant(in fileName: String) -> String? {
        let pattern = #"(?<![A-Za-z0-9])(i?q\d(?:_[A-Za-z0-9]+)*|bf16|f16|f32|mxfp4)(?![A-Za-z0-9])"#
        guard let r = fileName.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(fileName[r]).uppercased()
    }

    /// A tidy name for the interface: "Qwen3-0.6B-Q4_K_M.gguf" in "unsloth/Qwen3-0.6B-GGUF" is "Qwen3 0.6B".
    static func displayName(repo: String, file: String) -> String {
        func tidy(_ raw: String) -> String {
            var s = raw
            if s.lowercased().hasSuffix(".gguf") { s.removeLast(5) }
            if let q = quant(in: s), let r = s.range(of: q, options: [.caseInsensitive, .backwards]) { s.removeSubrange(r) }
            s = s.replacingOccurrences(of: #"[-_.]?(gguf|imatrix)\b"#, with: "", options: [.regularExpression, .caseInsensitive])
            s = s.replacingOccurrences(of: #"[-_]UD[-_ ]*$"#, with: "", options: [.regularExpression, .caseInsensitive])
            s = s.replacingOccurrences(of: #"[-_\s]+"#, with: " ", options: .regularExpression)
            // The name reaches the interface and the model's instructions, so it carries letters, digits and little else.
            s = s.replacingOccurrences(of: #"[^\p{L}\p{N} .+]"#, with: "", options: .regularExpression)
            return s.trimmingCharacters(in: CharacterSet(charactersIn: " -_."))
        }
        let generic: Set<String> = ["model", "ggml model", "ggml", "consolidated", "weights", "pytorch model"]
        let fromFile = tidy(file)
        let name = fromFile.count < 3 || generic.contains(fromFile.lowercased()) ? tidy(repo.split(separator: "/").last.map(String.init) ?? repo) : fromFile
        return name.count > 44 ? String(name.prefix(44)).trimmingCharacters(in: .whitespaces) : (name.isEmpty ? "Your model" : name)
    }

    // MARK: - Does it fit

    enum Fit: String { case ok, tight, refuse }

    /// Weights live in unified memory beside the conversation and every other app: above 60% of the Mac's memory
    /// is a squeeze, and above 85% it won't run at all.
    static func fit(bytes: Int64, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Fit {
        let m = Double(memory)
        return Double(bytes) > m * 0.85 ? .refuse : Double(bytes) > m * 0.60 ? .tight : .ok
    }

    static func note(for fit: Fit, bytes: Int64, memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> String? {
        let gb = { (b: Double) in String(format: "%.0f GB", (b / 1e9).rounded()) }
        switch fit {
        case .ok: return nil
        case .tight: return "Large for this Mac's \(gb(Double(memory))) of memory. It may run slowly."
        case .refuse: return "Too large for this Mac's \(gb(Double(memory))) of memory."
        }
    }

    /// The file to suggest: a 4-bit one if there is one that fits comfortably, else the nearest to it.
    static func recommended(_ files: [Candidate], memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> Candidate? {
        let fits = files.filter { fit(bytes: $0.bytes, memory: memory) == .ok }
        for q in ["Q4_K_M", "Q4_K_S", "IQ4_XS", "Q4_0", "Q4_1", "IQ4_NL", "Q5_K_M", "Q5_K_S", "Q3_K_M", "Q6_K", "Q8_0"] {
            if let c = fits.first(where: { $0.quant == q }) { return c }
        }
        return fits.first { ($0.quant ?? "").hasPrefix("Q4") || ($0.quant ?? "").hasPrefix("IQ4") } ?? fits.last
    }

    // MARK: - Making a choice

    /// The model.json entry for a file, named so it can sit beside whatever is installed now.
    static func choice(_ c: Candidate, in r: Resolution, avoiding taken: [String]) -> ModelStore.Choice {
        var local = c.fileName.replacingOccurrences(of: ":", with: "-")
        if local.hasPrefix(".") { local = "model" + local }
        if taken.contains(where: { $0.lowercased() == local.lowercased() }) {
            local = (local as NSString).deletingPathExtension + "-" + String(c.sha256.prefix(8)) + ".gguf"
        }
        return ModelStore.Choice(kind: .custom, repo: r.repo, commit: r.commit, remote: c.path, file: local,
                                 sha256: c.sha256, bytes: c.bytes, name: displayName(repo: r.repo, file: c.fileName), thinking: nil)
    }
}
