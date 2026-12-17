import AVFoundation

/// Captures the microphone as 16 kHz mono float samples for whisper.
final class Recorder {
    /// A forgotten recording stops itself after two minutes instead of growing without bound.
    static let maxSamples = 16_000 * 120

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private var limitFired = false
    private let lock = NSLock()
    private var configObserver: NSObjectProtocol?
    private(set) var isRecording = false
    var onLevel: ((Float) -> Void)?
    /// Fires on the main queue when recording ends by itself: the length limit, or the input device changed.
    var onAutoStop: (() -> Void)?

    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    init() {
        // Plugging in or removing headphones mid-recording stops the engine; end the take cleanly.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self, self.isRecording else { return }
            self.onAutoStop?()
        }
    }

    deinit {
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    static func requestAccess(_ done: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: done(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { done(ok) } }
        default: done(false)
        }
    }

    func start() throws {
        guard !isRecording else { return }
        lock.lock(); samples.removeAll(keepingCapacity: true); limitFired = false; lock.unlock()

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw EngineError("No microphone is available.") }
        guard let converter = AVAudioConverter(from: format, to: target) else {
            throw EngineError("This microphone's audio format isn't supported.")
        }
        self.converter = converter

        // A second installTap on the same bus raises an Objective-C exception, so clear any leftover first.
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            self?.consume(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            self.converter = nil
            throw error
        }
        isRecording = true
    }

    /// Everything captured so far, while recording carries on: for live, in-progress transcripts.
    func snapshot() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    func stop() -> [Float] {
        guard isRecording else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRecording = false
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    /// True when the clip holds real speech: enough 30 ms frames clearly above the room's noise floor.
    /// A keyboard thump or the click of the stop button is one or two frames and doesn't count.
    static func containsSpeech(_ pcm: [Float]) -> Bool {
        let frame = 480                                   // 30 ms at 16 kHz
        let frames = pcm.count / frame
        guard frames >= 6 else { return false }
        var rms = [Float](repeating: 0, count: frames)
        pcm.withUnsafeBufferPointer { p in
            for f in 0..<frames {
                var sum: Float = 0
                for i in (f * frame)..<((f + 1) * frame) { sum += p[i] * p[i] }
                rms[f] = (sum / Float(frame)).squareRoot()
            }
        }
        // The quietest fifth of the clip approximates the room; speech has to stand clear of it.
        // Capped low, because built-in microphones deliver quiet speech at around 0.01 RMS.
        let floor = rms.sorted()[frames / 5]
        let threshold = min(0.008, max(0.005, floor * 3))
        let voiced = rms.reduce(0) { $0 + ($1 > threshold ? 1 : 0) }
        return voiced >= 6                                // about 180 ms of voice
    }

    private func consume(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let ch = out.floatChannelData?[0] else { return }
        let n = Int(out.frameLength)
        let chunk = Array(UnsafeBufferPointer(start: ch, count: n))

        lock.lock()
        let room = Recorder.maxSamples - samples.count
        if room > 0 { samples.append(contentsOf: chunk.prefix(room)) }
        let hitLimit = samples.count >= Recorder.maxSamples && !limitFired
        if hitLimit { limitFired = true }
        lock.unlock()

        var sum: Float = 0
        for v in chunk { sum += v * v }
        let rms = n > 0 ? sqrt(sum / Float(n)) : 0
        onLevel?(min(1, rms * 6))

        if hitLimit {
            DispatchQueue.main.async { [weak self] in self?.onAutoStop?() }
        }
    }
}
