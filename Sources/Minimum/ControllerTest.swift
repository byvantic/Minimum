import AppKit
import CEngine

/// Developer check of the whole native side of "bring your own model", run from a terminal without a window.
///
///     MINIMUM_SUPPORT_DIR=/some/scratch/folder Minimum --wctest [--minimum-back]
///
/// It drives the same `WebController` the app uses, command by command as the page would send them, and listens to
/// every event it sends back: first launch with a model of its own, switching to another in Settings, and (with
/// `--minimum-back`, a 2.6 GB download) switching back to Minimum 1.0. The activation policy is `prohibited`, so
/// nothing appears on screen or in the Dock. Refuses to run without MINIMUM_SUPPORT_DIR.
enum ControllerTest {
    private static let lock = NSLock()
    private static var log: [(type: String, payload: [String: Any])] = []
    private static var controller: WebController!

    static func start(_ args: [String]) {
        guard ProcessInfo.processInfo.environment["MINIMUM_SUPPORT_DIR"]?.isEmpty == false else {
            print("Not run: set MINIMUM_SUPPORT_DIR to a scratch folder, so the real model and conversations are never touched."); exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        controller = WebController(engine: .shared)
        controller.onEvent = { type, payload in lock.lock(); log.append((type, payload)); lock.unlock() }
        // `--sizes T,M,L`: downloads each size of Minimum 1.0 in turn (the first from the setup screen, the rest as
        // switches in Settings), loads it and asks it something. Gigabytes each, so only on request.
        let sizes = args.firstIndex(of: "--sizes").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        DispatchQueue.global().async {
            if args.contains("--keep") { runKeep() }
            else if let sizes { runSizes(sizes.split(separator: ",").compactMap { ModelStore.Tier(rawValue: String($0)) }) }
            else { run(args.contains("--minimum-back")) }
            // As the app does on quit: a model still loaded when the process exits takes Metal down with it.
            Engine.shared.shutdown()
            exit(failures == 0 ? 0 : 1)
        }
        app.run()
    }

    private static var failures = 0
    private static func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   \(what)" : "  FAIL \(what)"); if !ok { failures += 1 } }

    private static func send(_ body: [String: Any]) { DispatchQueue.main.async { controller.handle(body) } }

    /// Waits for an event, newer than the last one this step looked at, that satisfies `where`.
    @discardableResult
    private static func wait(for type: String, timeout: Double = 120, where match: (([String: Any]) -> Bool)? = nil) -> [String: Any]? {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            lock.lock()
            let hit = log.firstIndex { $0.type == type && (match?($0.payload) ?? true) }
            let found = hit.map { log[$0].payload }
            if let hit { log.removeSubrange(0...hit) }
            lock.unlock()
            if let found { return found }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return nil
    }

    private static func forget() { lock.lock(); log.removeAll(); lock.unlock() }

    private static func files() -> String {
        ((try? FileManager.default.contentsOfDirectory(atPath: ModelStore.dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted().joined(separator: ", ")
    }

    private static func ask(_ question: String, level: String = "balanced") -> String {
        forget()
        send(["cmd": "generate", "id": "r\(Int.random(in: 0...9999))", "messages": [["role": "user", "content": question]], "thinking": level, "web": false])
        var text = ""
        let end = Date().addingTimeInterval(180)
        while Date() < end {
            lock.lock()
            let events = log; log.removeAll()
            lock.unlock()
            for e in events {
                if e.type == "delta" { text += e.payload["text"] as? String ?? "" }
                if e.type == "done" || e.type == "error" { return text }
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return text
    }

    private static func find(_ link: String) -> [String: Any]? {
        forget()
        send(["cmd": "findModel", "link": link])
        return wait(for: "modelFound", timeout: 30)
    }

    private static func runSizes(_ sizes: [ModelStore.Tier]) {
        mm_backend_init()
        Thread.sleep(forTimeInterval: 1.5)
        print("support folder:", ModelStore.supportDir.path)
        send(["cmd": "hello"])
        guard wait(for: "hello", timeout: 10) != nil else { return check(false, "hello") }
        for (i, t) in sizes.enumerated() {
            let spec = ModelStore.spec(t)
            print("\(t.name): \(spec.files.count) file(s), \(String(format: "%.2f GB", Double(spec.bytes) / 1e9))")
            forget()
            let t0 = Date()
            if i == 0 {
                send(["cmd": "setupStart", "tier": t.rawValue])
                check(wait(for: "setup", timeout: 3600) { $0["phase"] as? String == "ready" } != nil, "downloaded from the setup screen and checked")
                send(["cmd": "load"])
            } else {
                send(["cmd": "useTier", "tier": t.rawValue])
                let done = wait(for: "modelSwitch", timeout: 3600) { ["done", "error"].contains($0["phase"] as? String ?? "") }
                check(done?["phase"] as? String == "done" && done?["name"] as? String == t.name, "switched in Settings: \(done?["message"] ?? done?["name"] ?? "no answer")")
            }
            print(String(format: "   %.0f s", Date().timeIntervalSince(t0)))
            let loaded = wait(for: "loaded", timeout: 300)
            check(loaded != nil, "loads")
            let names = spec.files.map(\.name)
            check(files() == (names + ["Minimum Voice.bin", "model.json"]).sorted().joined(separator: ", "), "only this size is on disk: \(files())")
            let reply = ask("What is 17 times 3? Answer with the number.")
            let thought = reply.contains("</think>")
            check(reply.contains("51"), "answers: \(reply.suffix(80).replacingOccurrences(of: "\n", with: " "))")
            check(thought == spec.thinks, "thinks: \(thought), as its entry says (\(spec.thinks))")
        }
        print(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")
    }

    /// `--keep`: several sizes side by side. T from the setup screen, S downloaded only, an instant switch to S that
    /// keeps T, a switch back that deletes S, then deleting T as a kept size. About 4 GB.
    private static func runKeep() {
        mm_backend_init()
        Thread.sleep(forTimeInterval: 1.5)
        print("support folder:", ModelStore.supportDir.path)
        let T = "Minimum 1.0 T.gguf", S = "Minimum 1.0 S.gguf", rest = ["Minimum Voice.bin", "model.json"]
        func onDisk(_ names: [String], kept: Bool = false) -> String { (names + rest + (kept ? ["kept.json"] : [])).sorted().joined(separator: ", ") }
        func tiers() -> [[String: Any]] {
            forget(); send(["cmd": "settings"])
            return wait(for: "settings", timeout: 5)?["tiers"] as? [[String: Any]] ?? []
        }
        func tag(_ id: String, _ key: String) -> Bool { tiers().first { $0["id"] as? String == id }?[key] as? Bool == true }
        send(["cmd": "hello"])
        guard wait(for: "hello", timeout: 10) != nil else { return check(false, "hello") }

        print("1. T from the setup screen")
        send(["cmd": "fetchTier", "tier": "S"])
        check(wait(for: "modelRefused", timeout: 5) != nil, "adding a size before the first model is refused")
        forget()
        send(["cmd": "setupStart", "tier": "T"])
        check(wait(for: "setup", timeout: 1800) { $0["phase"] as? String == "ready" } != nil, "T downloaded")
        send(["cmd": "load"])
        check(wait(for: "loaded", timeout: 300) != nil, "T loads")

        print("2. S downloaded only, T stays in use")
        forget()
        send(["cmd": "fetchTier", "tier": "S"])
        let fetched = wait(for: "modelSwitch", timeout: 1800) { ["fetched", "done", "error"].contains($0["phase"] as? String ?? "") }
        check(fetched?["phase"] as? String == "fetched", "S downloaded: \(fetched?["phase"] ?? "no answer") \(fetched?["message"] ?? "")")
        check(ModelStore.active.tier == .t && ModelStore.kept == [.s], "T still in use, S kept")
        check(files() == onDisk([S, T], kept: true), "both on disk: \(files())")
        check(tag("S", "downloaded") && tag("T", "active"), "Settings shows S downloaded, T in use")
        forget()
        send(["cmd": "fetchTier", "tier": "S"])
        check(wait(for: "modelRefused", timeout: 5) != nil, "downloading S again is refused")

        print("3. switch to S, keep T: no download")
        forget()
        let t0 = Date()
        send(["cmd": "useTier", "tier": "S", "mode": "keep"])
        let toS = wait(for: "modelSwitch", timeout: 120) { ["done", "error"].contains($0["phase"] as? String ?? "") }
        let secs = Date().timeIntervalSince(t0)
        check(toS?["phase"] as? String == "done" && !log.contains { $0.0 == "modelSwitch" && $0.1["phase"] as? String == "downloading" }, String(format: "switched without downloading (%.0f s)", secs))
        check(ModelStore.active.tier == .s && ModelStore.kept == [.t], "S in use, T kept")
        check(files() == onDisk([S, T], kept: true), "both still on disk: \(files())")
        check(wait(for: "loaded", timeout: 300) != nil && ask("What is 17 times 3? Answer with the number.").contains("51"), "S loads and answers")

        print("4. switch back to T, delete S")
        forget()
        send(["cmd": "useTier", "tier": "T", "mode": "replace"])
        let toT = wait(for: "modelSwitch", timeout: 120) { ["done", "error"].contains($0["phase"] as? String ?? "") }
        check(toT?["phase"] as? String == "done", "switched to T")
        Thread.sleep(forTimeInterval: 1)
        check(ModelStore.active.tier == .t && ModelStore.kept.isEmpty, "T in use, nothing kept")
        check(files() == onDisk([T]), "S deleted: \(files())")

        print("5. delete a kept size")
        forget()
        send(["cmd": "fetchTier", "tier": "S"])
        check(wait(for: "modelSwitch", timeout: 1800) { ["fetched", "error"].contains($0["phase"] as? String ?? "") }?["phase"] as? String == "fetched", "S downloaded again")
        forget()
        send(["cmd": "deleteTier", "tier": "T"])
        check(wait(for: "modelRefused", timeout: 5) != nil, "the size in use can't be deleted")
        forget()
        send(["cmd": "deleteTier", "tier": "S"])
        _ = wait(for: "settings", timeout: 5)
        check(files() == onDisk([T]) && ModelStore.kept.isEmpty, "S deleted, T untouched: \(files())")

        print("6. a kept size survives pruning, and Delete model removes everything")
        forget()
        send(["cmd": "fetchTier", "tier": "S"])
        _ = wait(for: "modelSwitch", timeout: 1800) { ["fetched", "error"].contains($0["phase"] as? String ?? "") }
        ModelStore.pruneStale()
        check(files() == onDisk([S, T], kept: true), "pruning keeps S: \(files())")
        forget()
        send(["cmd": "deleteModel"])
        Thread.sleep(forTimeInterval: 3)
        check(!files().contains(".gguf"), "no models left: \(files())")
        print(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")
    }

    private static func run(_ minimumBack: Bool) {
        mm_backend_init()
        Thread.sleep(forTimeInterval: 1.5)
        print("support folder:", ModelStore.supportDir.path)

        print("1. first launch")
        send(["cmd": "hello"])
        let hello = wait(for: "hello", timeout: 10)
        check(hello?["model"] as? String == "Minimum 1.0 S" && hello?["tier"] as? String == "S" && hello?["custom"] as? Bool == false && hello?["thinking"] as? Bool == true, "hello says Minimum 1.0 S, thinking")
        check((hello?["setup"] as? [String: Any])?["phase"] as? String == "needed", "setup is needed")

        print("2. links that can't be used")
        for (link, word) in [("openai-community/gpt2", "no GGUF"), ("nobody-xyz/does-not-exist-123", "find that model"), ("meta-llama/Llama-3.2-1B", "gated")] {
            let r = find(link)
            check(r?["ok"] as? Bool == false && (r?["message"] as? String)?.contains(word) == true, "\(link): \((r?["message"] as? String) ?? "no answer")")
        }

        print("3. first launch with a model of its own (a small one that doesn't think)")
        let found = find("https://huggingface.co/bartowski/SmolLM2-135M-Instruct-GGUF")
        let list = found?["files"] as? [[String: Any]] ?? []
        check(found?["ok"] as? Bool == true && list.count > 5 && list.first?["recommended"] as? Bool == true, "found \(list.count) files, the recommended one first (\(list.first?["quant"] ?? "?"))")
        guard let pick = list.first(where: { $0["quant"] as? String == "Q4_K_M" }) else { check(false, "a Q4_K_M file"); return }
        forget()
        send(["cmd": "useModel", "path": pick["path"] as Any])
        let chosen = wait(for: "model", timeout: 15)
        check(chosen?["custom"] as? Bool == true && chosen?["model"] as? String == "SmolLM2 135M Instruct", "the choice is made at once: \(chosen?["model"] ?? "?")")
        let ready = wait(for: "setup", timeout: 180) { $0["phase"] as? String == "ready" }
        check(ready != nil && ready?["custom"] as? Bool == true, "setup downloads the model and the speech model, then calls it ready")
        check(ModelStore.active.thinking == false, "it was checked, and does not think")
        print("   models folder:", files())

        print("4. it loads and answers, with no thinking block")
        send(["cmd": "load"])
        check(wait(for: "loaded", timeout: 60) != nil, "loaded")
        let reply = ask("Say hello in four words.")
        check(!reply.isEmpty && !reply.contains("<think>"), "reply without a thinking block: \(reply.prefix(80))")

        print("5. settings")
        forget()
        send(["cmd": "settings"])
        let s = wait(for: "settings", timeout: 5)
        check(s?["custom"] as? Bool == true && s?["modelName"] as? String == "SmolLM2 135M Instruct" && s?["repo"] as? String == "bartowski/SmolLM2-135M-Instruct-GGUF", "settings name the model and its repository")
        check(((s?["tiers"] as? [[String: Any]])?.first { $0["id"] as? String == "S" }?["bytes"] as? Int64) == 2_631_774_272 && s?["modelReady"] as? Bool == true, "settings know Minimum 1.0 S's size and that this is ready")

        print("6. replacing it with another model in Settings (one that thinks)")
        let found2 = find("unsloth/Qwen3-0.6B-GGUF")
        guard let pick2 = (found2?["files"] as? [[String: Any]])?.first(where: { $0["quant"] as? String == "Q4_K_M" }) else { check(false, "a Q4_K_M file"); return }
        forget()
        send(["cmd": "useModel", "path": pick2["path"] as Any])
        check(wait(for: "modelSwitch", timeout: 30) { $0["phase"] as? String == "downloading" } != nil, "downloads beside the old model")
        print("   models folder during the download:", files())
        let choiceFile = ModelStore.dir.appendingPathComponent("model.json")
        check(((try? String(contentsOf: choiceFile, encoding: .utf8)) ?? "").contains("\"pending\" : \"Qwen3-0.6B-Q4_K_M.gguf\""), "model.json notes the file being switched to")
        let done = wait(for: "modelSwitch", timeout: 180) { $0["phase"] as? String == "done" }
        check(done?["name"] as? String == "Qwen3 0.6B", "switch done: \(done?["name"] ?? "?")")
        check(!((try? String(contentsOf: choiceFile, encoding: .utf8)) ?? "").contains("pending"), "and drops the note once it is the model")
        check(files().contains("SmolLM2") == false && files().contains("Qwen3-0.6B-Q4_K_M.gguf"), "the old model is deleted: \(files())")
        check(wait(for: "loaded", timeout: 60) != nil, "the new model loads by itself")
        let thinking = ask("What is 17 times 3?")
        check(thinking.contains("</think>"), "reply with a thinking block: \(thinking.suffix(60).replacingOccurrences(of: "\n", with: " "))")

        if minimumBack {
            print("7. back to Minimum 1.0 (downloads 2.6 GB)")
            forget()
            send(["cmd": "useTier", "tier": "S"])
            check(wait(for: "modelSwitch", timeout: 30) { $0["phase"] as? String == "downloading" } != nil, "downloads Minimum 1.0")
            let back = wait(for: "modelSwitch", timeout: 1500) { $0["phase"] as? String == "done" }
            check(back?["name"] as? String == "Minimum 1.0 S", "switch done: \(back?["name"] ?? "?")")
            check(files().contains("Qwen3") == false && files().contains("Minimum 1.0 S.gguf"), "the model it replaced is deleted: \(files())")
            check(wait(for: "loaded", timeout: 60) != nil, "Minimum 1.0 loads")
            let ours = ask("What is 17 times 3?")
            check(ours.contains("</think>") && ours.contains("We need to"), "Minimum 1.0 thinks the way it always has: \(ours.prefix(60).replacingOccurrences(of: "\n", with: " "))")
            print("   model.json:", (try? String(contentsOf: ModelStore.dir.appendingPathComponent("model.json"), encoding: .utf8)) ?? "")
        }

        print("8. delete the model")
        send(["cmd": "deleteModel"])
        let gone = wait(for: "setup", timeout: 30) { $0["phase"] as? String == "needed" }
        check(gone != nil, "the setup screen is offered again")
        check(files() == "model.json" || files().isEmpty, "nothing but the choice is left: \(files())")
        print("9. what is written about Minimum 1.0")
        var mine = ModelStore.Choice.minimum
        mine.retired = ["old.gguf"]
        ModelStore.setActive(mine)
        let url = ModelStore.dir.appendingPathComponent("model.json")
        let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        check(["repo", "remote", "commit", "sha256", "bytes", "mradermacher"].allSatisfy { !raw.contains($0) }, "no source is recorded: \(raw.replacingOccurrences(of: "\n", with: " "))")
        let back = (try? JSONDecoder().decode(ModelStore.Choice.self, from: Data(contentsOf: url)))
        check(back == mine, "and it reads back as the built-in choice, with its leftovers list")
        try? FileManager.default.removeItem(at: url)

        print("10. a finished download that was never swapped in")
        let orphan = ModelStore.dir.appendingPathComponent("Orphan.gguf")
        let partial = ModelStore.dir.appendingPathComponent("Orphan.gguf.part")
        try? Data("x".utf8).write(to: orphan)
        try? Data("x".utf8).write(to: partial)
        ModelStore.setPending("Orphan.gguf")
        ModelStore.pruneStale(keeping: "Orphan.gguf")
        check(FileManager.default.fileExists(atPath: orphan.path), "a switch still running keeps its file")
        ModelStore.pruneStale()
        check(!FileManager.default.fileExists(atPath: orphan.path) && FileManager.default.fileExists(atPath: partial.path) && ModelStore.active.pending == nil,
              "at the next launch the finished file goes and the partial download stays")
        try? FileManager.default.removeItem(at: partial)
        try? FileManager.default.removeItem(at: url)

        print("11. an install from before the sizes (1.0, 1.1)")
        let old = Data(#"{"file":"Minimum 1.0.gguf","kind":"minimum","name":"Minimum 1.0","thinking":true}"#.utf8)
        let read = try? JSONDecoder().decode(ModelStore.Choice.self, from: old)
        check(read?.tier == .s && read?.file == "Minimum 1.0 S.gguf" && read?.name == "Minimum 1.0 S", "its model.json reads as Minimum 1.0 S")
        // A stand-in for the 2.6 GB file under its old name (sparse, so it takes no space), with its fingerprint record.
        let sFile = ModelStore.minimumFile
        let legacy = ModelStore.File(name: "Minimum 1.0.gguf", remote: sFile.remote, repo: sFile.repo, commit: sFile.commit, bytes: sFile.bytes, sha256: sFile.sha256)
        FileManager.default.createFile(atPath: ModelStore.path(legacy).path, contents: nil)
        if let h = try? FileHandle(forWritingTo: ModelStore.path(legacy)) { try? h.truncate(atOffset: UInt64(sFile.bytes)); try? h.close() }
        ModelStore.markVerified(legacy)
        ModelStore.setActive(read ?? .minimum)
        ModelStore.migrateLegacyNames()
        check(files() == "Minimum 1.0 S.gguf, model.json" && ModelStore.isVerified(sFile), "the file is renamed and stays verified, no download: \(files())")
        ModelStore.remove(sFile)
        try? FileManager.default.removeItem(at: url)
        let gb = { (n: UInt64) in n << 30 }
        let ladder: [(UInt64, ModelStore.Tier)] = [(8, .t), (16, .s), (18, .s), (24, .m), (32, .l), (36, .l), (48, .l), (64, .l), (96, .l), (128, .xl), (192, .xl)]
        let wrong = ladder.filter { ModelStore.suggestedTier(memory: gb($0.0)) != $0.1 }
        check(wrong.isEmpty, "suggested sizes with room to spare: T 8, S 16, M 24, L 32–96, XL 128 GB\(wrong.isEmpty ? "" : " (wrong at \(wrong.map(\.0)))")")
        let reach: [(UInt64, String)] = [(8, "T S"), (16, "T S M"), (24, "T S M L"), (32, "T S M L"), (36, "T S M L"), (48, "T S M L XL"), (64, "T S M L XL"), (96, "T S M L XL"), (128, "T S M L XL")]
        let off = reach.filter { r in ModelStore.Tier.allCases.filter { ModelStore.allowed($0, memory: gb(r.0)) }.map(\.rawValue).joined(separator: " ") != r.1 }
        check(off.isEmpty, "choosable: the suggested size and one up, at most half the memory (8 GB: T S; 24 GB: up to L); every size from 48 GB\(off.isEmpty ? "" : " (wrong at \(off.map(\.0)))")")
        check(ModelStore.Tier.allCases.map(\.rawValue) == ["T", "S", "M", "L", "XL"] && ModelStore.Tier.t.fileName == "Minimum 1.0 T.gguf", "five sizes, smallest first, named by size")
        check(ModelStore.spec(.xl).files.map(\.name) == ["Minimum 1.0 XL-00001-of-00002.gguf", "Minimum 1.0 XL-00002-of-00002.gguf"]
              && ModelStore.Choice.builtIn(.xl)?.bytes == 35_430_220_256, "XL is kept in two parts llama.cpp can find, 35.4 GB in all")
        let m = ModelStore.spec(.m).file == nil ? ModelStore.Tier.s : .m
        check(ModelStore.suggestedTier(memory: gb(24)) == m, "a 24 GB Mac is offered \(m.rawValue)")

        print(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")
    }
}
