// The screens of the approved mockup "LifeWorld Voice": Welcome (once), Ready, Listening, Saved, Edit.
// Launch arguments for the cloud checks: -selftest runs the filing checks on a scratch vault; -demo <screen>
// draws a screen with made-up words and never opens a vault or the microphone.
import SwiftUI
import AVFoundation

private let red = Color(red: 1, green: 0.231, blue: 0.188)
private let args = ProcessInfo.processInfo.arguments

@main struct VoiceApp: App {
    @StateObject private var m = VoiceModel.shared
    @Environment(\.scenePhase) private var phase
    init() {
        if args.contains("-selftest") { exit(selfTest() ? 0 : 1) }
        if let i = args.firstIndex(of: "-demo"), i + 1 < args.count { VoiceModel.shared.loadDemo(args[i + 1]) }
    }
    var body: some Scene {
        WindowGroup {
            Group {
                if m.welcomeDone && m.vaultName != nil { MainView() } else { WelcomeView() }
            }
            .environmentObject(m)
            .tint(Color(red: 0.039, green: 0.518, blue: 1))
            .onChange(of: phase) { _, p in if p == .active { Task { await m.retryWaiting() } } }
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var m: VoiceModel
    @State private var picking = false
    @State private var micOK = false
    var body: some View {
        NavigationStack {
            List {
                Section("1. Your vault") {
                    Button { picking = true } label: {
                        row("Choose your vault folder", m.vaultName.map { "Chosen: \($0)" } ?? "On My iPhone › Obsidian › your vault", done: m.vaultName != nil)
                    }
                }
                Section("2. Microphone") {
                    Button { Task { micOK = await AVAudioApplication.requestRecordPermission() } } label: {
                        row("Allow the microphone", "Words are worked out on this iPhone. Nothing is sent anywhere.", done: micOK)
                    }
                }
                if let msg = m.message { Section { Text(msg).foregroundStyle(red) } }
            }
            .navigationTitle("Welcome")
            .safeAreaInset(edge: .top) { Text("Two things, once").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20) }
            .toolbar { Button("Done") { m.welcomeDone = true; UserDefaults.standard.set(true, forKey: "welcomeDone") }.bold().disabled(m.vaultName == nil) }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { r in if case .success(let u) = r { m.pick(u) } }
            .onAppear { micOK = AVAudioApplication.shared.recordPermission == .granted }
        }
    }
    private func row(_ title: String, _ sub: String, done: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(.primary)
                Text(sub).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: done ? "checkmark.circle.fill" : "chevron.right").foregroundStyle(done ? .green : .secondary)
        }
    }
}

struct MainView: View {
    @EnvironmentObject var m: VoiceModel
    @State private var editing: Saved?
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                switch m.stage {
                case .starting, .listening, .saving: ListeningView(rec: m.rec, saving: m.stage == .saving)
                case .saved(let s): SavedCard(s: s, edit: { editing = s }).padding(.horizontal)
                    Spacer()
                case .ready: TodayList()
                }
                if let msg = m.message { Text(msg).font(.footnote).foregroundStyle(red).multilineTextAlignment(.center).padding(.horizontal) }
                bottom
            }
            .navigationTitle(m.live ? "" : "Voice")
            .toolbar {
                if m.live {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { Task { await m.cancel() } }.disabled(m.stage == .saving) }
                }
            }
            .safeAreaInset(edge: .top) {
                if !m.live {
                    Text("Saving to \(m.vaultName ?? "your vault") · Today").font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20)
                }
            }
            .sheet(item: $editing) { s in EditView(s: s) }
            .onChange(of: m.startRequested) { _, go in if go { m.startRequested = false; Task { await m.talk() } } }
            .onAppear {
                if m.startRequested { m.startRequested = false; Task { await m.talk() } }
                if m.demo, args.last == "edit", case .saved(let s) = m.stage { editing = s }
            }
        }
    }

    @ViewBuilder private var bottom: some View {
        VStack(spacing: 12) {
            switch m.stage {
            case .ready: Text("Tap to talk. Also starts from the Action button,\nControl Center or the Lock Screen.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            case .saved: Text("Ready for the next one").font(.footnote).foregroundStyle(.secondary)
            case .listening: Text("Tap Stop or press the Action button again to save").font(.footnote).foregroundStyle(.secondary)
            case .starting, .saving: Text("On this iPhone only").font(.footnote).foregroundStyle(.secondary)
            }
            let listening = m.stage == .listening
            Button { Task { if listening { await m.stop() } else { await m.talk() } } } label: {
                ZStack {
                    Circle().fill(red).frame(width: 92, height: 92).shadow(color: red.opacity(0.4), radius: 11, y: 8)
                    if listening { RoundedRectangle(cornerRadius: 6).fill(.white).frame(width: 30, height: 30) }
                    else if m.stage == .saving || m.stage == .starting { ProgressView().tint(.white) }
                    else { Image(systemName: "mic.fill").font(.system(size: 38)).foregroundStyle(.white) }
                }
            }
            .disabled(m.stage == .saving || m.stage == .starting)
            .accessibilityLabel(listening ? "Stop and save" : "Talk")
        }
        .padding(.bottom, 24).padding(.top, 8)
    }
}

