import AppKit
import WebKit
import UniformTypeIdentifiers
import Sparkle

/// Hosts the bundled React interface in a WKWebView. Files are served from inside the
/// app bundle through the `minimum://` scheme; nothing is fetched from the network.
private let debugEvents = ProcessInfo.processInfo.environment["MINIMUM_DEBUG"] != nil

final class WebController: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    private static let appURL = URL(string: "minimum://app/index.html")!

    let webView: WKWebView
    private let engine: Engine
    private let recorder = Recorder()
    /// The reply being written. Stop cancels it, which also stops a search or a page download in progress.
    private var activeReply: (id: String, loop: ReplyLoop)?
    private var lastLevelSent = Date.distantPast
    /// Bumped on every mic start, stop and cancel. A microphone-permission answer that arrives late
    /// (the system prompt takes focus, so the pill cancels first) is ignored instead of starting a ghost recording.
    private var micToken = 0
    /// Live dictation: while recording, the take so far is re-transcribed about every 0.8 s and sent
    /// as `partial`. One pass at a time; the final pass on stop replaces whatever was shown.
    private var partialTimer: Timer?
    private var partialBusy = false
    /// First-launch model download (the setup screen). Nil once the models are in place.
    private let downloader = ModelDownloader()
    /// Settings: replacing the model that is installed with another one, which keeps the old one running until the new one is ready.
    private let switcher: ModelSwitch
    /// What the last "Find model" turned up, so the file the person picks is looked up from it.
    private var found: HuggingFace.Resolution?
    private var adopting = false
    /// Sparkle's updater, handed over by the app delegate (Settings › Updates).
    var updater: SPUUpdater?
    private var autoLoaded = false
    private static let loadAtLaunchKey = "loadAtLaunch"

    init(engine: Engine) {
        self.engine = engine
        switcher = ModelSwitch(engine: engine)
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(BundleSchemeHandler(), forURLScheme: "minimum")
        let content = WKUserContentController()
        config.userContentController = content
        webView = MinimumWebView(frame: .zero, configuration: config)
        super.init()

        content.add(WeakHandler(self), name: "minimum")
        // Debug only: forward page errors and console.error/warn to stderr.
        if ProcessInfo.processInfo.environment["MINIMUM_DEBUG"] != nil {
            let js = """
            (function(){const post=(k,a)=>{try{window.webkit.messageHandlers.minimum.postMessage({cmd:'jslog',level:k,text:a.map(x=>x&&x.stack?x.stack:String(x)).join(' ')})}catch(e){}};
            ['error','warn'].forEach(k=>{const o=console[k];console[k]=function(...a){post(k,a);o.apply(console,a)}});
            window.addEventListener('error',e=>post('onerror',[e.message+' @'+e.filename+':'+e.lineno]));
            window.addEventListener('unhandledrejection',e=>post('rejection',[e.reason]));})();
            """
            content.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.allowsMagnification = false
        webView.isInspectable = debugEvents          // Web Inspector only for development runs
        webView.load(URLRequest(url: Self.appURL))

        engine.onState = { [weak self] s in self?.emit("state", ["llm": s.rawValue]) }
        downloader.onEvent = { [weak self] e in
            DispatchQueue.main.async { self?.setupEvent(e) }
        }
        // A reply being written is never cut short by a model swap: it waits for the reply to end.
        switcher.isBusy = { [weak self] in self?.activeReply != nil }
        switcher.onEvent = { [weak self] e in self?.switchEvent(e) }
        recorder.onLevel = { [weak self] level in
            guard let self else { return }
            let now = Date()
            if now.timeIntervalSince(self.lastLevelSent) < 0.05 { return }
            self.lastLevelSent = now
            self.emit("micLevel", ["level": level])
        }
        // The two-minute limit or a changed input device ends the take; transcribe what was captured.
        recorder.onAutoStop = { [weak self] in
            guard let self, self.recorder.isRecording else { return }
            self.micToken += 1
            self.finishRecording()
        }
    }

    /// Called on quit: stops a model download (the part already fetched stays for next time).
    func stopDownload() { downloader.cancelForQuit() }

    /// Called on quit: makes sure the microphone is released before the app goes away.
    func stopRecordingIfNeeded() {
        micToken += 1
        if recorder.isRecording { _ = recorder.stop() }
    }

    /// Opens the settings sheet (Minimum › Settings…, ⌘,).
    func openSettings() {
        webView.evaluateJavaScript("window.__minimumSettings && window.__minimumSettings()")
    }

    /// Asks the interface to open a new conversation (File menu, ⌘N).
    func newConversation() {
        let js = """
        (function(){var t=window.__minimumTest;
        if(t&&t.newChat){t.newChat()}
        else{window.dispatchEvent(new KeyboardEvent('keydown',{key:'n',metaKey:true,bubbles:true,cancelable:true}))}})();
        """
        webView.evaluateJavaScript(js)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let i = CommandLine.arguments.firstIndex(of: "--demo") else { return }
        let prompt = i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : "Give me three crisp tips for writing well."
        let json = String(data: try! JSONSerialization.data(withJSONObject: [prompt]), encoding: .utf8)!
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            webView.evaluateJavaScript("window.__minimumTest.load()")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            let level = CommandLine.arguments.firstIndex(of: "--level").flatMap { j in
                j + 1 < CommandLine.arguments.count ? CommandLine.arguments[j + 1] : nil } ?? "balanced"
            webView.evaluateJavaScript("window.__minimumTest.ask(\(json)[0], '\(level == "instant" || level == "ultra" ? level : "balanced")')")
        }
    }

    // The window only ever shows the bundled interface. A dropped file, a script-driven location change
    // or a stray link must not replace it; web links and mail links open in the user's own apps instead.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        switch url.scheme?.lowercased() {
        case "minimum":
            decisionHandler(.allow)
        case "about" where url.absoluteString == "about:blank":
            decisionHandler(.allow)
        case "http", "https", "mailto":
            if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            decisionHandler(.cancel)
        default:
            decisionHandler(.cancel)
        }
    }

    // If WebKit's content process is killed (memory pressure with the model resident), bring the
    // interface back instead of leaving a blank window. The page re-sends hello and loadChats on load.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        engine.stop()
        activeReply?.loop.cancel()
        stopRecordingIfNeeded()
        webView.load(URLRequest(url: Self.appURL))
    }

    // MARK: - Native → JS

    /// Download from a code block: a save sheet on the window, starting in Downloads with the block's file name.
    private func saveFile(id: String, name: String, content: String) {
        guard let window = webView.window else { emit("saved", ["id": id, "ok": false]); return }
        var clean = (name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "-")
        if clean.isEmpty || clean.hasPrefix(".") { clean = "snippet.txt" }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = clean
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url else { self?.emit("saved", ["id": id, "ok": false]); return }
            do {
                try content.write(to: url, atomically: true, encoding: .utf8)
                self?.emit("saved", ["id": id, "ok": true])
            } catch {
                FileHandle.standardError.write("save failed: \(error.localizedDescription)\n".data(using: .utf8)!)
                self?.emit("saved", ["id": id, "ok": false])
            }
        }
    }

    /// Development hook (`--wctest`): hears every event the page would, with no page needed.
    var onEvent: ((_ type: String, _ payload: [String: Any]) -> Void)?

    private func emit(_ type: String, _ payload: [String: Any]) {
        onEvent?(type, payload)
        var msg = payload
        msg["type"] = type
        guard let data = try? JSONSerialization.data(withJSONObject: msg),
              let json = String(data: data, encoding: .utf8) else { return }
        if debugEvents && type != "delta" && type != "micLevel" { FileHandle.standardError.write("event \(json.prefix(300))\n".data(using: .utf8)!) }
        let js = "window.__minimum && window.__minimum.receive(\(json));"
        if Thread.isMainThread { webView.evaluateJavaScript(js) }
        else { DispatchQueue.main.async { self.webView.evaluateJavaScript(js) } }
    }

    // MARK: - JS → Native

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        handle(body)
    }

    func handle(_ body: [String: Any]) {
        guard let cmd = body["cmd"] as? String else { return }
        switch cmd {
        case "drag":
            // Sent from mousedown on an empty part of the chrome row, while the button is still held.
            // AppKit's performDrag ignores a press that WebKit has already handled, so the window is
            // moved here directly: it follows the pointer until the button comes up.
            guard let w = webView.window, NSEvent.pressedMouseButtons & 1 == 1 else { break }
            let startMouse = NSEvent.mouseLocation
            let startOrigin = w.frame.origin
            w.trackEvents(matching: [.leftMouseDragged, .leftMouseUp], timeout: NSEvent.foreverDuration, mode: .eventTracking) { event, stop in
                guard let event, event.type == .leftMouseDragged else { stop.pointee = true; return }
                let now = NSEvent.mouseLocation
                var origin = NSPoint(x: startOrigin.x + now.x - startMouse.x, y: startOrigin.y + now.y - startMouse.y)
                // Keep the title row reachable below the menu bar, as a native drag does.
                if let screen = w.screen ?? NSScreen.main {
                    origin.y = min(origin.y, screen.visibleFrame.maxY - w.frame.height)
                }
                w.setFrameOrigin(origin)
            }
        case "zoom":
            webView.window?.performZoom(nil)
        case "jslog":
            FileHandle.standardError.write("js[\(body["level"] ?? "")] \(body["text"] ?? "")\n".data(using: .utf8)!)
        case "hello":
            if !downloader.running { ModelStore.pruneStale(keeping: switcher.target?.file) }
            var hello = modelInfo()
            hello["llm"] = engine.state.rawValue
            hello["context"] = Engine.contextTokens
            hello["setup"] = setupSnapshot()
            emit("hello", hello)
            adoptIfNeeded()
            vetChosenModel()
            // Settings › "Load when Minimum opens": once per launch, never on a page reload.
            let launchLoad = !autoLoaded && UserDefaults.standard.bool(forKey: Self.loadAtLaunchKey)
                && ModelStore.allReady && engine.state == .unloaded
            autoLoaded = true
            if launchLoad { handle(["cmd": "load"]) }
        case "settings":
            emitSettings()
        case "setLoadAtLaunch":
            UserDefaults.standard.set(body["on"] as? Bool ?? false, forKey: Self.loadAtLaunchKey)
            emitSettings()
        case "setAutoUpdates":
            updater?.automaticallyChecksForUpdates = body["on"] as? Bool ?? true
            emitSettings()
        case "checkUpdates":
            updater?.checkForUpdates()
        case "revealModel":
            NSWorkspace.shared.activateFileViewerSelecting([ModelStore.dir])
        case "deleteModel":
            deleteModel()
        case "setupStart":
            // The setup screen names the size it is downloading; a different one is chosen first.
            if let t = (body["tier"] as? String).flatMap(ModelStore.Tier.init(rawValue:)), ModelStore.active.tier != t {
                guard let c = ModelStore.Choice.builtIn(t) else { return emit("modelRefused", ["message": "\(t.name) isn't available yet."]) }
                if let why = ModelStore.refusal(t) { return emit("modelRefused", ["message": why]) }
                guard install(c, refuse: { self.emit("modelRefused", ["message": $0]) }) else { return }
            }
            downloader.start()
        case "setupPause":
            downloader.pause()
        case "findModel":
            findModel(body["link"] as? String ?? "")
        case "useModel":
            useModel(path: body["path"] as? String ?? "")
        case "useTier":
            useTier(body["tier"] as? String ?? "S", mode: (body["mode"] as? String).flatMap(ModelSwitch.Mode.init(rawValue:)) ?? .replace)
        case "fetchTier":
            useTier(body["tier"] as? String ?? "", mode: .fetch)
        case "deleteTier":
            deleteTier(body["tier"] as? String ?? "")
        case "cancelSwitch":
            switcher.cancel()
        case "load":
            engine.load { [weak self] result in
                guard let self else { return }
                switch result {
                case .success(let secs):
                    if secs > 0 {
                        self.noteThinking()
                        self.emit("loaded", ["seconds": secs, "context": self.engine.contextSize])
                    }
                    // 0 means it was already loaded or loading: just re-sync the interface with the truth.
                    else { self.emit("state", ["llm": self.engine.state.rawValue]) }
                case .failure(let e):
                    self.emit("error", ["message": e.localizedDescription])
                    // A model the person chose may be one that can't run here: say so where they can act on it.
                    if ModelStore.active.kind == .custom { self.emit("modelProblem", ["message": e.localizedDescription]) }
                }
            }
        case "unload":
            engine.unload()
        case "stop":
            engine.stop()
            activeReply?.loop.cancel()
        case "loadChats":
            emit("chats", ["data": ChatStore.load()])
        case "saveChats":
            if let data = body["data"] as? String { ChatStore.save(data) }
        case "generate":
            generate(body)
        case "title":
            title(body)
        case "saveFile":
            saveFile(id: body["id"] as? String ?? "", name: body["name"] as? String ?? "",
                     content: body["content"] as? String ?? "")
        case "micStart":
            micToken += 1
            let token = micToken
            Recorder.requestAccess { [weak self] ok in
                // Stopped or cancelled while the permission prompt was open: don't start now.
                guard let self, token == self.micToken else { return }
                guard ok else {
                    self.emit("micError", ["message": "Microphone access is off. Turn it on for Minimum in System Settings › Privacy & Security › Microphone."])
                    return
                }
                self.engine.preloadSpeech()
                do { try self.recorder.start(); self.emit("micState", ["recording": true]); self.startPartials(token: token) }
                catch { self.emit("micError", ["message": error.localizedDescription]) }
            }
        case "micStop":
            micToken += 1
            stopPartials()
            // Nothing was recording (the permission prompt was still open): just reset the pill.
            guard recorder.isRecording else { emit("micState", ["recording": false, "transcribing": false]); return }
            finishRecording()
        case "micCancel":
            micToken += 1
            stopPartials()
            _ = recorder.stop()
            emit("micState", ["recording": false])
        default: break
        }
    }

    // MARK: - Settings

    private func emitSettings() {
        let info = Bundle.main.infoDictionary ?? [:]
        let model = ModelStore.active
        var s: [String: Any] = [
            "version": info["CFBundleShortVersionString"] as? String ?? "",
            "build": info["CFBundleVersion"] as? String ?? "",
            "modelReady": ModelStore.allReady,
            "modelBytes": ModelStore.bytesOnDisk,
            "free": ModelStore.freeBytes,
            "modelName": model.name,
            "quant": model.quant,
            "custom": model.kind == .custom,
            "tier": model.tier?.rawValue ?? "",
            "tiers": tierList(),
            "memory": ModelStore.memory,
            // Everything Delete model frees: the model in use, kept sizes and the speech model.
            "allBytes": ModelStore.onDisk(of: ModelStore.files + ModelStore.keptFiles),
            "loadAtLaunch": UserDefaults.standard.bool(forKey: Self.loadAtLaunchKey),
            "autoUpdates": updater?.automaticallyChecksForUpdates ?? false,
            "canUpdate": updater != nil,
        ]
        if model.kind == .custom { s["repo"] = model.repo }
        if let d = updater?.lastUpdateCheckDate { s["lastCheck"] = d.timeIntervalSince1970 * 1000 }
        emit("settings", s)
    }

    /// Settings › Delete model: unloads it, removes the downloaded files (and any partial download),
    /// and sends the interface back to the setup screen. The app and the conversations stay.
    private func deleteModel() {
        downloader.pause()
        if let t = switcher.target { switcher.cancel(); ModelStore.remove(t) }
        stopRecordingIfNeeded()
        engine.unload { [weak self] in
            ModelStore.kept.forEach(ModelStore.removeTier)
            ModelStore.files.forEach(ModelStore.remove)
            ModelStore.pruneStale()
            DispatchQueue.main.async {
                guard let self else { return }
                self.emit("setup", self.setupSnapshot("needed"))
                self.emitSettings()
            }
        }
    }

    // MARK: - Setup (first-launch download)

    private func setupSnapshot(_ phase: String? = nil) -> [String: Any] {
        let ready = ModelStore.allReady
        let model = ModelStore.active
        // A model the person chose is not ready until it has been checked (see vetChosenModel).
        let vetting = ready && model.kind == .custom && model.thinking == nil
        return ["phase": phase ?? (vetting ? "verifying" : ready ? "ready" : downloader.running ? "downloading" : "needed"),
                "done": ModelStore.bytesOnDisk, "total": ModelStore.totalBytes, "free": ModelStore.freeBytes,
                "model": model.name, "custom": model.kind == .custom,
                "tier": model.tier?.rawValue ?? "", "tiers": tierList(), "memory": ModelStore.memory]
    }

    /// Model files of the right size that have no fingerprint record yet (copied in by hand, or the record
    /// was lost) are checked once instead of being downloaded again.
    private func adoptIfNeeded() {
        guard !ModelStore.allReady, !downloader.running, !adopting else { return }
        let candidates = ModelStore.files.filter { !ModelStore.isVerified($0) &&
            ((try? FileManager.default.attributesOfItem(atPath: ModelStore.path($0).path)[.size]) as? NSNumber)?.int64Value == $0.bytes }
        guard !candidates.isEmpty else { return }
        adopting = true
        emit("setup", setupSnapshot("verifying"))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = ModelStore.adoptUnverified { _ in }
            DispatchQueue.main.async {
                guard let self else { return }
                self.adopting = false
                self.emit("setup", self.setupSnapshot())
            }
        }
    }

    private func setupEvent(_ e: ModelDownloader.Event) {
        switch e {
        case .progress(let p):
            var s = setupSnapshot("downloading")
            s["done"] = p.done; s["total"] = p.total; s["speed"] = p.bytesPerSecond
            if let left = p.secondsLeft { s["eta"] = left }
            emit("setup", s)
        case .verifying:
            emit("setup", setupSnapshot("verifying"))
        case .paused:
            emit("setup", setupSnapshot("needed"))
        case .finished:
            emit("setup", setupSnapshot())
            vetChosenModel()
        case .failed(let message):
            var s = setupSnapshot("error")
            s["message"] = message
            emit("setup", s)
        }
    }

    private func startPartials(token: Int) {
        partialTimer?.invalidate()
        partialTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            guard let self, token == self.micToken, self.recorder.isRecording, !self.partialBusy else { return }
            let pcm = self.recorder.snapshot()
            guard pcm.count > 16_000 / 2, Recorder.containsSpeech(pcm) else { return }
            self.partialBusy = true
            self.engine.transcribe(pcm) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.partialBusy = false
                    // A pass that finishes after stop or cancel is dropped: the final transcript owns the text.
                    guard token == self.micToken, self.recorder.isRecording, case .success(let text) = result else { return }
                    self.emit("partial", ["text": text])
                }
            }
        }
    }

    private func stopPartials() {
        partialTimer?.invalidate()
        partialTimer = nil
    }

    /// Ends the take and sends it to whisper. Silence is never transcribed: whisper invents words for it.
    private func finishRecording() {
        stopPartials()
        let pcm = recorder.stop()
        emit("micState", ["recording": false, "transcribing": true])
        guard pcm.count > 16_000 / 4, Recorder.containsSpeech(pcm) else {
            emit("transcript", ["text": ""]); return
        }
        engine.transcribe(pcm) { [weak self] result in
            switch result {
            case .success(let text): self?.emit("transcript", ["text": text])
            case .failure(let e): self?.emit("micError", ["message": e.localizedDescription])
            }
        }
    }

    private func generate(_ body: [String: Any]) {
        guard let id = body["id"] as? String,
              let raw = body["messages"] as? [[String: Any]] else { return }
        // Only user and assistant turns are accepted from the UI; the system prompt is native-only.
        let turns = raw.compactMap { m -> (role: String, content: String)? in
            guard let r = m["role"] as? String, r == "user" || r == "assistant",
                  let c = m["content"] as? String else { return nil }
            return (r, c)
        }
        // Thinking level from the prompt bar. Instant skips thinking; Ultra may think four times longer.
        let level = ThinkingLevel(body["thinking"] as? String, thinks: engine.thinks, steered: ModelStore.active.steered)
        // The globe on this message: the model may search and open pages for this reply only.
        let web = body["web"] as? Bool ?? false

        // Pieces are coalesced and flushed ~30 times a second so the UI stays smooth.
        let buffer = PieceBuffer()
        let start = Date()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(33), repeating: .milliseconds(33))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            let (text, n, ms) = buffer.drain()
            guard !text.isEmpty else { return }
            self.emit("delta", ["id": id, "text": text, "tokens": n,
                                "tps": ms > 150 ? Double(max(0, n - 2)) / (ms / 1000) : 0])
        }
        timer.resume()

        let reply = ReplyLoop(engine: engine, turns: turns, web: web, level: level, onPiece: { piece, n, ms in
            buffer.append(piece, tokens: n, ms: ms)
        }, onPhase: { [weak self] phase in
            DispatchQueue.main.async {
                switch phase {
                case .thinking: self?.emit("phase", ["id": id, "phase": "thinking"])
                case .searching(let tool, let query): self?.emit("phase", ["id": id, "phase": "searching", "tool": tool, "query": query])
                }
            }
        }, completion: { [weak self] result in
            DispatchQueue.main.async {
                timer.cancel()
                let (text, n, _) = buffer.drain()
                guard let self else { return }
                if self.activeReply?.id == id { self.activeReply = nil }
                if !text.isEmpty { self.emit("delta", ["id": id, "text": text, "tokens": n, "tps": 0]) }
                switch result {
                case .success(let s):
                    self.emit("done", ["id": id, "promptTokens": s.promptTokens, "tokens": s.generatedTokens,
                                       "promptMs": s.promptMs, "generateMs": s.generateMs,
                                       "tps": s.tokensPerSecond, "stopReason": s.stopReason,
                                       "seconds": Date().timeIntervalSince(start)])
                case .failure(let e):
                    self.emit("error", ["id": id, "message": e.localizedDescription])
                }
            }
        })
        activeReply = (id, reply)
        reply.start()
    }
}

