// The menu bar icon, the shortcut, and one capture from start to finish.
import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let panel = PanelController()
    private let settings = SettingsController()
    private var captureItem: NSMenuItem!
    private var shortcut = Shortcut.saved
    private var hotKey: EventHotKeyRef?
    private var lastSaveFailed = false
    // The last ordinary app you were in. A menu bar app (CleanYard after a screenshot, say) can stay "front" with no window of its own.
    private var lastRegular = NSWorkspace.shared.frontmostApplication.flatMap { $0.activationPolicy == .regular ? $0 : nil }

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "LifeWorld Capture Pro")
        let menu = NSMenu()
        captureItem = menu.addItem(withTitle: "Capture  \(shortcut.label)", action: #selector(captureFromMenu), keyEquivalent: "")
        captureItem.target = self
        menu.addItem(withTitle: "Open Today's Note", action: #selector(openToday), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let vault = NSMenuItem(title: findVault().map { "Vault: \($0.lastPathComponent)" } ?? "No vault with LifeWorld found", action: nil, keyEquivalent: "")
        vault.isEnabled = false
        menu.addItem(vault)
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit LifeWorld Capture Pro", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        // ⌘X ⌘C ⌘V ⌘A ⌘Z in the note box go through an Edit menu; a menu bar app has none unless it makes one.
        let edit = NSMenu(title: "Edit")
        for (t, a, k) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a"), ("Close", "performClose:", "w")] {
            edit.addItem(withTitle: t, action: Selector(a), keyEquivalent: k)
        }
        let bar = NSMenu(), slot = NSMenuItem()
        slot.submenu = edit
        bar.addItem(slot)
        NSApp.mainMenu = bar

        panel.model.onSave = { [weak self] in self?.save() }
        panel.model.onClose = { [weak self] in self?.panel.close() }
        panel.model.onOpenAccess = { [weak self] in self?.openAccess() }
        settings.model.shortcut = shortcut
        settings.model.setShortcut = { [weak self] in self?.setShortcut($0) }
        settings.model.pause = { [weak self] in self?.unregister() }
        settings.model.resume = { [weak self] in self?.resumeShortcut() }
        settings.model.isLive = { [weak self] in self?.hotKey != nil }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, a.activationPolicy == .regular else { return }
            MainActor.assumeIsolated { self?.lastRegular = a }
        }
        installHotKeyHandler()
        if !register(shortcut) { NSLog("CapturePro: the shortcut %@ is taken", shortcut.label) }
        Context.askAccessibility()
        // A hung app must not freeze a capture: Accessibility reads give up after 1 second (macOS waits 6).
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1)
    }

    private func installHotKeyHandler() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.startCapture() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    private func register(_ s: Shortcut) -> Bool {
        unregister()
        let id = EventHotKeyID(signature: OSType(0x4C574350), id: 1)  // "LWCP"
        return RegisterEventHotKey(s.code, s.mods, id, GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
    private func unregister() {
        if let h = hotKey { UnregisterEventHotKey(h); hotKey = nil }
    }
    private func resumeShortcut() { if hotKey == nil { _ = register(shortcut) } }

    // New keys from the settings window: nil when they work now, else why not (the old keys keep working).
    private func setShortcut(_ new: Shortcut) -> String? {
        if new != shortcut && everyAppUses(new) { resumeShortcut(); return "Every app uses \(new.label)." }
        if new != shortcut && macOSUses(new) { resumeShortcut(); return "macOS already uses \(new.label)." }
        guard register(new) else { _ = register(shortcut); return "Another app already uses \(new.label)." }
        shortcut = new
        new.save()
        captureItem.title = "Capture  \(new.label)"
        return nil
    }

    @objc private func openSettings() { settings.show() }

    // Typed words keep the window open; otherwise it gets out of the way (the page is read again next time).
    private func openAccess() {
        Context.openAccessibilitySettings()
        if panel.model.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && panel.model.pictures.isEmpty { panel.close() }
    }

    // A menu bar menu doesn't make Capture Pro the front app, so the app you were in is still the one read.
    @objc private func captureFromMenu() { startCapture() }

    func startCapture(from app: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) {
        if panel.isOpen { panel.show(); return }
        let front = app.flatMap { $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0 }
        let last = lastRegular.flatMap { $0.isTerminated ? nil : $0 }
        let inWindow = front.map { $0.bundleIdentifier == "com.spotify.client" || Context.hasFocusedWindow($0) } ?? false
        let src = pickSource(front: front, inWindow: inWindow, top: inWindow ? nil : Context.topWindowApp(), last: last)
        let m = panel.model
        // After a failed save your words and choice wait for the next try; otherwise each capture starts fresh on Today.
        m.reset(keepWords: lastSaveFailed)
        m.vault = findVault().flatMap { try? readSettings($0) }
        m.message = ""
        m.capture = Capture(kind: .none, app: src?.localizedName ?? "")
        // The selection first, while your app still has the keyboard.
        if let src { m.capture.selection = Context.selection(of: src) }
        let shown = src.flatMap(Context.shownPage)
        m.needsAccess = !Context.trusted
        m.reading = src != nil
        panel.show()
        guard let src else { return }
        DispatchQueue.main.async {
            let sel = m.capture.selection
            m.capture = Context.read(src, selection: sel, shown: shown)
            m.reading = false
        }
    }

    private func save() {
        let m = panel.model
        guard let root = findVault() else { lastSaveFailed = true; m.message = VaultError.noVault.localizedDescription; return }
        do {
            try saveCapture(m.capture, note: m.note, to: m.dest, in: readSettings(root), project: m.project, people: m.people, pictures: m.pictures)
            lastSaveFailed = false
            panel.close()
        } catch {
            lastSaveFailed = true
            m.message = "Not saved: \(error.localizedDescription)"
        }
    }

    @objc private func openToday() {
        guard let root = findVault(), let s = try? readSettings(root) else { return }
        let file = joinPath(s.dailyFolder, formatDate(Date(), s.dailyFormat))
        var c = URLComponents(string: "obsidian://open")!
        c.queryItems = [.init(name: "vault", value: s.name), .init(name: "file", value: file)]
        if let u = c.url { NSWorkspace.shared.open(u) }
    }
}
