import AppKit
import ServiceManagement

/// The whole app: a dot and a bar in the menu bar.
///
/// Tucked, you see one filled dot: there's a pocket here. Open, the dot goes
/// hollow and a thin bar appears marking the fold; everything left of the bar
/// is what goes in the pocket.
///
/// Collapsing stretches the bar (bounded to screen width) so everything to its
/// left is pushed off-screen. Same trick Hidden Bar, Vanilla and Dozer use,
/// since there's no API for hiding another app's status item. Kept cheap on
/// purpose: images built once, one timer, one observer, nothing re-created or
/// re-registered per click.
final class MenuBar: NSObject, NSMenuDelegate {

    private let toggle: NSStatusItem
    private let separator: NSStatusItem

    // Three glyphs, drawn once, reused forever. No SF Symbols: nothing to load,
    // and the strokes match each other exactly.
    private let dot = glyph(width: 16, "Show tucked items") {
        NSBezierPath(ovalIn: NSRect(x: 4.5, y: 4.5, width: 7, height: 7)).fill()
    }
    private let ring = glyph(width: 16, "tuckie items away") {
        NSBezierPath(ovalIn: NSRect(x: 5, y: 5, width: 6, height: 6)).stroke()
    }
    private let bar = glyph(width: 8, "Fold") {
        NSBezierPath(roundedRect: NSRect(x: 3.5, y: 2, width: 1, height: 12), xRadius: 0.5, yRadius: 0.5).fill()
    }

