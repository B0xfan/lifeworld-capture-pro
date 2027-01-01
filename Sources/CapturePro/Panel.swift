// The capture window (approved mockup "LifeWorld Capture Pro mockup"): a dark floating panel with your
// selection as a quote, a box for your thought, where it came from, and where it goes.
import AppKit
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class CaptureModel {
    var capture = Capture()
    var note = ""
    var dest: Destination = .today
    var message = ""          // an error to show; the window stays open so nothing typed is lost
    var reading = false       // the page or song is still being read
    var needsAccess = false   // Accessibility is off, so your selection can't come in
    var pictures: [Picture] = []  // pasted with ⌘V; saved into the vault with the capture
    var onSave: () -> Void = {}
    var onClose: () -> Void = {}
    var onOpenAccess: () -> Void = {}
    var onHeight: (CGFloat) -> Void = { _ in }  // the window follows what it holds

    // The "/" menu, and the @ person and [[ note pickers. Each reads what's typed after it at the end of your words.
    // shortcut: a "/", "@" or "[[" typed in the middle of the text doesn't open it; add cursor tracking if people ask.
    var project: ProjectRef?
    var linked: [OwnLink] = []      // notes picked in the @ list; each is made in its type's folder if it isn't there
    var vault: VaultSettings?
    var menu: MenuMode?
    var menuAnchor = ""             // your words up to and including the "/", "@" or "[["
    var trigger = 1                 // how many characters at the end of menuAnchor opened the menu
    var pick = 0                    // the highlighted row
    var lists: (projects: [ProjectRef], own: [String: [String]], notes: [String])?  // own: each type's notes, by type name
    var types: [NoteType] { vault?.atTypes ?? [] }

    var menuQuery: String { note.hasPrefix(menuAnchor) ? String(note.dropFirst(menuAnchor.count)) : "" }
    var items: [MenuItem] {
        guard let menu else { return [] }
        return menuItems(menu, menuQuery, projects: lists?.projects ?? [], types: types, own: lists?.own ?? [:], notes: lists?.notes ?? [], readLaterOn: vault?.readLaterOn ?? true)
    }

    func reset(keepWords: Bool) {
        if !keepWords { note = ""; dest = .today; project = nil; linked = []; pictures = [] }
        menu = nil; lists = nil
    }

    func noteChanged() {
        if menu != nil {
            let q = menuQuery
            if menu == .at, q.lowercased().hasPrefix("note/") { load(.links) }
            // In the @ list, a space with nothing found ends it, as in LifeWorld: "Ping @team tomorrow" is just words,
            // so Return starts a new line. A new name with spaces is typed after its type: "@Person/Steph Ango".
            let name = q.firstIndex(of: "/").map { String(q[q.index(after: $0)...]) } ?? q  // a type's own name may have a space
            let justWords = (menu == .at || menu == .people) && name.contains(" ") && items.isEmpty
            if !note.hasPrefix(menuAnchor) || q.contains("\n") || q.contains("]]") || (menu == .actions && q.contains(" ")) || justWords { menu = nil }
            pick = 0
            if menu != nil { return }  // a list just closed: the words may end in a new "/", "@" or "[["
        }
        let afterSpace = note.dropLast().last?.isWhitespace ?? true
        if note.hasSuffix("[[") { open(.links, trigger: 2) }
        else if note.hasSuffix("@"), afterSpace { open(.at, trigger: 1) }  // not inside an email address
        else if note.hasSuffix("/"), afterSpace { open(.actions, trigger: 1) }
    }

    private func open(_ mode: MenuMode, trigger n: Int) {
        menuAnchor = note; trigger = n; load(mode); menu = mode; pick = 0
    }

    // Only the list asked for: reading every note of a big vault takes a moment.
    private func load(_ mode: MenuMode) {
        guard let v = vault else { return }
        var l = lists ?? ([], [:], [])
        switch mode {
        case .projects where l.projects.isEmpty: l.projects = openProjects(v)
        case .people, .at: for t in types where l.own[t.name] == nil { l.own[t.name] = notesIn(t.folder, v) }
        case .places where l.notes.isEmpty, .links where l.notes.isEmpty: l.notes = vaultNotes(v)
        default: break
        }
        lists = l
    }

    func move(_ by: Int) {
        let n = items.count
        if n > 0 { pick = (pick + by + n) % n }
    }

    func choose(_ item: MenuItem) {
        let words = String(menuAnchor.dropLast(trigger))  // your words without the "/", "@" or "[[" and what followed it
        switch item.pick {
        case .open(let mode):
            load(mode)
            menu = mode; pick = 0; note = menuAnchor
            return
        case .type(let name):  // "@Person/": the list shows that type's notes
            if name == "Note" { load(.links) }
            note = menuAnchor + name + "/"; pick = 0
            return
        case .dest(let d): dest = d; note = words
        case .project(let p): project = p; note = words
        case .own(let name, let t):
            linked.removeAll { $0.name == name }  // picked again as another type: the last pick wins
            linked.append(OwnLink(name: name, type: t))
            note = words + "[[\(name)]] "
        case .link(let path):  // a new note's name ("Node.js") keeps its dot: only ".md" comes off
            note = words + wikiLink(path.hasSuffix(".md") ? String(path.dropLast(3)) : path, shown: linkName(path), notes: lists?.notes ?? []) + " "
        }
        menu = nil
    }

    var canSave: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !pictures.isEmpty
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
            DragHandle()
                .frame(height: 20)
                .overlay(Capsule().fill(Color.white.opacity(0.22)).frame(width: 40, height: 5).allowsHitTesting(false))
                .help("Drag to move")
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                if !model.capture.selection.isEmpty {
                    QuoteView(text: model.capture.selection) { model.capture.selection = "" }
                }
                ZStack(alignment: .topLeading) {
                    if model.note.isEmpty {
                        Text("Type a thought, paste a picture, or just save").foregroundStyle(mute).padding(.top, 1).padding(.leading, 5)
                    }
                    TextEditor(text: $model.note)
                        .focused($typing)
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.never)  // a Mac set to always show scroll bars drew a grey strip here
                        .foregroundStyle(ink)
                        .accessibilityLabel("Your note")
                        .onChange(of: model.note) { model.noteChanged() }
                }
                .font(.system(size: 17))
                .frame(minHeight: 70, maxHeight: 160)
                if !model.pictures.isEmpty { PictureStrip(model: model) }
                HStack(spacing: 6) {
                    SourcePills(capture: model.capture, reading: model.reading)
                    if let p = model.project {
                        Button { model.project = nil } label: {
                            Label("Project: \(p.name)", systemImage: "square.grid.2x2")
                                .font(.system(size: 12)).lineLimit(1).foregroundStyle(ink)
                                .padding(.horizontal, 9).padding(.vertical, 3)
                                .background(accent.opacity(0.22), in: .capsule)
                        }
                        .buttonStyle(.plain).help("Click to unlink the project")
                    }
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.04), in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.14)))
            .padding(.horizontal, 14)

            if model.menu != nil { MenuList(model: model).padding(.horizontal, 14).padding(.top, 6) }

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
                    ForEach(places, id: \.self) { Label($0.label, systemImage: $0.icon).tag($0) }
                }
                .labelsHidden()
                .frame(width: 140)  // fixedSize measured it too narrow and cut "Today" to "T…"
                .help("Where it goes: ⌘1 Today, ⌘2 Inbox, ⌘3 Task, ⌘4 Read later")
                if model.dest == .task {
                    Text(taskWhen(understand(oneLine(model.note.split(separator: "\n").first.map(String.init) ?? ""), today: formatDate(Date(), "YYYY-MM-DD")), today: formatDate(Date(), "YYYY-MM-DD")))
                        .font(.system(size: 13)).foregroundStyle(mute).lineLimit(1)
                }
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
                Button("") { model.dest = .task }.keyboardShortcut("3", modifiers: .command).hidden()
                Button("") { model.dest = .readLater }.keyboardShortcut("4", modifiers: .command).hidden()
            }
        }
        .frame(width: 620)
        .background(Color(red: 0.125, green: 0.129, blue: 0.149).opacity(0.97), in: .rect(cornerRadius: 14))
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.onHeight($0) }
        .environment(\.colorScheme, .dark)
        .onAppear { typing = true }
    }

    // The fixed places, plus the note picked from the "/" menu.
    private var places: [Destination] {
        let fixed: [Destination] = [.today, .inbox, .task, .readLater]
        return fixed.contains(model.dest) ? fixed : fixed + [model.dest]
    }
}

