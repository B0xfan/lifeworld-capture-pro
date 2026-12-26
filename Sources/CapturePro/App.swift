// The menu bar icon, the shortcut, and one capture from start to finish.
import AppKit
import Carbon.HIToolbox

// The shortcut: Hyper-L (Control-Option-Shift-Command-L), which no app uses. Picking your own comes with the settings screen.
let hotKeyCode = UInt32(kVK_ANSI_L)
let hotKeyMods = UInt32(controlKey | optionKey | shiftKey | cmdKey)
let hotKeyLabel = "⌃⌥⇧⌘L"

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let panel = PanelController()
    private var hotKey: EventHotKeyRef?
    private var lastSaveFailed = false

    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "LifeWorld Capture Pro")
        let menu = NSMenu()
        menu.addItem(withTitle: "Capture  \(hotKeyLabel)", action: #selector(captureFromMenu), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Today's Note", action: #selector(openToday), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let vault = NSMenuItem(title: findVault().map { "Vault: \($0.lastPathComponent)" } ?? "No vault with LifeWorld found", action: nil, keyEquivalent: "")
        vault.isEnabled = false
        menu.addItem(vault)
        menu.addItem(withTitle: "Quit LifeWorld Capture Pro", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        // ⌘X ⌘C ⌘V ⌘A ⌘Z in the note box go through an Edit menu; a menu bar app has none unless it makes one.
        let edit = NSMenu(title: "Edit")
        for (t, a, k) in [("Undo", "undo:", "z"), ("Redo", "redo:", "Z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: t, action: Selector(a), keyEquivalent: k)
        }
        let bar = NSMenu(), slot = NSMenuItem()
        slot.submenu = edit
        bar.addItem(slot)
        NSApp.mainMenu = bar

        panel.model.onSave = { [weak self] in self?.save() }
        panel.model.onClose = { [weak self] in self?.panel.close() }
        registerHotKey()
        Context.askAccessibility()
    }

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.startCapture() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4C574350), id: 1)  // "LWCP"
        let r = RegisterEventHotKey(hotKeyCode, hotKeyMods, id, GetApplicationEventTarget(), 0, &hotKey)
        if r != noErr { NSLog("CapturePro: the shortcut %@ is taken (%d)", hotKeyLabel, r) }
    }

    // A menu bar menu doesn't make Capture Pro the front app, so the app you were in is still the one read.
    @objc private func captureFromMenu() { startCapture() }

    func startCapture(from app: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) {
        if panel.isOpen { panel.show(); return }
        let src = app.flatMap { $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0 }
        let m = panel.model
        // After a failed save your words and choice wait for the next try; otherwise each capture starts fresh on Today.
        if !lastSaveFailed { m.note = ""; m.dest = .today }
        m.message = ""
        m.capture = Capture(kind: .none, app: src?.localizedName ?? "")
        // The selection first, while your app still has the keyboard.
        if let src { m.capture.selection = Context.selection(of: src) }
        if !Context.trusted { m.message = "Turn on LifeWorld Capture Pro in System Settings › Privacy & Security › Accessibility to bring your selection in." }
        m.reading = src != nil
        panel.show()
        guard let src else { return }
        DispatchQueue.main.async {
            let sel = m.capture.selection
            m.capture = Context.read(src, selection: sel)
            m.reading = false
        }
    }

    private func save() {
        let m = panel.model
        guard let root = findVault() else { lastSaveFailed = true; m.message = VaultError.noVault.localizedDescription; return }
        do {
            try saveCapture(m.capture, note: m.note, to: m.dest, in: readSettings(root))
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