    private static func glyph(width: CGFloat, _ description: String, _ draw: @escaping () -> Void) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: 16), flipped: false) { _ in
            NSColor.black.set()
            draw()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }

    private let menu = NSMenu()
    private let autoHideItem = NSMenuItem()
    private let loginItem = NSMenuItem()

    private var isCollapsed = false
    private var autoHideTimer: Timer?
    private var screenObserver: NSObjectProtocol?
    private var windowObservers: [NSObjectProtocol] = []
    private var signalSource: DispatchSourceSignal?

    private let defaults = UserDefaults.standard
    private enum Key {
        static let autoHide = "autoHide"            // Bool, default true
        static let autoHideDelay = "autoHideDelay"  // seconds, default 30
    }
    private var autoHideEnabled: Bool { defaults.object(forKey: Key.autoHide) as? Bool ?? true }
    private var autoHideDelay: TimeInterval {
        let delay = defaults.double(forKey: Key.autoHideDelay)
        return delay > 0 ? delay : 30
    }

    override init() {
        // Order matters: each new status item lands to the LEFT of the previous one.
        // Toggle first, separator second gives [hidden…][separator][toggle][system items].
        toggle = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        separator = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        toggle.autosaveName = "tuckie.toggle"
        separator.autosaveName = "tuckie.separator"

        if let button = toggle.button {
            button.image = ring
            button.target = self
            button.action = #selector(toggleClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        if let button = separator.button {
            button.image = bar
            button.target = self
            button.action = #selector(collapse)
        }

        autoHideItem.action = #selector(toggleAutoHide)
        autoHideItem.target = self
        loginItem.title = "Launch at Login"
        loginItem.action = #selector(toggleLaunchAtLogin)
        loginItem.target = self
        menu.addItem(autoHideItem)
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)
        menu.addItem(NSMenuItem(title: "Quit tuckie", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self

        // Registered once, never re-registered when the menu changes.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, self.isCollapsed else { return }
            // Only write the length when it actually changes: on macOS 26 every status item
            // write is a scene commit, and those aren't free (see ReplicantLeak.swift).
            if self.separator.length != self.collapsedLength { self.separator.length = self.collapsedLength }
            self.orderOutSeparator()
        }

        // Ordering the wide window out in collapse() doesn't always stick: v1.1 still
        // reached 800 MB in a week, leaking in lockstep with a test build that never
        // ordered it out. Something in macOS can bring it back while we're tucked. So
        // whenever the separator's window moves or changes visibility while tucked,
        // send it out again. See docs/memory.md.
        for name in [NSWindow.didMoveNotification, NSWindow.didChangeOcclusionStateNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main
            ) { [weak self] note in
                guard let self, self.isCollapsed,
                      let window = self.separator.button?.window,
                      note.object as? NSWindow === window, window.isVisible else { return }
                self.orderOutSeparator()
            })
        }

        // `kill -USR1 $(pgrep -x tuckie)` toggles, for scripts and hotkey tools.
        signal(SIGUSR1, SIG_IGN)
        signalSource = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        signalSource?.setEventHandler { [weak self] in self?.toggleTucked() }
        signalSource?.resume()

        // Start tucked, once the menu bar has actually placed both items. A fixed delay
        // used to race the layout: on a slow login the frames were still at the origin,
        // the position check failed, and tuckie beeped and started open.
        collapseOncePlaced()
    }

    private func collapseOncePlaced(attempt: Int = 0) {
        if itemsArePlaced || attempt >= 80 {
            collapse()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.collapseOncePlaced(attempt: attempt + 1) }
        }
    }

    /// Both items sit in a menu bar, side by side. While the bar is still shuffling them in,
    /// both windows can briefly share the bar's right edge, which says nothing about order.
    private var itemsArePlaced: Bool {
        guard let separatorInset = insetFromRight(of: separator),
              let toggleInset = insetFromRight(of: toggle) else { return false }
        return separatorInset != toggleInset
    }

    deinit {
        cancelAutoHide()
        signalSource?.cancel()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        windowObservers.forEach(NotificationCenter.default.removeObserver)
    }

    // MARK: - Collapse / expand

    @objc func collapse() {
        cancelAutoHide()
        guard separatorIsLeftOfToggle else {
            // The separator has been ⌘-dragged to the right of the toggle. Collapsing now
            // would push the toggle itself off-screen with no way back. Refuse.
            NSSound.beep()
            return
        }
        isCollapsed = true
        separator.button?.image = nil
        separator.button?.isEnabled = false
        // Hidden before it's stretched, so the button is never drawn screen-wide. Once it
        // has been, every hop of the window between displays orphans a full-width copy of
        // that surface (~0.9 MB at 2x), and ordering the window out afterwards didn't stop it.
        separator.button?.isHidden = true
        separator.length = collapsedLength
        // The push lives in the status bar's LAYOUT, not in the window: once the
        // length is registered, the screen-wide window itself can go away.
        orderOutSeparator()
        toggle.button?.image = dot
        reportIfBloated()
    }

    private func orderOutSeparator() {
        guard let window = separator.button?.window else { return }
        window.orderOut(nil)
    }

    func expand() {
        isCollapsed = false
        separator.button?.window?.orderFront(nil)
        separator.length = NSStatusItem.variableLength
        separator.button?.image = bar
        separator.button?.isHidden = false
        separator.button?.isEnabled = true
        toggle.button?.image = ring
        scheduleAutoHide()
    }

    // Status items are right-aligned, in the same order on every display, so the distance
    // from the right edge of whichever menu bar an item sits in is comparable even when the
    // two windows are on different displays. Raw x isn't: with two displays the toggle can
    // sit in the HP's bar while the separator sits in the iMac's.
    private var separatorIsLeftOfToggle: Bool {
        guard let separatorInset = insetFromRight(of: separator),
              let toggleInset = insetFromRight(of: toggle) else { return false }
        return separatorInset > toggleInset
    }

    private func insetFromRight(of item: NSStatusItem) -> CGFloat? {
        guard let window = item.button?.window, let screen = menuBarScreen(of: item) else { return nil }
        return screen.frame.maxX - window.frame.maxX
    }

    /// The screen whose menu bar holds the item's window: the window's top edge sits on that
    /// screen's top edge. Nil until the menu bar has laid the item out.
    private func menuBarScreen(of item: NSStatusItem) -> NSScreen? {
        guard let window = item.button?.window else { return nil }
        return NSScreen.screens.first { abs($0.frame.maxY - window.frame.maxY) < 1 }
    }

    /// Bounded to the widest attached screen. A fixed 10_000pt length makes the menu bar
    /// layout engine thrash (see dwarvesf/hidden #343, where that was found and fixed).
    private var collapsedLength: CGFloat {
        NSScreen.screens.map(\.frame.width).max() ?? 1920
    }

    // MARK: - Auto-hide: one timer, always invalidated before it's replaced

    private func scheduleAutoHide(after delay: TimeInterval? = nil) {
        cancelAutoHide()
        guard autoHideEnabled else { return }
        autoHideTimer = Timer.scheduledTimer(withTimeInterval: delay ?? autoHideDelay, repeats: false) { [weak self] _ in
            self?.autoHideFired()
        }
        // Let the system coalesce this with other wakeups. Nobody needs a hide to land on the exact second.
        autoHideTimer?.tolerance = 1
    }

    private func cancelAutoHide() {
        autoHideTimer?.invalidate()
        autoHideTimer = nil
    }

    private func autoHideFired() {
        autoHideTimer = nil
        // Don't yank the bar out from under the pointer. This is a one-off check at fire
        // time, not a global mouse monitor, which would cost something on every mouse move.
        if mouseIsInMenuBar {
            scheduleAutoHide(after: 3)
            return
        }
        collapse()
    }

    // The number that matters is phys_footprint (what Activity Monitor shows), not
    // RSS: the replicant leak sat almost entirely in swap, where RSS can't see it.
    // Checked at collapse, so it costs nothing while idle. Logs once, then shuts up.
    private var reportedBloat = false
    private func reportIfBloated() {
        guard !reportedBloat else { return }
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        let mb = ok == 0 ? info.ri_phys_footprint / 1_048_576 : 0
        if mb > 100 {
            reportedBloat = true
            NSLog("tuckie: footprint is %d MB — that's a leak. Run `footprint -p $(pgrep -x tuckie)` and file an issue.", mb)
        }
    }

    private var mouseIsInMenuBar: Bool {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.contains { screen in
            let frame = screen.frame
            let barHeight = max(NSStatusBar.system.thickness, frame.maxY - screen.visibleFrame.maxY)
            return point.x >= frame.minX && point.x <= frame.maxX
                && point.y >= frame.maxY - barHeight && point.y <= frame.maxY
        }
    }

    // MARK: - Clicks and menu

    @objc private func toggleClicked() {
        let event = NSApp.currentEvent
        let isSecondary = event?.type == .rightMouseUp
            || (event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true)
        if isSecondary {
            showMenu()
        } else {
            toggleTucked()
        }
    }

    func toggleTucked() {
        if isCollapsed { expand() } else { collapse() }
    }

    private func showMenu() {
        // Attach the menu only for the duration of the click, so a plain left-click
        // still toggles instead of opening it.
        toggle.menu = menu
        toggle.button?.performClick(nil)
        toggle.menu = nil
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        autoHideItem.title = "Auto-hide after \(Int(autoHideDelay))s"
        autoHideItem.state = autoHideEnabled ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleAutoHide() {
        defaults.set(!autoHideEnabled, forKey: Key.autoHide)
        guard !isCollapsed else { return }
        if autoHideEnabled { scheduleAutoHide() } else { cancelAutoHide() }
    }

    @objc private func checkForUpdates() {
        UpdateCheck.run()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("tuckie: launch at login failed: \(error)")
        }
    }
}