extension WebController {
    /// Names a new conversation in at most five words from its first question. Runs without thinking, after the reply.
    fileprivate func title(_ body: [String: Any]) {
        guard let chatId = body["chatId"] as? String, let text = body["text"] as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let question = String(text.prefix(1200))
        let messages: [(role: String, content: String)] = [
            ("system", "You name conversations. Reply with a title of two to five words in Title Case. No quotes, no emoji, no full stop, nothing else."),
            ("user", "Name a conversation that starts with this message:\n\n\(question)")
        ]
        let out = PieceBuffer()
        engine.generate(messages: messages, temperature: 0.3, maxTokens: 24, thinkBudget: 0, onPiece: { piece, n, ms in
            out.append(piece, tokens: n, ms: ms)
        }, completion: { [weak self] result in
            guard case .success = result else { return }
            let name = Self.cleanTitle(out.drain().0)
            guard !name.isEmpty else { return }
            DispatchQueue.main.async { self?.emit("title", ["chatId": chatId, "title": name]) }
        })
    }

    static func cleanTitle(_ raw: String) -> String {
        var s = raw
        if let r = s.range(of: "</think>") { s = String(s[r.upperBound...]) }
        s = s.replacingOccurrences(of: "<think>", with: "")
        let line = s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        var t = line.replacingOccurrences(of: #"^(title|conversation title)\s*:\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"[*_#`"“”‘’]"#, with: "", options: .regularExpression)
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " .!?:;,-–—'"))
        return t.split(separator: " ").prefix(5).joined(separator: " ")
    }
}

