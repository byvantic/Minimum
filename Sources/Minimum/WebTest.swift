import Foundation
import CEngine

/// Developer checks of web access, run from a terminal without opening the app.
///
///     Minimum --webtest "question" [--level instant|balanced|ultra] [--web off] [--trace] [--stop-after seconds] [--max-lookups n]
///     Minimum --webtool search|fetch "words or address"
///
/// `--webtest` loads the real model and sends the question through the same `ReplyLoop` the app uses,
/// printing each phase, the reply as the interface would receive it, and the figures. `--webtool` runs
/// one tool by itself, with no model.
enum WebTest {
    static func run(_ args: [String]) {
        func value(after flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        if let tool = value(after: "--webtool"), let text = args.firstIndex(of: tool).flatMap({ $0 + 1 < args.count ? args[$0 + 1] : nil }) {
            let done = DispatchSemaphore(value: 0)
            Task {
                print(await WebTools.run(tool == "fetch" ? .fetch(text) : .search(text)))
                done.signal()
            }
            done.wait()
            return
        }
        guard let question = value(after: "--webtest") else { print("Usage: Minimum --webtest \"question\" [--level instant|balanced|ultra] [--web off] [--trace] [--stop-after seconds] [--max-lookups n]"); return }
        reply(question, level: value(after: "--level") ?? "balanced", web: value(after: "--web") != "off",
              trace: args.contains("--trace"), stopAfter: value(after: "--stop-after").flatMap(Double.init),
              maxLookups: value(after: "--max-lookups").flatMap(Int.init) ?? 12)
    }

    private static func reply(_ question: String, level: String, web: Bool, trace: Bool, stopAfter: Double?, maxLookups: Int) {
        mm_backend_init()
        let engine = Engine.shared
        let sem = DispatchSemaphore(value: 0)
        var loaded: Result<Double, Error> = .success(0)
        engine.load { loaded = $0; sem.signal() }
        sem.wait()
        guard case .success(let seconds) = loaded else { print("load failed:", loaded); return }
        print(String(format: "model loaded in %.1f s · level %@ · web %@", seconds, level, web ? "on" : "off"))

        let t0 = Date()
        let stamp = { String(format: "[%5.1fs]", Date().timeIntervalSince(t0)) }
        let lock = NSLock()
        var shown = ""
        var outcome: Result<Engine.Stats, Error> = .success(Engine.Stats(promptTokens: 0, generatedTokens: 0, promptMs: 0, generateMs: 0, stopReason: 0))
        let loop = ReplyLoop(engine: engine, turns: [(role: "user", content: question)], web: web, level: ThinkingLevel(level), maxToolCalls: maxLookups,
                             onPiece: { text, _, _ in lock.lock(); shown += text; lock.unlock() },
                             onPhase: { phase in
            switch phase {
            case .thinking: print(stamp(), "phase: thinking")
            case .searching(let tool, let query): print(stamp(), "phase: searching · \(tool) · \(query)")
            }
        }, completion: { outcome = $0; sem.signal() })
        if trace { loop.trace = { print(stamp(), $0) } }
        print("question: \(question)")
        loop.start()
        // The Stop button: cancels wherever the reply is, including a search or page download.
        if let stopAfter { DispatchQueue.global().asyncAfter(deadline: .now() + stopAfter) { print(stamp(), "stop pressed"); loop.cancel() } }
        sem.wait()

        let parts = shown.components(separatedBy: "</think>")
        let thinking = parts.count > 1 ? parts[0].replacingOccurrences(of: "<think>", with: "").trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let answer = (parts.count > 1 ? parts.dropFirst().joined(separator: "</think>") : shown).trimmingCharacters(in: .whitespacesAndNewlines)
        print("\n--- thinking (\(thinking.count) chars) ---\n\(thinking.prefix(600))\n--- answer ---\n\(answer)\n---")
        switch outcome {
        case .success(let s):
            print(String(format: "%.1f s · prompt %d tok (last round) · generated %d tok · %.1f tok/s · stop %d",
                         Date().timeIntervalSince(t0), s.promptTokens, s.generatedTokens, s.tokensPerSecond, s.stopReason))
        case .failure(let e): print("failed:", e.localizedDescription)
        }
        let leaked = ["<tool_call", "</tool_call", "<tool_response", "tool_response>"].contains { shown.contains($0) }
        print("tool markup in what the interface receives: \(leaked ? "YES (bug)" : "none")")
        engine.unload { sem.signal() }
        sem.wait()
        engine.shutdown()
    }
}
