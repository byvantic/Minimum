import AppKit
import CEngine

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!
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
        let container = NSView(frame: frame)
        container.wantsLayer = true
        controller.webView.frame = container.bounds
        controller.webView.autoresizingMask = [.width, .height]
        container.addSubview(controller.webView)
        // The interface draws its own title strip; this transparent view makes it drag the window.
        // It is exactly the 28 pt titlebar band: controls in the web content start below it.
        let strip = DragStrip(frame: NSRect(x: 0, y: frame.height - 28, width: frame.width, height: 28))
        strip.autoresizingMask = [.width, .minYMargin]
        container.addSubview(strip)
        window.contentView = container
        window.makeFirstResponder(controller.webView)   // keys work before the first click
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        installSignalHandlers()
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

    // MARK: - Menu

    @objc private func newConversation() {
        controller?.newConversation()
    }

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Minimum", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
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

/// Transparent strip along the top of the window that moves it, like a native title bar.
final class DragStrip: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.performZoom(nil); return }
        window?.performDrag(with: event)
    }
}