// The list under the note box while the "/" menu is open. Arrow keys and Return work through PanelController.
private struct MenuList: View {
    @Bindable var model: CaptureModel
    var body: some View {
        let items = model.items
        VStack(alignment: .leading, spacing: 0) {
            if let head = heading {
                Text(head).font(.system(size: 11, weight: .semibold)).foregroundStyle(mute).padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 2)
            }
            if items.isEmpty {
                Text(model.menu == .links || model.menuQuery.lowercased().hasPrefix("note/") ? "Type a note's name" : model.menu == .at && !model.menuQuery.contains("/") ? "No note called that · pick a type first to add one" : model.menu == .people || model.menu == .at ? "Type a name" : "Nothing matches").font(.system(size: 13)).foregroundStyle(mute).padding(10)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                Button { model.choose(item) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: item.icon).frame(width: 18).foregroundStyle(i == model.pick ? ink : mute)
                        Text(item.title).foregroundStyle(ink)
                        if !item.detail.isEmpty { Text(item.detail).foregroundStyle(mute).truncationMode(.head) }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 14)).lineLimit(1)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(i == model.pick ? accent.opacity(0.28) : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.05), in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.12)))
    }
    private var heading: String? {
        switch model.menu {
        case .projects: return "LINK A PROJECT"
        case .people: return "ADD A PERSON"
        case .at: return model.menuQuery.contains("/") ? "LINK A NOTE" : "LINK A NOTE · pick a type, or type a name"
        case .links: return "LINK A NOTE"
        case .places: return "WHERE IT GOES · type to find a note"
        default: return nil
        }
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

// The pasted pictures, small, each with an × to take it out. Reads only the pictures, so typing doesn't redraw them.
private struct PictureStrip: View {
    let model: CaptureModel
    var body: some View {
        ScrollView(.horizontal) { HStack(spacing: 8) {
            ForEach(Array(model.pictures.enumerated()), id: \.offset) { i, p in
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let img = NSImage(data: p.data) { Image(nsImage: img).resizable().scaledToFill() } else { chip }
                    }
                    .frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.14)))
                    Button { model.pictures.remove(at: i) } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(ink)
                            .frame(width: 18, height: 18).background(Color.black.opacity(0.6), in: .circle)
                    }
                    .buttonStyle(.plain).padding(3).help("Leave this picture out").accessibilityLabel("Leave this picture out")
                }
            }
        } }
        .scrollIndicators(.never)  // many pictures scroll sideways instead of running off the window
    }
}

