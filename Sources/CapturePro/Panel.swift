// The capture window (approved mockup "LifeWorld Capture Pro mockup"): a dark floating panel with your
// selection as a quote, a box for your thought, where it came from, and where it goes.
import AppKit
import SwiftUI

@MainActor @Observable final class CaptureModel {
    var capture = Capture()
    var note = ""
    var dest: Destination = .today
    var message = ""          // an error to show; the window stays open so nothing typed is lost
    var reading = false       // the page or song is still being read
    var needsAccess = false   // Accessibility is off, so your selection can't come in
    var onSave: () -> Void = {}
    var onClose: () -> Void = {}
    var onOpenAccess: () -> Void = {}

    var canSave: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !capture.selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || capture.link != nil
    }
}

private let ink = Color(red: 0.914, green: 0.918, blue: 0.933)
private let mute = Color(red: 0.557, green: 0.576, blue: 0.627)
private let chip = Color.white.opacity(0.08)
private let accent = Color(red: 0.91, green: 0.341, blue: 0.165)

struct CaptureView: View {
    @Bindable var model: CaptureModel
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if !model.capture.selection.isEmpty {
                    QuoteView(text: model.capture.selection) { model.capture.selection = "" }
                }
                ZStack(alignment: .topLeading) {
                    if model.note.isEmpty {
                        Text("Type a thought, or just save").foregroundStyle(mute).padding(.top, 1).padding(.leading, 5)
                    }
                    TextEditor(text: $model.note)
                        .focused($typing)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.never)  // a Mac set to always show scroll bars drew a grey strip here
                        .foregroundStyle(ink)
                        .accessibilityLabel("Your note")
                }
                .font(.system(size: 17))
                .frame(minHeight: 70, maxHeight: 160)
                SourcePills(capture: model.capture, reading: model.reading)
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.14)))
            .padding([.horizontal, .top], 14)

            if model.needsAccess {
                HStack(spacing: 10) {
                    Text("Turn on Accessibility for LifeWorld Capture Pro to bring your selection in.")
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { model.onOpenAccess() } label: {
                        Text("Open Accessibility Settings").foregroundStyle(ink)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.25)))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain).fixedSize()
                }
                .font(.system(size: 12)).foregroundStyle(accent)
                .padding(.horizontal, 16).padding(.top, 8)
            }

            if !model.message.isEmpty {
                Text(model.message).font(.system(size: 12)).foregroundStyle(accent)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 8)
            }

            HStack {
                Picker("Where it goes", selection: $model.dest) {
                    Label("Today", systemImage: "sun.max").tag(Destination.today)
                    Label("Inbox", systemImage: "tray").tag(Destination.inbox)
                }
                .labelsHidden()
                .frame(width: 110)  // fixedSize measured it too narrow and cut "Today" to "T…"
                .help("Where it goes: ⌘1 Today, ⌘2 Inbox")
                Spacer()
                Button("Close") { model.onClose() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(.plain).foregroundStyle(mute)
                    .padding(.trailing, 8)
                Button { model.onSave() } label: {
                    HStack(spacing: 6) { Text("Capture").fontWeight(.semibold); Text("⌘↩").foregroundStyle(mute) }
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.25)))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .foregroundStyle(ink)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!model.canSave)
                .opacity(model.canSave ? 1 : 0.5)
            }
            .font(.system(size: 15))
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 14)
            // ⌘1 and ⌘2 pick where it goes (hidden buttons carry the shortcuts).
            .background {
                Button("") { model.dest = .today }.keyboardShortcut("1", modifiers: .command).hidden()
                Button("") { model.dest = .inbox }.keyboardShortcut("2", modifiers: .command).hidden()
            }
        }
        .frame(width: 620)
        .background(Color(red: 0.125, green: 0.129, blue: 0.149).opacity(0.97), in: .rect(cornerRadius: 14))
        .environment(\.colorScheme, .dark)
        .onAppear { typing = true }
    }
}

private struct QuoteView: View {
    let text: String
    let remove: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text).font(.system(size: 14)).foregroundStyle(ink).lineLimit(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(mute) }
                .buttonStyle(.plain).help("Leave the selection out").accessibilityLabel("Leave the selection out")
        }
        .padding(.vertical, 8).padding(.horizontal, 12)
        .background(UnevenRoundedRectangle(bottomTrailingRadius: 8, topTrailingRadius: 8).fill(chip))
        .overlay(alignment: .leading) { Rectangle().fill(accent).frame(width: 3) }
    }
}

private struct SourcePills: View {
    let capture: Capture
    let reading: Bool
    var body: some View {
        HStack(spacing: 6) {
            if reading { Pill(icon: "ellipsis", text: "Reading \(capture.app)…") }
            ForEach(Array(pills.enumerated()), id: \.offset) { _, p in Pill(icon: p.0, text: p.1, tint: p.2) }
        }
    }
    // (symbol, words, tinted): the first says where it came from, the next who made it.
    private var pills: [(String, String, Bool)] {
        let c = capture
        let at = c.seconds.map { " · at \(clock($0))" } ?? ""
        let date = c.published.map { " · \($0)" } ?? ""
        switch c.kind {
        case .page: return [("link", [c.title, c.site ?? ""].filter { !$0.isEmpty }.joined(separator: " · ") + date, false)] + who(c.author)
        case .video: return [("play.rectangle", c.title + at, false)] + who(c.author)
        case .mail: return [("envelope", c.title, false)] + who(c.author.map { "from \($0)" }, plus: false)
        case .song: return [("music.note", "Link to the song" + at, false)] + who(c.author.map { "\($0) · \(c.title)" }, plus: false)
        case .other: return [("macwindow", [c.title, c.app].filter { !$0.isEmpty }.joined(separator: " · "), false)]
        case .none: return []
        }
    }
    private func who(_ name: String?, plus: Bool = true) -> [(String, String, Bool)] {
        guard let name, !name.isEmpty else { return [] }
        return [(plus ? "plus" : "person", name, true)]
    }
}

private struct Pill: View {
    let icon: String
    let text: String
    var tint = false
    var body: some View {
        Label(text, systemImage: icon)
            .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            .foregroundStyle(ink)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(tint ? accent.opacity(0.22) : chip, in: .capsule)
    }
}

// A floating panel that takes typing without making Capture Pro the active app, so closing it leaves
// you in the app you came from.
final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor final class PanelController {
    let model = CaptureModel()
    private lazy var panel: CapturePanel = {
        let p = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 300),
                             styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless], backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        let host = NSHostingView(rootView: CaptureView(model: model))
        host.sizingOptions = [.preferredContentSize]
        p.contentView = host
        p.center()
        p.setFrameAutosaveName("CaptureWindow")  // remembers its spot
        return p
    }()

    var isOpen: Bool { panel.isVisible }
    func show() { panel.makeKeyAndOrderFront(nil) }
    func close() { panel.orderOut(nil) }
}