// MARK: - Choosing the model

extension WebController {
    /// What the interface shows about the model that is active: its name, rounding, size and whether it thinks.
    fileprivate func modelInfo() -> [String: Any] {
        let m = ModelStore.active
        return ["model": m.name, "quant": m.quant, "modelBytes": m.bytes, "custom": m.kind == .custom, "thinking": m.thinks,
                "tier": m.tier?.rawValue ?? ""]
    }

    /// Minimum 1.0's sizes as the setup screen and Settings list them. `download` is what choosing one on the
    /// setup screen fetches (the speech model too, unless it is already here); `fit` and `note` say how it suits this Mac.
    fileprivate func tierList() -> [[String: Any]] {
        let suggested = ModelStore.suggestedTier()
        let active = ModelStore.active
        let speech = ModelStore.isVerified(ModelStore.speechFile) ? 0 : ModelStore.speechFile.bytes
        return ModelStore.tiers.map { s in
            var t: [String: Any] = ["id": s.tier.rawValue, "name": s.tier.name, "blurb": s.blurb, "available": s.file != nil,
                                    "suggested": s.tier == suggested, "active": active.tier == s.tier,
                                    "downloaded": ModelStore.isDownloaded(s.tier)]
            if !s.files.isEmpty {
                let refusal = ModelStore.refusal(s.tier)
                t["bytes"] = s.bytes
                t["download"] = s.bytes + speech
                t["fit"] = refusal == nil ? "ok" : "refuse"
                t["note"] = refusal ?? ""
            }
            return t
        }
    }