// What ⌘V brings in as pictures: picture files copied in Finder, else a copied picture (a screenshot, "Copy Image" in a
// browser). Copied text that carries a picture along (Pages adds one) pastes as text; a lone web address beside a
// picture (browsers add the picture's own) doesn't count as text. Formats Obsidian can't show become PNG.
func pictures(from pb: NSPasteboard) -> [Picture] {
    let shown: Set = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "svg", "avif"]
    func png(_ data: Data?) -> Picture? {
        guard let data, let rep = NSImage(data: data).flatMap({ $0.tiffRepresentation }).flatMap(NSBitmapImageRep.init(data:)),
              let out = rep.representation(using: .png, properties: [:]) else { return nil }
        return Picture(data: out, ext: "png")
    }
    let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL] ?? []
    if !files.isEmpty {
        return files.compactMap { u in
            let ext = u.pathExtension.lowercased(), data = try? Data(contentsOf: u)
            return shown.contains(ext) ? data.map { Picture(data: $0, ext: ext) } : png(data)
        }
    }
    let text = pb.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard text.isEmpty || (text.hasPrefix("http") && !text.contains(where: \.isWhitespace)) else { return [] }
    if let d = pb.data(forType: .png) { return [Picture(data: d, ext: "png")] }
    if let d = pb.data(forType: NSPasteboard.PasteboardType(UTType.jpeg.identifier)) { return [Picture(data: d, ext: "jpg")] }
    return png(pb.data(forType: .tiff)).map { [$0] } ?? []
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

