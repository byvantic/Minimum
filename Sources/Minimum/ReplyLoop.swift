import Foundation

/// How hard the model thinks, from the prompt bar's Instant, Balanced and Ultra.
struct ThinkingLevel {
    /// Thinking tokens allowed before the engine closes the block itself. 0 skips thinking.
    let budget: Int
    /// Words the engine writes at the start of the thinking (see Engine.generate).
    let opener: String
    let temperature: Float

    /// `thinks`: whether the model takes thinking at all; one that doesn't answers every level like Instant.
    /// `steered`: whether Balanced uses the opener, which was tuned for Minimum 1.0 and not for other models.
    init(_ name: String?, thinks: Bool = true, steered: Bool = true) {
        let n = thinks ? (name ?? "balanced") : "instant"
        budget = n == "instant" ? 0 : n == "ultra" ? 4096 : 1024
        // Balanced thinks briefly and to the point; Ultra is left to deliberate as long as it likes.
        opener = steered && n == "balanced" ? "We need to" : ""
        temperature = n == "instant" ? 0.7 : 0.6
    }
}

/// One assistant reply. With web access on, the model may stop to call a tool; the loop runs it and lets
/// the model carry on, so the person sees a single reply. With it off this is one plain pass.
///
/// The text handed to `onPiece` is what the person reads: one `<think>` block that runs across every round,
/// closed when the answer starts, then the answer. Tool calls and their results never appear in it.
/// `onPiece`, `onPhase` and `completion` are called from background queues.
final class ReplyLoop {
    enum Phase {
        case thinking
        case searching(tool: String, query: String)
    }

    /// Said with each result, not in the instructions: a model told up front to cite sources writes a "Sources:"
    /// line under answers that used none.
    private static let sourcesReminder = "\n\n(When you answer from this, end with a short \"Sources:\" line naming the sites you used.)"

    /// Characters per token the budgets below assume. English runs nearer four; pages, code and other languages nearer three.
    private static let charsPerToken = 2.8

    private let engine: Engine
    private let web: Bool
    private let level: ThinkingLevel
    private let maxTokens: Int
    /// Tool calls honoured in one reply; after the last one the model is told to answer.
    private let maxToolCalls: Int
    private let onPiece: (_ text: String, _ tokens: Int, _ decodeMs: Double) -> Void
    private let onPhase: (Phase) -> Void
    private let completion: (Result<Engine.Stats, Error>) -> Void
    /// Development hook (`--webtest`): the model's raw output each round and every tool result.
    var trace: ((String) -> Void)?

    private var messages: [(role: String, content: String)]
    private var stream = ReplyStream()
    /// Stats summed over the rounds: tokens and times add up; the prompt size is the last round's.
    private var total = Engine.Stats(promptTokens: 0, generatedTokens: 0, promptMs: 0, generateMs: 0, stopReason: 0)
    private var roundTokens = 0
    private var roundMs = 0.0
    private var roundRaw = ""
    private var stoppedForCall = false
    private var calls = 0
    private var lastLookupDone = false
    /// The model has been told once that its lookups are used up.
    private var toldToAnswer = false

    private let lock = NSLock()
    private var cancelled = false
    private var finished = false
    private var toolTask: Task<Void, Never>?

    init(engine: Engine, turns: [(role: String, content: String)], web: Bool, level: ThinkingLevel, maxTokens: Int = 8192, maxToolCalls: Int = 12,
         onPiece: @escaping (String, Int, Double) -> Void, onPhase: @escaping (Phase) -> Void,
         completion: @escaping (Result<Engine.Stats, Error>) -> Void) {
        self.engine = engine
        self.web = web
        self.level = level
        self.maxTokens = maxTokens
        self.maxToolCalls = maxToolCalls
        self.onPiece = onPiece
        self.onPhase = onPhase
        self.completion = completion
        messages = [(role: "system", content: SystemPrompt.text(web: web))] + turns
    }

    func start() {
        guard web else {
            engine.generate(messages: messages, temperature: level.temperature, maxTokens: maxTokens, thinkBudget: level.budget,
                            thinkOpener: level.opener, onPiece: onPiece, completion: completion)
            return
        }
        // A link in the question is opened first: whoever pastes one wants it read, and a small model
        // sometimes answers from memory instead of calling the tool.
        let asked = messages.last { $0.role == "user" }?.content ?? ""
        openPasted(WebTools.addresses(in: asked))
    }

    private func openPasted(_ addresses: [String]) {
        guard let first = addresses.first else { return round() }
        lookup(.fetch(first)) { [self] in
            if addresses.count > 1 { openPasted(Array(addresses.dropFirst())) } else { onPhase(.thinking); round() }
        }
    }