    /// After a load, records whether the model really thinks, so the thinking levels follow what it is.
    fileprivate func noteThinking() {
        var c = ModelStore.active
        guard c.kind == .custom, c.thinking != engine.thinks else { return }
        c.thinking = engine.thinks
        ModelStore.setActive(c)
        emit("model", modelInfo())
    }

    /// A model the person chose is checked once it has downloaded, before anything calls it ready: llama.cpp
    /// has to be able to read it, and whether it thinks is recorded. One it can't read is deleted and
    /// Minimum 1.0 is selected again, so the person is never left with a model that cannot run.
    fileprivate func vetChosenModel() {
        let c = ModelStore.active
        guard c.kind == .custom, c.thinking == nil, ModelStore.isVerified(c.asFile) else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (info, failure) = Engine.inspect(ModelStore.path(c.asFile).path)
            DispatchQueue.main.async {
                guard let self else { return }
                if let info {
                    var checked = c
                    checked.thinking = info.thinks
                    ModelStore.setActive(checked)
                    self.emit("model", self.modelInfo())
                    self.emit("setup", self.setupSnapshot())
                } else {
                    ModelStore.remove(c.asFile)
                    ModelStore.setActive(.minimum)
                    self.emit("model", self.modelInfo())
                    var s = self.setupSnapshot("needed")
                    s["message"] = "\(failure ?? "This model isn't supported yet.") Minimum has set it aside. Choose another model, or download Minimum 1.0 S."
                    self.emit("setup", s)
                }
            }
        }
    }

    /// Looks a pasted link up on Hugging Face and answers with the files that can be chosen.
    fileprivate func findModel(_ link: String) {
        Task { [weak self] in
            let reply: [String: Any]
            var resolved: HuggingFace.Resolution?
            do {
                let r = try await HuggingFace.resolve(link)
                resolved = r
                let pick = HuggingFace.recommended(r.files)
                let files = r.files.map { c -> [String: Any] in
                    let fit = HuggingFace.fit(bytes: c.bytes)
                    return ["path": c.path, "name": HuggingFace.displayName(repo: r.repo, file: c.fileName), "bytes": c.bytes,
                            "quant": c.quant ?? "", "fit": fit.rawValue, "note": HuggingFace.note(for: fit, bytes: c.bytes) ?? "",
                            "recommended": c == pick]
                }
                // The suggestion first, then the rest from smallest up.
                reply = ["ok": true, "link": link, "repo": r.repo, "files": files.filter { $0["recommended"] as? Bool == true } + files.filter { $0["recommended"] as? Bool != true }]
            } catch {
                reply = ["ok": false, "link": link, "message": error.localizedDescription]
            }
            DispatchQueue.main.async {
                self?.found = resolved
                self?.emit("modelFound", reply)
            }
        }
    }

    /// The person chose a file from what Find turned up. With no model installed (first launch) it becomes the
    /// model and the setup download starts; with one installed, it is downloaded beside it and swapped in.
    fileprivate func useModel(path: String) {
        func refuse(_ m: String) { emit("modelRefused", ["message": m]) }
        guard let r = found, let c = r.files.first(where: { $0.path == path }) else { return refuse("Find the model again, then choose a file.") }
        let fit = HuggingFace.fit(bytes: c.bytes)
        if fit == .refuse { return refuse(HuggingFace.note(for: fit, bytes: c.bytes) ?? "That model is too large for this Mac.") }
        let choice = HuggingFace.choice(c, in: r, avoiding: [ModelStore.activeFile.name, Engine.speechFile] + ModelStore.tierFileNames)
        if choice.sha256 == ModelStore.active.sha256 { return refuse("That's the model you're already using.") }
        install(choice, refuse: refuse)
    }

    /// Chooses a size of Minimum 1.0: in Settings it downloads beside the model in use and replaces it; on the
    /// setup screen (after a model of the person's own) it becomes the one the download button fetches.
    /// `mode` says what happens to the size in use: replaced, kept, or (`fetch`) left in use while this one downloads.
    fileprivate func useTier(_ id: String, mode: ModelSwitch.Mode = .replace) {
        func refuse(_ m: String) { emit("modelRefused", ["message": m]) }
        guard let t = ModelStore.Tier(rawValue: id) else { return refuse("Minimum doesn't know that size.") }
        guard let choice = ModelStore.Choice.builtIn(t) else { return refuse("\(t.name) isn't available yet.") }
        if ModelStore.active.tier == t { return refuse("You're already using \(t.name).") }
        if let why = ModelStore.refusal(t) { return refuse(why) }
        if mode == .fetch && ModelStore.activeModelPath == nil { return refuse("Download your first model before adding more.") }
        install(choice, mode: mode, refuse: refuse)
    }

    /// Deletes a size that is kept beside the one in use.
    fileprivate func deleteTier(_ id: String) {
        func refuse(_ m: String) { emit("modelRefused", ["message": m]) }
        guard let t = ModelStore.Tier(rawValue: id) else { return refuse("Minimum doesn't know that size.") }
        if ModelStore.active.tier == t { return refuse("\(t.name) is the model in use. Switch to another first.") }
        if switcher.target?.tier == t { return refuse("\(t.name) is downloading. Cancel it first.") }
        ModelStore.removeTier(t)
        emitSettings()
    }

    /// Returns whether the choice was made (or its switch started).
    @discardableResult
    private func install(_ choice: ModelStore.Choice, mode: ModelSwitch.Mode = .replace, refuse: (String) -> Void) -> Bool {
        if ModelStore.activeModelPath != nil {
            if downloader.running { refuse("Wait for the current download to finish first."); return false }
            if let why = switcher.start(choice, mode: mode) { refuse(why); return false }
            return true
        }
        // Nothing is installed yet (the setup screen): the choice is made now, and the download follows.
        if downloader.running { refuse("Pause the download first."); return false }
        let free = ModelStore.freeBytes
        let need = choice.bytes + 512 << 20
        if free < need { refuse(ModelSwitch.spaceMessage(need: need, free: free)); return false }
        guard ModelStore.activate(choice) else { refuse("Minimum couldn't save its settings. Check there's free space on this Mac."); return false }
        emit("model", modelInfo())
        emit("setup", setupSnapshot("needed"))
        if choice.kind == .custom { downloader.start() }
        return true
    }

    fileprivate func switchEvent(_ e: ModelSwitch.Event) {
        let name = switcher.target?.name ?? ModelStore.active.name
        var s: [String: Any] = ["name": name, "mode": switcher.mode.rawValue]
        switch e {
        case .progress(let p):
            s["phase"] = "downloading"; s["done"] = p.done; s["total"] = p.total; s["speed"] = p.bytesPerSecond
            if let left = p.secondsLeft { s["eta"] = left }
        case .verifying: s["phase"] = "verifying"
        case .checking: s["phase"] = "checking"
        case .swapping: s["phase"] = "swapping"
        case .paused: s["phase"] = "idle"
        case .failed(let m): s["phase"] = "error"; s["message"] = m
        case .fetched(let c):
            s["name"] = c.name; s["phase"] = "fetched"
            emitSettings()
        case .done(let c):
            s["name"] = c.name; s["phase"] = "done"
            emit("model", modelInfo())
            emitSettings()
            // The new model is loaded straight away, so a problem with it shows now rather than at the next question.
            handle(["cmd": "load"])
        }
        emit("modelSwitch", s)
    }
}

