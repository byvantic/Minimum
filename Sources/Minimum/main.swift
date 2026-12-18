import AppKit

// Model files kept under an earlier version's names are renamed before anything looks for them.
ModelStore.migrateLegacyNames()

// `Minimum --selftest` exercises the engine headlessly: load, generate, transcribe, unload.
if CommandLine.arguments.contains("--selftest") {
    SelfTest.run()
    exit(0)
}

// `Minimum --loadtest <file.gguf>` checks llama.cpp can read and load a file (the first part of one in parts too).
if let i = CommandLine.arguments.firstIndex(of: "--loadtest"), CommandLine.arguments.indices.contains(i + 1) {
    SelfTest.load(CommandLine.arguments[i + 1])
    exit(0)
}

// `Minimum --webtest "question"` and `Minimum --webtool search|fetch "text"` check web access (see WebTest.swift).
if CommandLine.arguments.contains("--webtest") || CommandLine.arguments.contains("--webtool") {
    WebTest.run(CommandLine.arguments)
    exit(0)
}

// `Minimum --byotest <link>` checks "bring your own model" end to end in a scratch folder (see ByoTest.swift).
if CommandLine.arguments.contains("--byotest") {
    ByoTest.start(CommandLine.arguments)
    dispatchMain()
}

// `Minimum --wctest` drives the native side of the interface without a window (see ControllerTest.swift).
if CommandLine.arguments.contains("--wctest") {
    ControllerTest.start(CommandLine.arguments)
}

// Minimum is a plain AppKit app: one window, one model (downloaded on first launch).
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
