import Foundation
import CEngine

/// Owns the models and runs all inference off the main thread.
final class Engine {
    static let shared = Engine()

    enum State: String { case unloaded, loading, loaded, unloading }

    /// The names Minimum 1.0 and the speech model are kept under on this Mac (see ModelStore for where they come
    /// from). A model the person chose themselves keeps the name it was published under.
    static let modelFile = "Minimum 1.0.gguf"
    static let speechFile = "Minimum Voice.bin"
    static let modelName = "Minimum 1.0"
    static let quant = "Q4_K_S"
    /// The context window the model is loaded with (one place, used by `hello` and `mm_load`).
    static let contextTokens = 16384

    /// True inside a built Minimum.app. Source-tree fallbacks exist only for `swift run`.
    static let isPackaged = Bundle.main.bundlePath.hasSuffix(".app")

    private let llmQueue = DispatchQueue(label: "minimum.llm", qos: .userInitiated)
    private let sttQueue = DispatchQueue(label: "minimum.stt", qos: .userInitiated)
    private let stateLock = NSLock()
    private var _state: State = .unloaded
    private var shutDown = false
    private var unloadQueued = false
    /// Set while the model is being replaced, so no load can start in the gap between the old one going and the new one being chosen.
    private var loadsHeld = false
    private var activityCount = 0
    private var activity: NSObjectProtocol?

    var onState: ((State) -> Void)?

    var state: State {
        stateLock.lock(); defer { stateLock.unlock() }
        return _state
    }

