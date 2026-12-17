import Foundation

/// Replaces the model that is installed with another one, in the one order that never loses the working copy:
/// the new file is downloaded and fingerprinted while the old model keeps running, llama.cpp is asked whether
/// it can run it, and only then is the old model unloaded, the new one made active and the old file deleted.
/// Minimum never has two models loaded, and once a switch is over only one is on disk.
final class ModelSwitch {
    enum Event {
        case progress(ModelDownloader.Progress)
        /// Reading bytes already on disk from an earlier attempt.
        case verifying
        /// Asking llama.cpp whether it can run the file.
        case checking
        case swapping
        case done(ModelStore.Choice)
        case failed(String)
        case paused
    }

    /// Called on the main queue.
    var onEvent: ((Event) -> Void)?
    /// Asked on the main queue before the swap. While a reply is being written the swap waits for it to end.
    var isBusy: () -> Bool = { false }

    /// The model being switched to, from `start` until the switch ends.
    private(set) var target: ModelStore.Choice?

    private let engine: Engine
    private let downloader = ModelDownloader()

    init(engine: Engine) {
        self.engine = engine
        downloader.onEvent = { [weak self] e in DispatchQueue.main.async { self?.downloaded(e) } }
    }

    static func spaceMessage(need: Int64, free: Int64) -> String {
        let gb = { (b: Int64) in String(format: "%.1f GB", Double(b) / 1e9) }
        return "Not enough free space. This needs \(gb(need)) and this Mac has \(gb(free)) free."
    }

    /// Starts downloading `choice`. Returns why it can't, in words for the person, or nil once it has started.
    func start(_ choice: ModelStore.Choice) -> String? {
        guard target == nil else { return "Another model is already being downloaded." }
        let file = choice.asFile
        // The old model stays until the new one is checked, so both need room at once.
        let need = ModelStore.total(of: [file]) - ModelStore.onDisk(of: [file]) + 512 << 20
        guard ModelStore.freeBytes >= need else { return Self.spaceMessage(need: need, free: ModelStore.freeBytes) }
        target = choice
        ModelStore.setPending(file.name)
        downloader.start([file])
        return nil
    }

    /// Stops the download. What has arrived is kept, so choosing the same model again carries on from there.
    func cancel() {
        guard target != nil else { return }
        downloader.pause()
    }

    private func downloaded(_ e: ModelDownloader.Event) {
        guard target != nil else { return }
        switch e {
        case .progress(let p): onEvent?(.progress(p))
        case .verifying: onEvent?(.verifying)
        case .paused: target = nil; ModelStore.setPending(nil); onEvent?(.paused)
        case .failed(let m): fail(m, discard: false)
        case .finished: check()
        }
    }

    private func fail(_ message: String, discard: Bool) {
        if discard, let t = target { ModelStore.remove(t.asFile) }
        ModelStore.setPending(nil)
        let event = Event.failed(message)
        onEvent?(event)
        target = nil
    }

    /// A model the person chose has to be readable by llama.cpp before it replaces one that works.
    private func check() {
        guard let choice = target else { return }
        guard choice.kind == .custom else { return swap(choice) }
        onEvent?(.checking)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let (info, failure) = Engine.inspect(ModelStore.path(choice.asFile).path)
            DispatchQueue.main.async { [self] in
                guard let info else { return fail("\(failure ?? "This model isn't supported yet.") Your current model is unchanged.", discard: true) }
                var checked = choice
                checked.thinking = info.thinks
                swap(checked)
            }
        }
    }

    private func swap(_ choice: ModelStore.Choice) {
        // Waits for a reply that is being written, then goes ahead.
        guard !isBusy() else { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in swap(choice) } }
        onEvent?(.swapping)
        var saved = false
        engine.replaceModel(swap: { saved = ModelStore.activate(choice) }, completion: { [self] in
            DispatchQueue.main.async { [self] in
                guard saved else {
                    // The old model is still the one on disk; it was unloaded for the swap, so it comes back.
                    fail("Minimum couldn't save its settings, so your current model is unchanged. Check there's free space on this Mac.", discard: true)
                    return engine.load { _ in }
                }
                onEvent?(.done(choice))
                target = nil
            }
        })
    }
}