private final class PieceBuffer {
    private var text = ""
    private var tokens = 0
    private var ms = 0.0
    private let lock = NSLock()
    func append(_ s: String, tokens: Int, ms: Double) { lock.lock(); text += s; self.tokens = tokens; self.ms = ms; lock.unlock() }
    func drain() -> (String, Int, Double) { lock.lock(); defer { text = ""; lock.unlock() }; return (text, tokens, ms) }
}

/// Breaks the retain cycle between WKUserContentController and the controller.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

/// A web view without the browser furniture: no Reload, Back or Forward in the right-click menu
/// (Reload would reset the interface mid-reply), and no Inspect Element outside development runs.
private final class MinimumWebView: WKWebView {
    /// A press on the top chrome row of a window in the background reaches the page, so the window
    /// can be grabbed and moved in one motion like any title bar. Elsewhere the first click only
    /// brings the window forward, as usual.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        guard let event else { return false }
        let p = convert(event.locationInWindow, from: nil)
        let fromTop = isFlipped ? p.y : bounds.height - p.y
        return fromTop <= chromeRowHeight
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        var hidden: Set<String> = ["WKMenuItemIdentifierReload", "WKMenuItemIdentifierGoBack", "WKMenuItemIdentifierGoForward"]
        if !debugEvents { hidden.insert("WKMenuItemIdentifierInspectElement") }
        for item in menu.items.reversed() where hidden.contains(item.identifier?.rawValue ?? "") {
            menu.removeItem(item)
        }
    }
}

