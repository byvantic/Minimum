import AppKit
import WebKit
import UniformTypeIdentifiers

/// Hosts the bundled React interface in a WKWebView. Files are served from inside the
/// app bundle through the `minimum://` scheme; nothing is fetched from the network.
private let debugEvents = ProcessInfo.processInfo.environment["MINIMUM_DEBUG"] != nil

final class WebController: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private let engine: Engine
    private let recorder = Recorder()
    private var activeRequest: String?
    private var lastLevelSent = Date.distantPast

    init(engine: Engine) {
        self.engine = engine
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(BundleSchemeHandler(), forURLScheme: "minimum")
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let content = WKUserContentController()
        config.userContentController = content
        webView = WKWebView(frame: .zero, configuration: config)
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
        webView.load(URLRequest(url: URL(string: "minimum://app/index.html")!))

        engine.onState = { [weak self] s in self?.emit("state", ["llm": s.rawValue]) }
        recorder.onLevel = { [weak self] level in
            guard let self else { return }
            let now = Date()
            if now.timeIntervalSince(self.lastLevelSent) < 0.05 { return }
            self.lastLevelSent = now
            self.emit("micLevel", ["level": level])
        }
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

    // Open external links in the user's browser rather than inside the app.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = action.request.url, url.scheme != "minimum", action.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }

    // MARK: - Native → JS

    private func emit(_ type: String, _ payload: [String: Any]) {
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
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return }
        switch cmd {
        case "jslog":
            FileHandle.standardError.write("js[\(body["level"] ?? "")] \(body["text"] ?? "")\n".data(using: .utf8)!)
        case "hello":
            emit("hello", [
                "llm": engine.state.rawValue,
                "model": Engine.modelName,
                "quant": Engine.quant,
                "modelBytes": Engine.modelBytes,
                "context": 16384,
            ])
        case "load":
            engine.load { [weak self] result in
                switch result {
                case .success(let secs): self?.emit("loaded", ["seconds": secs, "context": self?.engine.contextSize ?? 0])
                case .failure(let e): self?.emit("error", ["message": e.localizedDescription])
                }
            }
        case "unload":
            engine.unload()
        case "stop":
            engine.stop()
        case "loadChats":
            emit("chats", ["data": ChatStore.load()])
        case "saveChats":
            if let data = body["data"] as? String { ChatStore.save(data) }
        case "generate":
            generate(body)
        case "micStart":
            Recorder.requestAccess { [weak self] ok in
                guard let self else { return }
                guard ok else {
                    self.emit("micError", ["message": "Microphone access is off. Turn it on for Minimum in System Settings › Privacy & Security › Microphone."])
                    return
                }
                do { try self.recorder.start(); self.emit("micState", ["recording": true]) }
                catch { self.emit("micError", ["message": error.localizedDescription]) }
            }
        case "micStop":
            let pcm = recorder.stop()
            emit("micState", ["recording": false, "transcribing": true])
            // Skip clips that are too short or silent: whisper invents words for silence.
            let peak = pcm.reduce(Float(0)) { max($0, abs($1)) }
            guard pcm.count > 16_000 / 4, peak > 0.015 else {
                emit("transcript", ["text": ""]); return
            }
            engine.transcribe(pcm) { [weak self] result in
                switch result {
                case .success(let text): self?.emit("transcript", ["text": text])
                case .failure(let e): self?.emit("micError", ["message": e.localizedDescription])
                }
            }
        case "micCancel":
            _ = recorder.stop()
            emit("micState", ["recording": false])
        default: break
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
        let messages = [(role: "system", content: SystemPrompt.text())] + turns
        // Thinking level from the prompt bar. Instant skips thinking; Ultra may think four times longer.
        let level = (body["thinking"] as? String) ?? "balanced"
        let thinkBudget = level == "instant" ? 0 : level == "ultra" ? 4096 : 1024
        let temperature: Float = level == "instant" ? 0.7 : 0.6
        activeRequest = id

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
                                "tps": ms > 150 ? Double(n) / (ms / 1000) : 0])
        }
        timer.resume()

        engine.generate(messages: messages, temperature: temperature, maxTokens: 8192, thinkBudget: thinkBudget, onPiece: { piece, n, ms in
            buffer.append(piece, tokens: n, ms: ms)
        }, completion: { [weak self] result in
            DispatchQueue.main.async {
                timer.cancel()
                let (text, n, _) = buffer.drain()
                guard let self else { return }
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

/// Serves Contents/Resources/ui/* for minimum://app/...
final class BundleSchemeHandler: NSObject, WKURLSchemeHandler {
    private lazy var root: URL = {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("ui"),
           FileManager.default.fileExists(atPath: r.appendingPathComponent("index.html").path) { return r }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("ui/dist")
    }()

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path
        if path.isEmpty || path == "/" { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL
        guard file.path.hasPrefix(root.standardizedFileURL.path),
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": mime, "Content-Length": "\(data.count)",
                                                      "Cache-Control": "no-cache"])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// Conversations live in ~/Library/Application Support/Minimum/conversations.json.
enum ChatStore {
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Minimum", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("conversations.json")
    }
    static func load() -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? "[]"
    }
    private static let queue = DispatchQueue(label: "minimum.store")
    static func save(_ json: String) {
        queue.async { try? json.write(to: url, atomically: true, encoding: .utf8) }
    }
}
