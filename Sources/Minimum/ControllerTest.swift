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
        DispatchQueue.global().async { run(args.contains("--minimum-back")); exit(failures == 0 ? 0 : 1) }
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

    private static func run(_ minimumBack: Bool) {
        mm_backend_init()
        Thread.sleep(forTimeInterval: 1.5)
        print("support folder:", ModelStore.supportDir.path)

        print("1. first launch")
        send(["cmd": "hello"])
        let hello = wait(for: "hello", timeout: 10)
        check(hello?["model"] as? String == "Minimum 1.0" && hello?["custom"] as? Bool == false && hello?["thinking"] as? Bool == true, "hello says Minimum 1.0, thinking")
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
        check(s?["minimumBytes"] as? Int64 == 2_631_774_272 && s?["modelReady"] as? Bool == true, "settings know Minimum 1.0's size and that this is ready")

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
            send(["cmd": "useMinimum"])
            check(wait(for: "modelSwitch", timeout: 30) { $0["phase"] as? String == "downloading" } != nil, "downloads Minimum 1.0")
            let back = wait(for: "modelSwitch", timeout: 1500) { $0["phase"] as? String == "done" }
            check(back?["name"] as? String == "Minimum 1.0", "switch done: \(back?["name"] ?? "?")")
            check(files().contains("Qwen3") == false && files().contains("Minimum 1.0.gguf"), "the model it replaced is deleted: \(files())")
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

        print(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")
    }
}