/// Serves Contents/Resources/ui/* for minimum://app/...
final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    /// Nothing may be fetched from the network: scripts can't connect out, and images, audio and video
    /// load only from the bundle (or inline). This also stops a model-written ![](https://...) from leaking text.
    private static let csp = "connect-src minimum:; img-src minimum: data: blob:; media-src minimum: data: blob:; "
        + "frame-src 'none'; object-src 'none'; form-action 'none'; base-uri 'self'"

    private lazy var root: URL = {
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("ui")
        if let r = bundled, FileManager.default.fileExists(atPath: r.appendingPathComponent("index.html").path) { return r }
        // A shipped .app never falls back to the source tree: a broken bundle should fail loudly.
        if Engine.isPackaged { return bundled ?? URL(fileURLWithPath: "/nonexistent/ui") }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ui/dist")
    }()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.standardizedFileURL.path + "/"),
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)",
                                                      "Cache-Control": "no-cache",
                                                      "Content-Security-Policy": Self.csp])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// Conversations live in ~/Library/Application Support/Minimum/conversations.json (see ModelStore.supportDir).
/// Every read and write goes through one serial queue, so a load always sees the newest save.
enum ChatStore {
    private static let queue = DispatchQueue(label: "minimum.store")
    private static let dir = ModelStore.supportDir
    private static var url: URL { dir.appendingPathComponent("conversations.json") }

    private static func log(_ s: String) {
        FileHandle.standardError.write("ChatStore: \(s)\n".data(using: .utf8)!)
    }

    static func load() -> String {
        queue.sync {
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return "[]" }
            if let root = try? JSONSerialization.jsonObject(with: data), root is [Any],
               let text = String(data: data, encoding: .utf8) { return text }
            // Damaged file: keep the bytes beside it so the next save can't overwrite the only copy.
            let aside = dir.appendingPathComponent("conversations.corrupt-\(Int(Date().timeIntervalSince1970)).json")
            do { try FileManager.default.moveItem(at: url, to: aside); log("damaged conversations.json kept as \(aside.lastPathComponent)") }
            catch { log("damaged conversations.json could not be set aside: \(error.localizedDescription)") }
            return "[]"
        }
    }

    static func save(_ json: String) {
        queue.async {
            do { try json.write(to: url, atomically: true, encoding: .utf8) }
            catch { log("could not save conversations: \(error.localizedDescription)") }
        }
    }

    /// Waits for pending saves. Called on quit so the last reply isn't lost.
    static func flush() { queue.sync {} }
}
