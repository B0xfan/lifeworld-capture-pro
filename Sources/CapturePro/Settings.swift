// The settings window (approved mockup "Capture Pro settings mockup"): the capture shortcut, open at login,
// the Accessibility switch, and which vault it saves to. Folders and the heading stay in LifeWorld's settings.
import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

// A shortcut as Carbon registers it, plus the key's name for the label.
struct Shortcut: Equatable {
    var code: UInt32
    var mods: UInt32
    var key: String

    // Hyper-L (Control-Option-Shift-Command-L), which no app uses.
    static let standard = Shortcut(code: UInt32(kVK_ANSI_L), mods: UInt32(controlKey | optionKey | shiftKey | cmdKey), key: "L")

    var label: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { mods & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    static var saved: Shortcut {
        let d = UserDefaults.standard
        guard let key = d.string(forKey: "shortcutKey"), d.object(forKey: "shortcutCode") != nil else { return .standard }
        return Shortcut(code: UInt32(d.integer(forKey: "shortcutCode")), mods: UInt32(d.integer(forKey: "shortcutMods")), key: key)
    }
    func save() {
        let d = UserDefaults.standard
        d.set(Int(code), forKey: "shortcutCode"); d.set(Int(mods), forKey: "shortcutMods"); d.set(key, forKey: "shortcutKey")
    }
}

extension Shortcut {
    // nil when it isn't allowed: a shortcut needs Command, Control or Option, so plain typing is never caught.
    init?(code: UInt32, mods: UInt32, chars: String?) {
        guard mods & UInt32(cmdKey | optionKey | controlKey) != 0, let key = keyName(Int(code), chars) else { return nil }
        self.init(code: code, mods: mods, key: key)
    }
    init?(event e: NSEvent) {
        let f = e.modifierFlags
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        self.init(code: UInt32(e.keyCode), mods: UInt32(m), chars: e.characters(byApplyingModifiers: []))
    }
}

// The name a key shows in a label, or nil for a key that can't be a shortcut (Esc, a key with no name).
func keyName(_ code: Int, _ chars: String?) -> String? {
    let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
                 kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
                 kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟"]
    let fKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                 kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
    if let n = named[code] { return n }
    if let i = fKeys.firstIndex(of: code) { return "F\(i + 1)" }
    if code == kVK_Escape { return nil }
    // Function and arrow keys type private characters (U+F700 to U+F8FF); those are named above or refused.
    guard let c = chars, c.count == 1, let u = c.unicodeScalars.first,
          !CharacterSet.controlCharacters.contains(u), !(0xF700...0xF8FF).contains(u.value) else { return nil }
    return c.uppercased()
}

// ⌘C, ⌘V and the like: taking one would stop it working in every app.
func everyAppUses(_ s: Shortcut) -> Bool {
    s.mods & UInt32(cmdKey | optionKey | controlKey) == UInt32(cmdKey) && ["A", "C", "V", "X", "Z", "Q", "W", "S", "⇥"].contains(s.key)
}

// True when one of macOS's own shortcuts (Spotlight, screenshots, Mission Control…) is switched on for these keys.
func macOSUses(_ s: Shortcut) -> Bool {
    var ref: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&ref) == noErr, let list = ref?.takeRetainedValue() as? [[String: Any]] else { return false }
    let mask = cmdKey | shiftKey | optionKey | controlKey
    return list.contains {
        ($0["kHISymbolicHotKeyEnabled"] as? Bool) == true && ($0["kHISymbolicHotKeyCode"] as? Int) == Int(s.code)
            && (($0["kHISymbolicHotKeyModifiers"] as? Int) ?? -1) & mask == Int(s.mods)
    }
}

@MainActor @Observable final class SettingsModel {
    var shortcut = Shortcut.standard
    var recording = false
    var problem = ""          // a red line under the box: the keys were taken, or open at login didn't change
    var atLogin = false
    var hasAccess = true
    var vault = ""
    // Set by the app: try new keys (nil = done, else why not), and stop or restart the shortcut while recording.
    @ObservationIgnored var setShortcut: (Shortcut) -> String? = { _ in nil }
    @ObservationIgnored var pause: () -> Void = {}
    @ObservationIgnored var resume: () -> Void = {}
    @ObservationIgnored var isLive: () -> Bool = { true }   // the shortcut is registered and works
    @ObservationIgnored private var monitor: Any?

