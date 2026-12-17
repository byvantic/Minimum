import AppKit
import AVFoundation
import CEngine
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, SPUUpdaterDelegate {
    private var window: NSWindow!
    /// Sparkle: checks the GitHub release feed once a day and offers new versions.
    private var updater: SPUStandardUpdaterController!
    private var controller: WebController!
    private var terminating = false
    private var signalSources: [DispatchSourceSignal] = []
    private let signalLock = NSLock()
    private var signalCount = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        // One copy at a time: a second one would load another 2.6 GB model and both would
        // overwrite the same conversations file. Bring the running copy forward instead.
        if let id = Bundle.main.bundleIdentifier,
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }) {
            other.activate()
            exit(0)
        }

        mm_backend_init()
        updater = SPUStandardUpdaterController(startingUpdater: Engine.isPackaged, updaterDelegate: self, userDriverDelegate: nil)
        buildMenu()

        let frame = NSRect(x: 0, y: 0, width: 1120, height: 760)
        window = NSWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false          // the app delegate holds the only reference
        window.title = "Minimum"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = false
        window.minSize = NSSize(width: 800, height: 600)
        window.backgroundColor = NSColor(red: 0.902, green: 0.902, blue: 0.910, alpha: 1)
        window.appearance = NSAppearance(named: .aqua)
        window.delegate = self
        window.setFrameAutosaveName("MinimumMainWindow")
        if !window.setFrameUsingName("MinimumMainWindow") { window.center() }

        controller = WebController(engine: Engine.shared)
        controller.updater = Engine.isPackaged ? updater.updater : nil
        let container = NSView(frame: frame)
        container.wantsLayer = true
        controller.webView.frame = container.bounds
        controller.webView.autoresizingMask = [.width, .height]
        container.addSubview(controller.webView)
        // The interface draws one 52 pt chrome row across the top. Its empty parts move the window
        // (the page asks for that over the bridge), and the traffic lights sit centred in it.
        window.contentView = container
        placeTrafficLights()
        window.makeFirstResponder(controller.webView)   // keys work before the first click
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        installSignalHandlers()
        // Ask for the microphone as soon as the window is up on first launch, so dictation just works later.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.askForMicrophoneOnce() }
    }

    /// macOS never lets an app switch its own microphone access on: the most it allows is the system's
    /// Allow prompt. On first launch that prompt appears; if access was refused before, the Microphone
    /// page of System Settings opens instead, with Minimum listed there to switch on.
    private func askForMicrophoneOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "askedForMicrophone") else { return }
        defaults.set(true, forKey: "askedForMicrophone")
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        case .denied:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        default: break
        }
    }

    // MARK: - Quitting

    /// Ctrl-C, `kill` and logout arrive as signals. Handling them on the main queue (not inside a C
    /// signal handler) lets them take the normal quit path, which unloads the model safely.
    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)

            // A second signal means "now". It runs off the main queue, so it still works if a
            // quit is stuck. The OS frees the model's memory with the process.
            let escape = DispatchSource.makeSignalSource(signal: sig, queue: .global(qos: .userInitiated))
            escape.setEventHandler { [weak self] in
                guard let self else { return }
                self.signalLock.lock(); self.signalCount += 1; let n = self.signalCount; self.signalLock.unlock()
                if n >= 2 { _exit(0) }
            }
            escape.resume()
            signalSources.append(escape)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // Closing the app always unloads the model and frees its memory. The unload can wait for the
    // end of a reply or a load, so it runs off the main thread and the window stays responsive.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if terminating { return .terminateLater }
        terminating = true
        controller?.stopRecordingIfNeeded()
        controller?.stopDownload()
        ChatStore.flush()
        DispatchQueue.global(qos: .userInitiated).async {
            Engine.shared.shutdown()
            DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        // Backstop: never hang on quit.
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { _exit(0) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        ChatStore.flush()
        Engine.shared.shutdown()      // already done on the normal path; kept as a safety net
    }

    // MARK: - Updates

    /// For testing a release before it is published: `defaults write au.com.vantic.minimum MinimumFeedURL
    /// http://127.0.0.1:8765/appcast.xml` points the updater at a local copy of the feed.
    func feedURLString(for updater: SPUUpdater) -> String? {
        UserDefaults.standard.string(forKey: "MinimumFeedURL")
    }

    // MARK: - Menu

    @objc private func openSettings() {
        controller?.openSettings()
    }

    @objc private func newConversation() {
        controller?.newConversation()
    }

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Minimum", action: #selector(AppDelegate.showAbout(_:)), keyEquivalent: "")
        let check = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        check.target = updater
        appMenu.addItem(check)
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Minimum", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Minimum", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        let new = NSMenuItem(title: "New Conversation", action: #selector(newConversation), keyEquivalent: "n")
        new.target = self
        file.addItem(new)
        fileItem.submenu = file
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winItem.submenu = win
        main.addItem(winItem)

        NSApp.mainMenu = main
    }
}

// MARK: - About

extension AppDelegate {
    /// Name, "Version 1.0.0" (the build number is left off), who made it, and a link to vantic.com.au.
    @objc func showAbout(_ sender: Any?) {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        centred.lineSpacing = 2
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(string: "Made by Vantic in Australia\n", attributes: [
            .font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: centred])
        credits.append(NSAttributedString(string: "vantic.com.au", attributes: [
            .font: small, .link: URL(string: "https://vantic.com.au")!, .paragraphStyle: centred]))
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Minimum",
            .applicationVersion: version,
            .version: "",
            .credits: credits,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Traffic lights

/// Height of the interface's chrome row; the window buttons are centred in it.
let chromeRowHeight: CGFloat = 52

extension AppDelegate {
    /// AppKit centres the buttons in a 28 pt title bar and puts them back on resize and full screen,
    /// so this runs again from those delegate callbacks.
    func placeTrafficLights() {
        guard let close = window.standardWindowButton(.closeButton),
              let mini = window.standardWindowButton(.miniaturizeButton),
              let zoom = window.standardWindowButton(.zoomButton),
              let bar = close.superview?.superview else { return }
        if window.styleMask.contains(.fullScreen) { return }
        // The title bar keeps its own 28 pt height: grown taller it would take the clicks meant for
        // the page's controls. The buttons hang a little below it instead, centred on the 52 pt row.
        let y = bar.frame.height - chromeRowHeight / 2 - close.frame.height / 2
        for (i, b) in [close, mini, zoom].enumerated() {
            b.setFrameOrigin(NSPoint(x: 20 + CGFloat(i) * 20, y: y))
        }
    }

    func windowDidResize(_ notification: Notification) { placeTrafficLights() }
    func windowDidExitFullScreen(_ notification: Notification) { placeTrafficLights() }
}
