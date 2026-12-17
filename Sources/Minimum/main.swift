import AppKit
import CEngine

// Model files kept under an earlier version's names are renamed before anything looks for them.
ModelStore.migrateLegacyNames()

// `Minimum --selftest` exercises the engine headlessly: load, generate, transcribe, unload.
if CommandLine.arguments.contains("--thinkbench") {
    ThinkBench.run()
    exit(0)
}
if CommandLine.arguments.contains("--selftest") {
    SelfTest.run()
    exit(0)
}

// Minimum is a plain AppKit app: one window, one model (downloaded on first launch).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