    private var isShutDown: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return shutDown
    }

    private func set(_ s: State) {
        stateLock.lock(); _state = s; stateLock.unlock()
        onState?(s)
    }

    /// Keeps the Mac from napping or idle-sleeping the app while a load, reply or transcription runs,
    /// so the tokens-per-second figure stays honest when the window is in the background.
    private func withActivity<T>(_ reason: String, _ body: () -> T) -> T {
        stateLock.lock()
        activityCount += 1
        if activityCount == 1 { activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: reason) }
        stateLock.unlock()
        defer {
            stateLock.lock()
            activityCount -= 1
            if activityCount == 0, let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
            stateLock.unlock()
        }
        return body()
    }

    // MARK: - Model files (downloaded on first launch, see ModelStore)

    /// Only a copy that has passed its fingerprint check is ever handed to the engine.
    static func resource(_ name: String) -> String? { ModelStore.verifiedPath(named: name) }

    /// Whether the model that is active takes thinking levels. Read from the loaded model; before a load, from
    /// what was found when it was downloaded.
    var thinks: Bool { state == .loaded ? mm_supports_thinking() : ModelStore.active.thinks }

    /// What a failed `mm_load` means in plain words. A model the person chose is described as such: it may
    /// simply be one llama.cpp doesn't support yet.
    static func loadFailure(_ rc: Int32, custom: Bool) -> String {
        switch rc {
        case -9: return "Minimum is closing."
        case -2 where custom: return "This Mac doesn't have enough free memory to run this model."
        case -3 where custom: return "This model isn't supported yet: it has no chat format Minimum can read."
        case _ where custom: return "This model isn't supported yet."
        default: return "The model failed to load (code \(rc))."
        }
    }

    /// Reads a downloaded model's header without loading it. Nil when Minimum can't run it, with the reason.
    static func inspect(_ path: String) -> (info: mm_model_info?, failure: String?) {
        mm_backend_init()
        var info = mm_model_info()
        let rc = mm_inspect(path, &info)
        return rc == 0 ? (info, nil) : (nil, loadFailure(rc, custom: true))
    }

    // MARK: - Load / unload

    /// Completes with the load time in seconds. A completion of exactly 0 means there was nothing
    /// to do (already loaded or loading), so callers should not announce a fresh load.
    func load(completion: @escaping (Result<Double, Error>) -> Void) {
        guard !isShutDown else { completion(.failure(EngineError("Minimum is closing."))); return }
        stateLock.lock(); let held = loadsHeld; stateLock.unlock()
        guard !held else { completion(.failure(EngineError("Minimum is changing its model. Try again in a moment."))); return }
        guard state == .unloaded else { completion(.success(0)); return }
        set(.loading)
        llmQueue.async {
            self.withActivity("Loading the model") {
                let t0 = Date()
                let file = ModelStore.activeFile
                guard let path = ModelStore.verifiedPath(named: file.name) else {
                    self.set(.unloaded)
                    completion(.failure(EngineError("The model hasn't been downloaded yet.")))
                    return
                }
                let rc = mm_load(path, Int32(Engine.contextTokens))
                if rc == 0 {
                    // An unload requested during the load is queued behind this block and finishes the job.
                    if self.state != .unloading { self.set(.loaded) }
                    completion(.success(max(Date().timeIntervalSince(t0), 0.001)))
                } else {
                    self.set(.unloaded)
                    completion(.failure(EngineError(Engine.loadFailure(rc, custom: ModelStore.active.kind == .custom))))
                }
            }
        }
    }

    /// Unloads the model, runs `swap` (which changes which model is active and removes the old file) and leaves
    /// the engine unloaded. Loads are refused until it is done, so none can slip in between.
    func replaceModel(swap: @escaping () -> Void, completion: @escaping () -> Void) {
        stateLock.lock(); loadsHeld = true; stateLock.unlock()
        unload { [self] in
            llmQueue.async {
                swap()
                self.stateLock.lock(); self.loadsHeld = false; self.stateLock.unlock()
                completion()
            }
        }
    }

    func unload(completion: (() -> Void)? = nil) {
        stateLock.lock()
        let was = _state
        guard (was == .loaded || was == .loading) && !unloadQueued else {
            stateLock.unlock(); completion?(); return
        }
        unloadQueued = true
        if was == .loaded { _state = .unloading }
        stateLock.unlock()

        // Loaded: show "unloading" now and cut any running reply short.
        // Still loading: the serial queue runs this after the load, so the UI sees loading, loaded,
        // unloading, unloaded in order rather than a state that flickers back.
        if was == .loaded { mm_request_stop(); onState?(.unloading) }
        llmQueue.async {
            self.withActivity("Unloading the model") {
                if was == .loading && self.state == .loaded { self.set(.unloading) }
                mm_unload()
                self.stateLock.lock(); self.unloadQueued = false; self.stateLock.unlock()
                self.set(.unloaded)
            }
            // Unload really frees memory: the speech model goes too (it reloads on the next dictation).
            self.sttQueue.async { mw_unload() }
            completion?()
        }
    }

    /// Called on quit, from a background queue: frees both models. Safe to call twice.
    func shutdown() {
        stateLock.lock()
        if shutDown { stateLock.unlock(); return }
        shutDown = true
        stateLock.unlock()
        mm_shutdown()      // stops the reply, aborts a load or transcription, refuses new work
        mm_unload()
        mw_unload()
    }

    var contextSize: Int { Int(mm_context_size()) }

    /// `text` with anything the model would read as one of its own special tokens (chat markers, think and tool
    /// tags) broken up, so a web page can't forge a turn.
    func defang(_ text: String) -> String {
        guard let c = mm_defang(text) else { return text }
        defer { mm_free(c) }
        return String(cString: c)
    }

    // MARK: - Generation

    struct Stats {
        var promptTokens: Int, generatedTokens: Int
        var promptMs: Double, generateMs: Double, firstTokenMs: Double = 0
        var stopReason: Int
        /// Steady decode speed: the first token's warm-up is left out, as llama.cpp's own timings do.
        var tokensPerSecond: Double {
            let steady = generateMs - firstTokenMs
            if generatedTokens > 1 && steady > 0 { return Double(generatedTokens - 1) / (steady / 1000) }
            return generateMs > 0 ? Double(generatedTokens) / (generateMs / 1000) : 0
        }
    }

    private final class Sink {
        let onPiece: (String, Int, Double) -> Void
        init(_ f: @escaping (String, Int, Double) -> Void) { onPiece = f }
    }

    /// `thinkOpener`: words written at the start of the model's thinking. With any system prompt this
    /// model otherwise opens every reply with a long numbered "Thinking Process" that recites its
    /// instructions (a median 16 s on an M4 Pro); opening with "We need to" keeps it to a few lines (2 s).
    func generate(messages: [(role: String, content: String)], temperature: Float, maxTokens: Int, thinkBudget: Int = 1024,
                  thinkOpener: String = "",
                  onPiece: @escaping (_ text: String, _ tokens: Int, _ decodeMs: Double) -> Void,
                  completion: @escaping (Result<Stats, Error>) -> Void) {
        llmQueue.async {
            self.withActivity("Generating a reply") {
                guard !self.isShutDown else {
                    completion(.failure(EngineError("Minimum is closing."))); return
                }
                guard self.state == .loaded else {
                    completion(.failure(EngineError("Load the model first."))); return
                }

                let roles = messages.map { strdup($0.role) }
                let contents = messages.map { strdup($0.content) }
                defer { roles.forEach { free($0) }; contents.forEach { free($0) } }
                var rolePtrs = roles.map { UnsafePointer<CChar>($0) }
                var contentPtrs = contents.map { UnsafePointer<CChar>($0) }

                let sink = Sink(onPiece)
                let box = Unmanaged.passRetained(sink)
                defer { box.release() }

                // Set on the engine's own queue, so it always belongs to this reply and no other.
                mm_set_think_prefix(thinkOpener)
                var stats = mm_stats()
                let rc = rolePtrs.withUnsafeMutableBufferPointer { rp in
                    contentPtrs.withUnsafeMutableBufferPointer { cp in
                        mm_generate(rp.baseAddress, cp.baseAddress, Int32(messages.count),
                                    temperature, Int32(maxTokens), Int32(thinkBudget),
                                    { piece, len, n, ms, user in
                                        guard let piece, let user else { return }
                                        let s = String(decoding: Data(bytes: piece, count: Int(len)), as: UTF8.self)
                                        Unmanaged<Sink>.fromOpaque(user).takeUnretainedValue().onPiece(s, Int(n), ms)
                                    }, box.toOpaque(), &stats)
                    }
                }
                // A failure part-way keeps the text already streamed; the UI marks the reply as failed.
                if rc != 0 && stats.stop_reason != 1 {
                    let msg: String
                    switch rc {
                    case -4: msg = "That message is longer than the model can read at once."
                    case -5: msg = "The reply stopped early because generation failed."
                    case -9: msg = "Minimum is closing."
                    default: msg = "Generation failed (code \(rc))."
                    }
                    completion(.failure(EngineError(msg)))
                    return
                }
                completion(.success(Stats(promptTokens: Int(stats.prompt_tokens), generatedTokens: Int(stats.generated_tokens),
                                          promptMs: stats.prompt_ms, generateMs: stats.generate_ms,
                                          firstTokenMs: stats.first_token_ms,
                                          stopReason: Int(stats.stop_reason))))
            }
        }
    }

    func stop() { mm_request_stop() }

    // MARK: - Speech

    /// Loads the speech model ahead of the first dictation so the transcript doesn't wait for it.
    func preloadSpeech() {
        sttQueue.async {
            guard !self.isShutDown, !mw_is_loaded(), let p = Engine.resource(Engine.speechFile) else { return }
            _ = mw_load(p)
        }
    }

    /// Waits for queued speech work (used by the self test to measure memory after Unload).
    func flushSpeech() { sttQueue.sync {} }

    func transcribe(_ pcm: [Float], completion: @escaping (Result<String, Error>) -> Void) {
        sttQueue.async {
            self.withActivity("Transcribing speech") {
                guard !self.isShutDown else { completion(.failure(EngineError("Minimum is closing."))); return }
                if !mw_is_loaded() {
                    guard let p = Engine.resource(Engine.speechFile), mw_load(p) == 0 else {
                        completion(.failure(EngineError("The speech model failed to load."))); return
                    }
                }
                let text: String? = pcm.withUnsafeBufferPointer { buf in
                    guard let c = mw_transcribe(buf.baseAddress, Int32(buf.count)) else { return nil }
                    defer { mm_free(c) }
                    return String(cString: c)
                }
                if let text { completion(.success(text)) }
                else { completion(.failure(EngineError("Transcription failed."))) }
            }
        }
    }
}

struct EngineError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}