    /// Stops the reply wherever it is: mid-sentence, between rounds, or while a page is downloading.
    func cancel() {
        lock.lock()
        cancelled = true
        let task = toolTask
        lock.unlock()
        task?.cancel()
        engine.stop()
    }

    private var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    // MARK: - Rounds

    private func round() {
        guard !isCancelled else { return finish(.success(summary(stopReason: 1))) }
        // Unloaded while a lookup was running: the reply ends where it is, as it does when unloaded mid-sentence.
        guard calls == 0 || engine.state == .loaded else { return finish(.success(summary(stopReason: 1))) }
        let lead = stream.beginRound(thinking: level.budget > 0)
        if !lead.isEmpty { show(lead) }
        roundRaw = ""
        stoppedForCall = false
        engine.generate(messages: fitted(), temperature: level.temperature, maxTokens: maxTokens, thinkBudget: level.budget,
                        thinkOpener: level.opener, onPiece: { [self] piece, n, ms in
            roundTokens = n
            roundMs = ms
            if trace != nil { roundRaw += piece }
            let text = stream.feed(piece)
            if !text.isEmpty { show(text) }
            // A complete call ends the round at the next token; the model is waiting for its result.
            if stream.call != nil && !stoppedForCall { stoppedForCall = true; engine.stop() }
        }, completion: { [self] result in roundEnded(result) })
    }

    private func roundEnded(_ result: Result<Engine.Stats, Error>) {
        let s: Engine.Stats
        switch result {
        case .failure(let e): return finish(.failure(e))
        case .success(let stats): s = stats
        }
        let tail = stream.endRound()
        if !tail.isEmpty { show(tail) }
        total.promptTokens = s.promptTokens
        total.generatedTokens += s.generatedTokens
        total.promptMs += s.promptMs
        total.generateMs += s.generateMs
        total.firstTokenMs += s.firstTokenMs
        roundTokens = 0
        roundMs = 0
        trace?("model wrote (stop \(s.stopReason)):\n\(roundRaw)")

        let stopped = isCancelled
        if !stopped, let body = stream.takeCall() {
            if !lastLookupDone { return lookup(WebTools.parse(body)) { [self] in onPhase(.thinking); round() } }
            // A call after the last lookup: say so once, so the reply doesn't end with no answer.
            if !toldToAnswer {
                toldToAnswer = true
                messages.append((role: "assistant", content: "<tool_call>\(body)</tool_call>"))
                messages.append((role: "user", content: "<tool_response>\nNo lookups are left for this reply. Answer now in plain text from what you have, and say what you couldn't check.\n</tool_response>"))
                return round()
            }
            show(stream.giveUp("I couldn't finish looking that up. Try asking again."))
            return finish(.success(summary(stopReason: 0)))
        }
        let close = stopped ? "" : stream.finish()
        if !close.isEmpty { show(close) }
        // Our own stop at a tool call is not the person's stop.
        finish(.success(summary(stopReason: stopped ? 1 : stoppedForCall ? 0 : s.stopReason)))
    }

    // MARK: - Tools

    /// Runs one call and puts it into the conversation as the model's turn followed by its result.
    private func lookup(_ call: WebTools.Call, then next: @escaping () -> Void) {
        calls += 1
        let last = calls >= maxToolCalls
        if let l = call.label { onPhase(.searching(tool: l.tool, query: l.detail)) }
        messages.append((role: "assistant", content: call.markup))
        let task = Task { [self] in
            var result = await WebTools.run(call, pageChars: pageChars)
            // What came from the web must not read as the model's own control tokens (a forged turn).
            if case .invalid = call {} else { result = engine.defang(result) + Self.sourcesReminder }
            if last { result += "\n\nThat was your last lookup for this reply. Answer now from what you have." }
            trace?("tool result (\(result.count) chars):\n\(result.prefix(700))")
            guard !isCancelled else { return finish(.success(summary(stopReason: 1))) }
            messages.append((role: "user", content: "<tool_response>\n\(result)\n</tool_response>"))
            lastLookupDone = last
            next()
        }
        lock.lock()
        toolTask = task
        let stop = cancelled
        lock.unlock()
        if stop { task.cancel() }
    }

    /// The window the loaded model reads, in tokens (a model trained on less than 16K gets less).
    private var contextTokens: Int { engine.contextSize > 0 ? engine.contextSize : Engine.contextTokens }

    /// Room for the conversation in characters: all of the window but 4096 tokens, which the reply and the next result need.
    private var conversationChars: Int { Int(Double(max(contextTokens - 4096, 1024)) * Self.charsPerToken) }

    /// What one page may hand the model: half of what the window has left after the reply and the instructions,
    /// at most the usual 8000 characters.
    private var pageChars: Int {
        min(WebTools.pageLimit, max(1500, Int(Double(max(contextTokens - 2048 - 700, 0)) * Self.charsPerToken / 2)))
    }