    func refresh() {
        atLogin = SMAppService.mainApp.status == .enabled
        hasAccess = Context.trusted
        vault = findVault()?.lastPathComponent ?? "None found"
        if !recording && !isLive() { problem = "Another app already uses \(shortcut.label). Pick other keys." }
    }

    func startRecording() {
        guard monitor == nil else { return }
        problem = ""
        recording = true
        pause()  // so pressing the current keys records them instead of opening the capture window
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.press(e) }
            return nil
        }
    }

    func stopRecording(resume again: Bool = true) {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m)
        monitor = nil
        recording = false
        problem = ""
        if again { resume() }
    }

    private func press(_ e: NSEvent) {
        if Int(e.keyCode) == kVK_Escape { stopRecording(); return }
        guard let s = Shortcut(event: e) else { problem = "Hold ⌘, ⌃ or ⌥ with the key."; return }
        stopRecording(resume: false)
        apply(s)
    }

    func apply(_ s: Shortcut) {
        if let why = setShortcut(s) { problem = "\(why) Your shortcut is still \(shortcut.label)." }
        else { shortcut = s; problem = "" }
    }

    func setAtLogin(_ on: Bool) {
        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; problem = "" }
        catch { problem = "Open at login didn't change: \(error.localizedDescription)" }
        refresh()
        if SMAppService.mainApp.status == .requiresApproval { problem = "Allow it in System Settings › General › Login Items." }
    }
}

struct SettingsView: View {
    @Bindable var model: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(spacing: 0) {
                Row(title: "Capture shortcut", detail: "Opens the capture window from any app") {
                    VStack(alignment: .trailing, spacing: 4) {
                        ShortcutField(model: model)
                        Button("Reset to Hyper-L") { model.stopRecording(resume: false); model.apply(.standard) }
                            .buttonStyle(.link).font(.system(size: 12))
                    }
                }
                Divider()
                Row(title: "Open at login", detail: "Starts in the menu bar when your Mac starts") {
                    Toggle("Open at login", isOn: Binding(get: { model.atLogin }, set: { model.setAtLogin($0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
                Divider()
                Row(title: "Accessibility", detail: "Lets it bring in your selection and page") {
                    if model.hasAccess { Text("On").foregroundStyle(.secondary) }
                    else { Button("Turn On…") { Context.openAccessibilitySettings() } }
                }
                Divider()
                Row(title: "Vault", detail: "Where LifeWorld is installed") {
                    Text(model.vault).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))

            if model.recording || !model.problem.isEmpty {
                Text(model.problem.isEmpty ? "Esc cancels." : model.problem)
                    .font(.system(size: 12))
                    .foregroundStyle(model.problem.isEmpty ? Color.secondary : Color(nsColor: .systemRed))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
        .font(.system(size: 13))
        .padding(16)
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
        // Back from System Settings, the Accessibility and login rows show what you switched.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.problem = ""; model.refresh() }
    }
}

private struct Row<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            trailing
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }
}

private struct ShortcutField: View {
    let model: SettingsModel
    var body: some View {
        let border: Color = model.recording ? .accentColor : model.problem.isEmpty ? Color(nsColor: .separatorColor) : Color(nsColor: .systemRed)
        Button { model.recording ? model.stopRecording() : model.startRecording() } label: {
            Text(model.recording ? "Type keys…" : model.shortcut.label)
                .fontWeight(model.recording ? .regular : .semibold)
                .foregroundStyle(model.recording ? Color.accentColor : .primary)
                .frame(minWidth: 84)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Color(nsColor: model.recording ? .textBackgroundColor : .controlColor), in: .rect(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(border, lineWidth: model.recording ? 2 : 1))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Click, then press the new keys")
        .accessibilityLabel("Capture shortcut")
        .accessibilityValue(model.recording ? "Recording, press the new keys" : model.shortcut.label)
    }
}

@MainActor final class SettingsController {
    let model = SettingsModel()
    private var window: NSWindow?

    func show() {
        model.problem = ""
        model.refresh()
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(model: model))
            host.sizingOptions = [.preferredContentSize]  // the window grows when the red line shows
            let w = NSWindow(contentViewController: host)
            w.title = "Capture Pro Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            // Clicking away or closing stops recording and puts the shortcut back.
            for name in [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
                NotificationCenter.default.addObserver(forName: name, object: w, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.model.stopRecording() }
                }
            }
            window = w
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