private func kindText(_ s: Saved) -> String {
    switch s.kind { case .both: return "Task and note"; case .task: return "Task only"; case .note: return "Note" }
}
private func timeText(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

struct TodayList: View {
    @EnvironmentObject var m: VoiceModel
    var body: some View {
        List {
            Section("Today") {
                if m.today.isEmpty { Text("Nothing yet today.").foregroundStyle(.secondary) }
                ForEach(m.today) { s in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title).lineLimit(2)
                        Text(([timeText(s.at), kindText(s)] + (s.when.isEmpty ? [] : [s.when])).joined(separator: " · ")).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

struct ListeningView: View {
    @ObservedObject var rec: Recorder
    var saving: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                Circle().fill(red).frame(width: 10, height: 10)
                Text(saving ? "Saving…" : String(format: "%d:%02d", rec.seconds / 60, rec.seconds % 60)).font(.subheadline.monospacedDigit()).foregroundStyle(red)
            }
            ScrollView {
                (Text(rec.finished) + Text(rec.guess.isEmpty ? "" : " " + rec.guess).foregroundStyle(.secondary))
                    .font(.title2).frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
        }
        .padding(.horizontal, 24).padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

struct SavedCard: View {
    @EnvironmentObject var m: VoiceModel
    var s: Saved
    var edit: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Saved to Today", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.green)
            if s.kind != .note {
                line("checkmark.square", s.title, "Task · " + s.when.replacingOccurrences(of: "^(Due|On) ", with: "", options: .regularExpression) + (s.heard.map { " (heard “\($0)”)" } ?? ""))
            }
            if s.kind != .task {
                line("text.alignleft", "Note at \(timeText(s.at)) in today's Quick notes", s.kind == .both ? "All your words, linked to the task" : "All your words")
            }
            line("trash", "Recording deleted", "Kept only until the words were saved")
            HStack {
                ForEach(SaveAs.allCases, id: \.self) { k in
                    Button(k.label) { if k != s.kind { m.refile(s, kind: k) } }
                        .buttonStyle(.bordered).tint(k == s.kind ? .accentColor : .secondary)
                }
            }
            HStack {
                Button("Undo") { m.undoLast(s) }
                Spacer()
                Button("Edit", action: edit)
                Spacer()
                Button("Open \(m.vaultName ?? "vault")") { m.openVault() }
            }
            .padding(.top, 4)
        }
        .padding(18)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
        .padding(.top, 8)
    }
    private func line(_ icon: String, _ title: String, _ sub: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(sub).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct EditView: View {
    @EnvironmentObject var m: VoiceModel
    @Environment(\.dismiss) private var dismiss
    var s: Saved
    @State private var words = ""
    @State private var kind = SaveAs.both
    @State private var day: String?
    @State private var picked = Date()
    @State private var pickDay = false
    @State private var project: ProjectRef?
    @State private var projects: [ProjectRef] = []
    private var today: String { formatDate(s.at, "YYYY-MM-DD") }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextEditor(text: $words).frame(minHeight: 120) }
                Section("Save as") {
                    Picker("Save as", selection: $kind) { ForEach(SaveAs.allCases, id: \.self) { Text($0.label).tag($0) } }.pickerStyle(.segmented)
                }
                if kind != .note {
                    Section("Day") {
                        HStack {
                            chip("Today", day == today) { day = today; pickDay = false }
                            chip("Tomorrow", day == addDays(today, 1)) { day = addDays(today, 1); pickDay = false }
                            if s.heard != nil { chip(s.when.replacingOccurrences(of: "^(Due|On) ", with: "", options: .regularExpression), day == nil) { day = nil; pickDay = false } }
                            chip("Pick…", pickDay) { pickDay = true }
                        }
                        if pickDay {
                            DatePicker("Day", selection: $picked, displayedComponents: .date).datePickerStyle(.graphical)
                                .onChange(of: picked) { _, d in day = formatDate(d, "YYYY-MM-DD") }
                        }
                    }
                }
                Section("Project") {
                    Picker("Project", selection: $project) {
                        Text("None").tag(ProjectRef?.none)
                        ForEach(projects, id: \.self) { Text($0.name).tag(ProjectRef?.some($0)) }
                    }
                }
            }
            .navigationTitle("Edit").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        m.refile(s, words: words, kind: kind, day: .some(day), project: .some(project))
                        dismiss()
                    }.bold().disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                words = s.words; kind = s.kind; day = s.day
                projects = m.demo ? [ProjectRef(name: "Studio", path: "Projects/Studio")] : m.projects()
                project = projects.first { $0.path == s.project }
                if s.heard == nil && day == nil { day = today }
            }
        }
    }
    private func chip(_ t: String, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(t, action: tap).buttonStyle(.bordered).tint(on ? .accentColor : .secondary).font(.subheadline)
    }
}
