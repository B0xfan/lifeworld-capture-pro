// What the app keeps and does: the vault folder you picked, today's captures (a list in the app's own folder,
// never in the vault), and recordings waiting to be saved. Every vault write goes through Filing.swift.
import SwiftUI
import AppIntents

// A recording waiting to be saved. kind, day and project are set when an Edit's new save failed, so the retry files
// it the way it was chosen.
struct Pending: Codable {
    var id: UUID; var at: Date; var words: String
    var kind: SaveAs? = nil; var day: String? = nil; var project: String? = nil; var projectName: String? = nil
}

@MainActor final class VoiceModel: ObservableObject {
    static let shared = VoiceModel()
    enum Stage: Equatable { case ready, starting, listening, saving, saved(Saved) }
    @Published var stage = Stage.ready
    var live: Bool { [.starting, .listening, .saving].contains(stage) }  // the listening screen is up
    @Published var today: [Saved] = []
    @Published var message: String?
    @Published var vaultName: String?
    @Published var welcomeDone = UserDefaults.standard.bool(forKey: "welcomeDone")
    @Published var startRequested = false
    let rec = Recorder()
    var demo = false
    private var current: Pending?
    private var filing: Set<UUID> = []  // recordings being saved now, so a retry never files one twice
    private var winding = 0  // starts and cancels still in progress: a new Talk waits, so one recorder never runs twice

    private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private var pendingDir: URL { docs.appendingPathComponent("Pending") }
    private var listURL: URL { docs.appendingPathComponent("captures.json") }

    init() {
        if let d = try? Data(contentsOf: listURL), let all = try? JSONDecoder().decode([Saved].self, from: d) { today = all.filter { Calendar.current.isDateInToday($0.at) } }
        vaultName = vaultURL()?.lastPathComponent
    }

    // MARK: the vault folder (kept as a bookmark: iOS lets the app back in without asking again)