// The strip along the top that moves the window (the note box fills the rest, and dragging there selects words).
struct DragHandle: NSViewRepresentable {
    final class Strip: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }  // drags even before the window has the keyboard
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: NSViewRepresentableContext<DragHandle>) -> NSView { Strip() }
    func updateNSView(_ nsView: NSView, context: NSViewRepresentableContext<DragHandle>) {}
}

// A floating panel that takes typing without making Capture Pro the active app, so closing it leaves
// you in the app you came from.
final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor final class PanelController {
    let model = CaptureModel()
    private var keys: Any?

    // While the "/" menu is open, the arrows, Return, Tab and Esc work the menu instead of the note box.
    init() {
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let code = Int(e.keyCode), cmd = e.modifierFlags.contains(.command), win = e.windowNumber
            let typed = e.charactersIgnoringModifiers?.lowercased()  // the letter, so ⌘V works on Dvorak and other layouts
            let onlyCmd = e.modifierFlags.intersection([.shift, .option, .control]).isEmpty
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.isOpen, win == self.panel.windowNumber else { return false }
                // ⌘V with a picture on the clipboard adds the picture; text pastes into the box as usual.
                if cmd, onlyCmd, typed == "v" {
                    let pics = pictures(from: .general)
                    if pics.isEmpty { return false }
                    self.model.pictures += pics
                    return true
                }
                guard self.model.menu != nil, !cmd else { return false }
                // Keys that are finishing a Japanese or Chinese word belong to the typing, not the menu.
                if (self.panel.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
                let m = self.model
                switch code {
                case kVK_DownArrow: m.move(1)
                case kVK_UpArrow: m.move(-1)
                case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab:
                    let items = m.items
                    guard items.indices.contains(m.pick) else { m.menu = nil; return false }  // nothing to pick: the key types as usual
                    m.choose(items[m.pick])
                case kVK_Escape: m.menu = nil
                default: return false
                }
                return true
            }
            return handled ? nil : e
        }
    }
    lazy var panel: CapturePanel = {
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
        host.sizingOptions = []  // the height follows the content through fit(), which keeps the top edge put
        p.contentView = host
        model.onHeight = { [weak self] h in DispatchQueue.main.async { self?.fit(h) } }
        p.center()
        p.setFrameAutosaveName("CaptureWindow")  // remembers its spot
        return p
    }()

    var isOpen: Bool { panel.isVisible }
    func show() {
        panel.makeKeyAndOrderFront(nil)
        if let host = panel.contentView { fit(host.fittingSize.height) }  // a size saved from an earlier capture
    }

    // Grows or shrinks the window to what it holds (a long quote, a list open), keeping its top edge where it is and
    // the whole window on screen, top first, so the strip to drag it by is never cut off.
    private func fit(_ h: CGFloat) {
        var f = panel.frame
        guard h > 0, abs(f.height - h) > 0.5 else { return }
        f.origin.y += f.height - h
        f.size.height = h
        if let vis = (panel.screen ?? NSScreen.main)?.visibleFrame {
            f.origin.y = min(max(f.origin.y, vis.minY), vis.maxY - h)
        }
        panel.setFrame(f, display: true)
    }
    func close() { panel.orderOut(nil) }
}
