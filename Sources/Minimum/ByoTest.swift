import Foundation
import CEngine

/// Developer check of "bring your own model", run from a terminal without opening the app.
///
///     MINIMUM_SUPPORT_DIR=/some/scratch/folder Minimum --byotest <link> [--file name] [--ask "question"] [--level instant|balanced|ultra]
///     MINIMUM_SUPPORT_DIR=/some/scratch/folder Minimum --byotest /path/to/model.gguf
///
/// With a link it follows the path the app takes: find the model, list the files, download the chosen one with
/// progress, fingerprint it, check llama.cpp can run it, make it the active model, load it, answer one question
/// through the same `ReplyLoop` the app uses, unload, and print the resulting model.json. With a file on disk it
/// only checks whether Minimum can read and load that file. It refuses to run without MINIMUM_SUPPORT_DIR, so
/// it can never touch the models and conversations in the real Application Support folder.
enum ByoTest {
    static func start(_ args: [String]) {
        DispatchQueue.global().async { run(args); exit(0) }
    }

    private static func run(_ args: [String]) {
        func value(after flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        guard ProcessInfo.processInfo.environment["MINIMUM_SUPPORT_DIR"]?.isEmpty == false else {
            print("Not run: set MINIMUM_SUPPORT_DIR to a scratch folder, so the real model and conversations are never touched."); return
        }
        guard let link = value(after: "--byotest") else {
            print("Usage: Minimum --byotest <link or .gguf path> [--file name] [--ask \"question\"] [--level instant|balanced|ultra]"); return
        }
        mm_backend_init()
        print("support folder:", ModelStore.supportDir.path)
        if FileManager.default.fileExists(atPath: link) { return checkFile(link) }
        print("model before: \(describe(ModelStore.active))")

        // 1. Find the model.
        let sem = DispatchSemaphore(value: 0)
        var found: Result<HuggingFace.Resolution, Error> = .failure(HuggingFace.Failure("not run"))
        Task { do { found = .success(try await HuggingFace.resolve(link)) } catch { found = .failure(error) }; sem.signal() }
        sem.wait()
        guard case .success(let r) = found else {
            if case .failure(let e) = found { print("cannot use this link: \(e.localizedDescription)") }
            return
        }
        let suggested = HuggingFace.recommended(r.files)
        print("repository \(r.repo) at \(r.commit.prefix(12)): \(r.files.count) file(s) Minimum can run")
        for c in r.files {
            let fit = HuggingFace.fit(bytes: c.bytes)
            print(String(format: "  %@ %@  %@ %.0f MB%@%@", c == suggested ? "*" : " ", c.path, c.quant ?? "-", Double(c.bytes) / 1e6,
                         fit == .ok ? "" : "  [\(fit.rawValue)]", c == suggested ? "  (recommended)" : ""))
        }

        // 2. Choose a file: the one named on the command line, else the one the link pointed at, else the suggestion.
        let wanted = value(after: "--file")
        guard let pick = wanted.flatMap({ w in r.files.first { $0.path == w || $0.fileName.localizedCaseInsensitiveContains(w) } })
                ?? (wanted == nil ? (r.named ?? suggested ?? r.files.first) : nil) else { print("no file matches \(wanted ?? "")"); return }
        if HuggingFace.fit(bytes: pick.bytes) == .refuse { print("refused: \(HuggingFace.note(for: .refuse, bytes: pick.bytes) ?? "too large")"); return }
        let choice = HuggingFace.choice(pick, in: r, avoiding: [ModelStore.activeFile.name, Engine.speechFile] + ModelStore.tierFileNames)
        print("choosing \(pick.path) as \"\(choice.name)\" (saved as \(choice.file))")

        // 3. Download, fingerprint, check, swap in.
        let sw = ModelSwitch(engine: .shared)
        var outcome: String?
        var lastDecile = -1
        sw.onEvent = { e in
            switch e {
            case .progress(let p):
                let d = Int(Double(p.done) / Double(max(p.total, 1)) * 10)
                if d != lastDecile { lastDecile = d; print(String(format: "  downloading %3d%%  %.1f MB/s", d * 10, p.bytesPerSecond / 1e6)) }
            case .verifying: print("  checking the bytes already on disk")
            case .checking: print("  asking llama.cpp whether it can run this file")
            case .swapping: print("  swapping: unload the old model, make this one active, delete the old file")
            case .done, .fetched: outcome = "done"; sem.signal()
            case .failed(let m): outcome = "failed: \(m)"; sem.signal()
            case .paused: outcome = "paused"; sem.signal()
            }
        }
        if let why = sw.start(choice) { print("cannot start: \(why)"); return }
        sem.wait()
        print("switch \(outcome ?? "?")")
        guard outcome == "done" else { return listModels() }
        print("model after: \(describe(ModelStore.active))")
        print("model.json:\n\(modelJSON())")

        // 4. Load it and answer once, the way the app does.
        let engine = Engine.shared
        var loaded: Result<Double, Error> = .success(0)
        engine.load { loaded = $0; sem.signal() }
        sem.wait()
        guard case .success(let secs) = loaded else { if case .failure(let e) = loaded { print("load failed: \(e.localizedDescription)") }; return }
        print(String(format: "loaded in %.1f s · context %d · thinks: %@", secs, engine.contextSize, engine.thinks ? "yes" : "no"))
        let level = ThinkingLevel(value(after: "--level") ?? "balanced", thinks: engine.thinks, steered: ModelStore.active.steered)
        let question = value(after: "--ask") ?? "In one short sentence, what is a minimum?"
        let lock = NSLock()
        var shown = ""
        var result: Result<Engine.Stats, Error> = .success(Engine.Stats(promptTokens: 0, generatedTokens: 0, promptMs: 0, generateMs: 0, stopReason: 0))
        let loop = ReplyLoop(engine: engine, turns: [(role: "user", content: question)], web: false, level: level, maxTokens: 400,
                             onPiece: { t, _, _ in lock.lock(); shown += t; lock.unlock() }, onPhase: { _ in },
                             completion: { result = $0; sem.signal() })
        print("question: \(question)  (thinking budget \(level.budget))")
        loop.start()
        sem.wait()
        let parts = shown.components(separatedBy: "</think>")
        print("--- reply (\(parts.count > 1 ? "with" : "without") a thinking block) ---\n\((parts.last ?? shown).trimmingCharacters(in: .whitespacesAndNewlines))\n---")
        switch result {
        case .success(let s): print(String(format: "prompt %d tok · generated %d tok · %.1f tok/s · stop %d", s.promptTokens, s.generatedTokens, s.tokensPerSecond, s.stopReason))
        case .failure(let e): print("reply failed: \(e.localizedDescription)")
        }

        // 5. Unload, and show what is left on disk: one model, one speech model at most.
        engine.unload { sem.signal() }
        sem.wait()
        engine.shutdown()
        print("model.json:\n\(modelJSON())")
        listModels()
    }

    /// A model file on disk: can llama.cpp read it, and does it load?
    private static func checkFile(_ path: String) {
        let (info, failure) = Engine.inspect(path)
        if let info { print("readable · thinks: \(info.thinks ? "yes" : "no") · trained context \(info.context_train)") }
        else { print("not readable: \(failure ?? "?")") }
        let rc = mm_load(path, Int32(Engine.contextTokens))
        print("load code \(rc): \(rc == 0 ? "loaded" : Engine.loadFailure(rc, custom: true))")
        mm_unload()
    }

    private static func describe(_ c: ModelStore.Choice) -> String {
        "\(c.name) [\(c.kind.rawValue)] \(c.file) thinking=\(c.thinking.map(String.init) ?? "unknown")"
    }

    private static func modelJSON() -> String {
        (try? String(contentsOf: ModelStore.dir.appendingPathComponent("model.json"), encoding: .utf8)) ?? "(no model.json)"
    }

    private static func listModels() {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: ModelStore.dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        print("in the Models folder: \(names.isEmpty ? "(empty)" : names.joined(separator: ", "))")
    }
}