    func vaultURL() -> URL? {
        guard let d = UserDefaults.standard.data(forKey: "vaultBookmark") else { return nil }
        var stale = false
        guard let u = try? URL(resolvingBookmarkData: d, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, u.startAccessingSecurityScopedResource() {
            defer { u.stopAccessingSecurityScopedResource() }
            if let fresh = try? u.bookmarkData() { UserDefaults.standard.set(fresh, forKey: "vaultBookmark") }
        }
        return u
    }

    func pick(_ u: URL) {
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        guard FileManager.default.fileExists(atPath: u.appendingPathComponent(".obsidian").path) else { message = VoiceError.notVault.localizedDescription; return }
        do { UserDefaults.standard.set(try u.bookmarkData(), forKey: "vaultBookmark"); vaultName = u.lastPathComponent; message = nil }
        catch { message = error.localizedDescription }
    }

    // shortcut: plain file writes, no NSFileCoordinator; add it if Obsidian on the phone ever shows a half-written note.
    func withVault<T>(_ body: (VaultSettings) throws -> T) throws -> T {
        guard let u = vaultURL() else { throw VoiceError.noVault }
        let ok = u.startAccessingSecurityScopedResource()
        defer { if ok { u.stopAccessingSecurityScopedResource() } }
        return try body(try readSettings(u))
    }

    func projects() -> [ProjectRef] { (try? withVault { openProjects($0) }) ?? [] }

    // MARK: talking

    func talk() async {
        guard !demo, winding == 0, stage != .starting, stage != .listening, stage != .saving else { return }
        guard vaultURL() != nil else { message = VoiceError.noVault.localizedDescription; return }
        let p = Pending(id: UUID(), at: Date(), words: "")
        current = p
        message = nil
        stage = .starting  // asking for the microphone, maybe fetching the language: Cancel works, Stop waits
        winding += 1
        defer { winding -= 1 }
        do {
            try FileManager.default.createDirectory(at: pendingDir, withIntermediateDirectories: true)
            try await rec.start(audio: audio(p.id))
            // Cancelled while it started: switch the microphone back off.
            guard current?.id == p.id else { await rec.cancel(); try? FileManager.default.removeItem(at: audio(p.id)); return }
            stage = .listening
            UIApplication.shared.isIdleTimerDisabled = true  // the screen locking would stop the recording
            rec.onStopped = { [weak self] in Task { await self?.stop() } }  // a call, Siri or unplugged headphones
        } catch {
            await rec.cancel()
            try? FileManager.default.removeItem(at: audio(p.id))
            if current?.id == p.id { current = nil; stage = .ready; message = error.localizedDescription }
        }
    }

    func stop() async {
        guard var p = current, stage == .listening else { return }
        UIApplication.shared.isIdleTimerDisabled = false
        stage = .saving
        p.words = await rec.stop()
        current = nil
        keep(p)
        await save(p, quiet: false)
    }

    func cancel() async {
        guard let p = current, stage == .starting || stage == .listening else { return }
        current = nil
        stage = .ready
        UIApplication.shared.isIdleTimerDisabled = false
        winding += 1
        defer { winding -= 1 }
        await rec.cancel()
        try? FileManager.default.removeItem(at: audio(p.id))
    }

    private func audio(_ id: UUID) -> URL { pendingDir.appendingPathComponent("\(id).caf") }
    private func note(_ id: UUID) -> URL { pendingDir.appendingPathComponent("\(id).json") }
    private func keep(_ p: Pending) { try? JSONEncoder().encode(p).write(to: note(p.id), options: .atomic) }
    private func drop(_ id: UUID) { for u in [audio(id), note(id)] { try? FileManager.default.removeItem(at: u) } }

    // Files one recording. The recording is deleted only once the words are in the vault; a failed save keeps
    // it, and it is tried again the next time the app opens.
    private func save(_ p0: Pending, quiet: Bool) async {
        guard filing.insert(p0.id).inserted else { return }
        defer { filing.remove(p0.id) }
        var p = p0
        if p.words.isEmpty, FileManager.default.fileExists(atPath: audio(p.id).path) {
            do { p.words = try await Recorder.words(from: audio(p.id)) } catch {
                // The words could not be worked out (offline, no language yet): keep the recording for next time.
                if !quiet { stage = .ready; message = "Not saved yet: \(error.localizedDescription) The recording is kept and tried again." }
                return
            }
        }
        guard !p.words.isEmpty else {
            drop(p.id)
            if !quiet { stage = .ready; message = "No words were heard, so nothing was saved." }
            return
        }
        keep(p)
        let day = formatDate(p.at, "YYYY-MM-DD")
        var (kind, words) = guessKind(p.words, today: day)
        if let k = p.kind { (kind, words) = (k, p.words) }
        else if kind == .note, words == p.words.trimmingCharacters(in: .whitespacesAndNewlines), let t = await askModelIsTodo(words) { (kind, words) = guessKind(p.words, today: day, todo: t) }
        do {
            let proj = p.project.map { ProjectRef(name: p.projectName ?? $0, path: $0) }
            let s = try withVault { try file(words, as: kind, day: p.day, project: proj, in: $0, at: p.at) }
            drop(p.id)
            remember(s)
            if !quiet { stage = .saved(s) }
        } catch {
            if !quiet { stage = .ready; message = "Not saved yet: \(error.localizedDescription) The recording is kept and tried again." }
        }
    }

    func retryWaiting() async {
        switch stage { case .ready, .saved: break; default: return }
        guard !demo, let files = try? FileManager.default.contentsOfDirectory(at: pendingDir, includingPropertiesForKeys: nil), !files.isEmpty else { return }
        // The last card closes first: a retry writing the same daily note would make its Undo refuse.
        if case .saved = stage { stage = .ready }
        for f in files where f.pathExtension == "json" {
            if let p = try? JSONDecoder().decode(Pending.self, from: Data(contentsOf: f)) { await save(p, quiet: true) }
        }
        // A recording with no note beside it was cut off mid-save: work its words out from the audio.
        for f in files where f.pathExtension == "caf" {
            guard let id = UUID(uuidString: f.deletingPathExtension().lastPathComponent), !FileManager.default.fileExists(atPath: note(id).path) else { continue }
            let at = (try? f.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            await save(Pending(id: id, at: at, words: ""), quiet: true)
        }
    }

    private func remember(_ s: Saved, replacing old: Saved? = nil) {
        if let old, let i = today.firstIndex(where: { $0.id == old.id }) { today[i] = s } else { today.insert(s, at: 0) }
        persist()
    }
    private func persist() { try? JSONEncoder().encode(today).write(to: listURL, options: .atomic) }

    // MARK: after saving

    func undoLast(_ s: Saved) {
        if demo { stage = .ready; return }
        do {
            try withVault { try undo(s, in: $0) }
            today.removeAll { $0.id == s.id }; persist()
            stage = .ready
        } catch { message = error.localizedDescription }
    }

    // Task / Note / Both, a fixed word, another day or a project: the old save is taken out and written again.
    func refile(_ s: Saved, words: String? = nil, kind: SaveAs? = nil, day: String?? = nil, project: ProjectRef?? = nil) {
        var n = s
        n.words = words ?? s.words; n.kind = kind ?? s.kind
        if let day { n.day = day }
        if let project { n.project = project?.path; n.projectName = project?.name }
        if demo { n.title = noteName(firstSentence(n.words), max: 60); stage = .saved(n); return }
        do {
            try withVault { try undo(s, in: $0) }
        } catch { message = error.localizedDescription; return }
        do {
            let proj = n.project.map { ProjectRef(name: n.projectName ?? $0, path: $0) }
            var f = try withVault { try file(n.words, as: n.kind, day: n.day, project: proj, in: $0, at: s.at) }
            f.id = s.id
            remember(f, replacing: s)
            stage = .saved(f)
        } catch {
            // The old save is already out: keep the words as a waiting capture so they are not lost.
            keep(Pending(id: UUID(), at: s.at, words: n.words, kind: n.kind, day: n.day, project: n.project, projectName: n.projectName))
            today.removeAll { $0.id == s.id }; persist()
            stage = .ready; message = "Not saved yet: \(error.localizedDescription) Your words are kept and tried again."
        }
    }

    func openVault() {
        guard let name = vaultName?.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed), let u = URL(string: "obsidian://open?vault=\(name)") else { return }
        UIApplication.shared.open(u)
    }
}

// Action button, Control Center and Lock Screen (each can run this through the Shortcuts control), and Siri.
struct TalkIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to LifeWorld"
    static let description = IntentDescription("Starts listening. Run it again (or tap Stop) to save your words to today's page.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let m = VoiceModel.shared
        if m.stage == .listening { await m.stop() } else { m.startRequested = true }  // a second Action button press saves
        return .result()
    }
}

struct VoiceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TalkIntent(), phrases: ["Talk to \(.applicationName)", "New \(.applicationName) note"], shortTitle: "Talk", systemImageName: "mic.fill")
    }
}
