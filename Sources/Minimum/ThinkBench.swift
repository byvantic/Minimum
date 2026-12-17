import Foundation
import CEngine

/// Developer tool, never reached from the app: `Minimum --thinkbench` measures how long the model
/// thinks before a conversation's first answer, under the shipped system prompt and trimmed variants.
enum ThinkBench {
    static let questions = [
        "What should I check before buying a used car?",
        "Give me three names for a quiet coffee shop.",
        "Draft a polite note declining a meeting.",
        "Explain how a transformer predicts the next word, simply.",
        "Explain, in two short paragraphs, why the sky is blue.",
        "hi",
    ]

    static let shortPrompt: String = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_AU"); f.dateFormat = "EEEE d MMMM yyyy"
        return """
        You are Minimum, a private AI that runs on this Mac, made by Vantic in Australia. Today is \(f.string(from: Date())). \
        You can't browse the web. Answer plainly and briefly in Australian English; use Markdown only when it helps. \
        Put code or a requested file in one fenced block whose first line is the language then a file name, like ```python hello.py. \
        If asked what model you are, you're Minimum, built by Vantic.
        """
    }()

    /// (name, system prompt, think prefix)
    static func variants() -> [(String, String?, String)] {
        let full = SystemPrompt.text()
        return [("shipped + opener", full, "We need to"), ("short", shortPrompt, ""), ("short + opener", shortPrompt, "We need to")]
    }

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        mm_backend_init()
        let e = Engine.shared
        let sem = DispatchSemaphore(value: 0)
        e.load { r in print("load:", r); sem.signal() }
        sem.wait()
        let rounds = Int(ProcessInfo.processInfo.environment["ROUNDS"] ?? "2") ?? 2
        for (name, system, prefix) in variants() {
            var thinkTokens: [Int] = [], thinkSecs: [Double] = []
            for q in questions {
                for _ in 0..<rounds {
                    var msgs: [(role: String, content: String)] = []
                    if let system { msgs.append(("system", system)) }
                    msgs.append(("user", q))
                    var text = "", closedAt = -1, tokens = 0
                    let t0 = Date(); var closedSecs = 0.0
                    e.generate(messages: msgs, temperature: 0.6, maxTokens: 1400, thinkBudget: 1024, thinkOpener: prefix, onPiece: { p, n, _ in
                        text += p; tokens = n
                        if closedAt < 0, text.contains("</think>") { closedAt = tokens; closedSecs = Date().timeIntervalSince(t0) }
                    }) { _ in sem.signal() }
                    sem.wait()
                    thinkTokens.append(max(closedAt, 0)); thinkSecs.append(closedSecs)
                    let think = text.components(separatedBy: "</think>").first ?? ""
                    print(String(format: "[%@] %4d think tok  %5.1fs  %@", name, closedAt, closedSecs, q))
                    if ProcessInfo.processInfo.environment["SHOW"] != nil {
                        print("    " + think.replacingOccurrences(of: "\n", with: " ").prefix(400))
                        let answer = text.components(separatedBy: "</think>").dropFirst().joined()
                        print("    ANSWER: " + answer.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ⏎ ").prefix(400))
                    }
                }
            }
            let mean = Double(thinkTokens.reduce(0, +)) / Double(thinkTokens.count)
            let sorted = thinkSecs.sorted()
            print(String(format: "== %@: mean %.0f think tokens, median %.1fs, worst %.1fs, hit budget %d/%d\n", name, mean,
                         sorted[sorted.count / 2], sorted.last ?? 0, thinkTokens.filter { $0 >= 1000 }.count, thinkTokens.count))
        }
        e.shutdown()
    }
}