    /// The conversation for the next round. Old tool results are shrunk, oldest first, once the lookups
    /// would crowd out the context; the question and the model's own turns stay.
    private func fitted() -> [(role: String, content: String)] {
        var m = messages
        var size = m.reduce(0) { $0 + $1.content.utf8.count }
        let budget = conversationChars
        let stub = "<tool_response>\n[An earlier result was left out to save room.]\n</tool_response>"
        for i in m.indices.dropLast() where size > budget && m[i].role == "user" && m[i].content.hasPrefix("<tool_response>") {
            size -= m[i].content.utf8.count - stub.utf8.count
            m[i].content = stub
        }
        return m
    }

    // MARK: - Output

    private func show(_ text: String) {
        onPiece(text, total.generatedTokens + roundTokens, total.generateMs - total.firstTokenMs + roundMs)
    }

    private func summary(stopReason: Int) -> Engine.Stats {
        var s = total
        s.stopReason = stopReason
        return s
    }

    private func finish(_ result: Result<Engine.Stats, Error>) {
        lock.lock()
        let already = finished
        finished = true
        toolTask = nil
        lock.unlock()
        if !already { completion(result) }
    }
}

/// Turns the model's raw output into what the person reads (see ReplyLoop) and spots its tool calls.
/// Text is classified as it streams, so a call is held back from the first `<`, never shown and then retracted.
private struct ReplyStream {
    private enum Mode {
        /// Inside the thinking. A later round's thinking, after the block was closed, is read but not shown.
        case think(visible: Bool)
        /// After the thinking, or at the start of a reply with none: the next word says call or answer.
        case gap
        case answer
        case call
        /// A reply that starts with `{` or a ```json fence may be a call written without its tags. Held back
        /// until it is clear whether it is one.
        case bare
        case done
    }

    private static let open = "<tool_call>"
    private static let close = "</tool_call>"

    private var mode = Mode.gap
    private var buffer = ""
    private var callBody = ""
    /// The `<think>` tag has been shown, and the `</think>` has not.
    private var thinkOpen = false
    private var thinkShown = false
    private var answered = false
    /// At the start of a round's thinking the engine's own `<think>` tag is dropped; this stream owns the block.
    private var atStart = false
    /// The text of a complete call, once the model has written one.
    private(set) var call: String?

    /// Returns text to show before the round's own output.
    mutating func beginRound(thinking: Bool) -> String {
        buffer = ""
        callBody = ""
        call = nil
        guard thinking else { mode = .gap; return "" }
        atStart = true
        if !thinkShown { thinkShown = true; thinkOpen = true; mode = .think(visible: true); return "<think>\n" }
        mode = .think(visible: thinkOpen)
        return thinkOpen ? "\n\n" : ""
    }

    mutating func feed(_ piece: String) -> String {
        buffer += piece
        var out = ""
        while step(&out) {}
        return out
    }

    /// The round is over: whatever was held back for a possible tag is now plain text.
    mutating func endRound() -> String {
        var out = ""
        switch mode {
        case .think(let visible):
            if visible { out = buffer.range(of: Self.open).map { String(buffer[..<$0.lowerBound]) } ?? buffer }
        case .answer:
            out = buffer
            if !out.trimmed.isEmpty { answered = true }
        case .call:
            // A call that ends the turn without its closing tag is still read.
            let body = callBody + buffer
            if call == nil, !body.trimmed.isEmpty { call = body }
        case .bare:
            if Self.isBareCall(Self.unfenced(callBody)) { call = Self.unfenced(callBody) }
            else { startAnswer(&out); out += callBody }
        case .gap, .done:
            break
        }
        buffer = ""
        return out
    }

    mutating func takeCall() -> String? {
        defer { call = nil }
        return call
    }

    /// The model kept asking for lookups it was refused: closes the thinking and ends the reply with `line`.
    mutating func giveUp(_ line: String) -> String {
        var out = ""
        startAnswer(&out)
        return out + line
    }

    /// The reply is complete with no call pending: closes a thinking block that no answer closed.
    mutating func finish() -> String {
        guard thinkOpen else { return "" }
        if case .think = mode { return "" }          // stopped while still thinking
        thinkOpen = false
        return "\n</think>\n\n"
    }

    // MARK: -

    private mutating func step(_ out: inout String) -> Bool {
        switch mode {
        case .think(let visible): return thinking(&out, visible: visible)
        case .gap: return gap(&out)
        case .answer: return answering(&out)
        case .call:
            callBody += buffer
            buffer = ""
            if let r = callBody.range(of: Self.close) {
                call = String(callBody[..<r.lowerBound])
                mode = .done
            }
            return false
        case .bare:
            callBody += buffer
            buffer = ""
            if "```json".hasPrefix(callBody.trimmed) { return false }       // the fence is still arriving
            let body = Self.unfenced(callBody)
            if Self.isBareCall(body) {
                if body.hasSuffix("}"), (try? JSONSerialization.jsonObject(with: Data(body.utf8))) != nil {
                    call = body
                    mode = .done
                }
            } else if body.count > 120 || (!body.isEmpty && !body.hasPrefix("{")) {
                startAnswer(&out)
                out += callBody
                answered = true
                mode = .answer
            }
            return false
        case .done:
            buffer = ""
            return false
        }
    }

    private mutating func thinking(_ out: inout String, visible: Bool) -> Bool {
        if atStart {
            let t = buffer.drop(while: \.isWhitespace)
            if t.isEmpty { return false }
            if t.hasPrefix("<think>") { buffer = String(t.dropFirst(7)); atStart = false; return true }
            if "<think>".hasPrefix(t) { return false }        // may still become the tag
            atStart = false
        }
        let end = buffer.range(of: "</think>")
        // A tool call written inside the thinking is not a call. It is cut out, markup and all.
        if let call = buffer.range(of: Self.open), end == nil || call.lowerBound < end!.lowerBound {
            if let stop = buffer.range(of: Self.close, range: call.upperBound..<buffer.endIndex)?.upperBound ?? end?.lowerBound {
                buffer.removeSubrange(call.lowerBound..<stop)
                return true
            }
            if visible { out += buffer[..<call.lowerBound] }
            buffer = String(buffer[call.lowerBound...])
            return false
        }
        if let end {
            if visible { out += buffer[..<end.lowerBound] }
            buffer = String(buffer[end.upperBound...])
            mode = .gap
            return true
        }
        let cut = buffer.index(buffer.endIndex, offsetBy: -Self.partialTail(buffer, ["</think>", Self.open]))
        if visible { out += buffer[..<cut] }
        buffer = String(buffer[cut...])
        return false
    }

    private mutating func gap(_ out: inout String) -> Bool {
        let t = buffer.drop(while: \.isWhitespace)
        if t.isEmpty { return false }
        if t.hasPrefix(Self.open) {
            buffer = String(t.dropFirst(Self.open.count))
            callBody = ""
            mode = .call
            return true
        }
        if Self.open.hasPrefix(t) { return false }            // may still become a call
        if t.hasPrefix("{") || t.hasPrefix("```json") || "```json".hasPrefix(t) {
            buffer = String(t)
            callBody = ""
            mode = .bare
            return true
        }
        buffer = String(t)
        startAnswer(&out)
        mode = .answer
        return true
    }

    /// The answer begins: the thinking block is closed, and a line is left after anything shown before a lookup.
    private mutating func startAnswer(_ out: inout String) {
        if thinkOpen { out += "\n</think>\n\n"; thinkOpen = false }
        if answered { out += "\n\n" }
    }

    /// The JSON of a call written bare or in a ```json fence, without the fence.
    private static func unfenced(_ s: String) -> String {
        var t = s.trimmed
        if t.hasPrefix("```") {
            guard let nl = t.firstIndex(of: "\n") else { return "" }
            t = String(t[t.index(after: nl)...])
        }
        if t.hasSuffix("```") { t = String(t.dropLast(3)) }
        return t.trimmed
    }

    /// A call by name, or just its argument (`{"query": ...}`), which says enough to tell the tool.
    private static func isBareCall(_ s: String) -> Bool {
        s.range(of: #"^\{\s*("name"\s*:\s*"(web_search|fetch_page)"|"(query|url)"\s*:)"#, options: .regularExpression) != nil
    }

    private mutating func answering(_ out: inout String) -> Bool {
        if let call = buffer.range(of: Self.open) {
            out += buffer[..<call.lowerBound]
            if !out.trimmed.isEmpty { answered = true }
            callBody = ""
            buffer = String(buffer[call.upperBound...])
            mode = .call
            return true
        }
        let cut = buffer.index(buffer.endIndex, offsetBy: -Self.partialTail(buffer, [Self.open]))
        out += buffer[..<cut]
        if !out.trimmed.isEmpty { answered = true }
        buffer = String(buffer[cut...])
        return false
    }

    /// How many characters at the end of `s` could be the start of one of `tags`.
    private static func partialTail(_ s: String, _ tags: [String]) -> Int {
        var best = 0
        for tag in tags {
            for k in stride(from: min(tag.count - 1, s.count), to: best, by: -1) where s.hasSuffix(String(tag.prefix(k))) {
                best = k
                break
            }
        }
        return best
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
