// What a recording becomes in the vault: a task, a note in today's Quick notes, or both (approved mockup
// "LifeWorld Voice"). The writing itself is Capture Pro's (Vault.swift, Actions.swift, compiled into this app
// unchanged), so the Mac and the phone file things the same way. Pure logic plus file reads and writes.
import Foundation

enum SaveAs: String, Codable, CaseIterable { case task, note, both
    var label: String { ["task": "Task", "note": "Note", "both": "Both"][rawValue]! }
}

// One file the save changed: what it held before (nil = it did not exist) and after, so Undo can put it back.
struct Change: Codable, Equatable { var path: String; var before: String?; var after: String }

struct Saved: Codable, Identifiable, Equatable {
    var id = UUID()
    var at: Date
    var words: String
    var kind: SaveAs
    var title: String        // the task's name, or the start of the note
    var when: String         // "Due Fri, Jan 1, 3:00 PM", "On today"; "" for a note
    var heard: String?       // the day words that set it ("Friday at three")
    var day: String?         // a day picked in Edit ("YYYY-MM-DD"), else nil
    var project: String?     // project path, without ".md"
    var projectName: String?
    var changes: [Change] = []
    var taskPath: String? { kind == .note ? nil : changes.first { $0.before == nil }?.path }
}

enum FilingError: LocalizedError {
    case changed(String)
    var errorDescription: String? {
        switch self { case .changed(let p): return "\(p) was changed since, so it was left as it is. Remove the capture there by hand." }
    }
}

private let todoWords = "call|phone|text|email|e-mail|mail|buy|order|get|pick up|book|pay|send|remind me|remember to|need to|have to|must|should|don't forget|schedule|fix|finish|check|ask|tell|write|clean|make"

// Spoken times as Capture Pro reads typed ones: "at three" -> "at 3pm". A bare hour 1 to 6 is afternoon, 7 to 11
// morning, as people say them out loud; a word after it must be a day or a joining word ("at one point" is no time).
// shortcut: "half past", "quarter to" are not read.
func spokenTimes(_ s: String) -> String {
    let nums = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]
    var out = s
    let re = try! NSRegularExpression(pattern: "\\bat (one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|[0-9]{1,2})(?::([0-9]{2}))?( ?o'clock)?(?! ?(?:[0-9]|am|pm|a\\.m\\.|p\\.m\\.|:))\\b(?!\\s+(?!(?:on|today|tomorrow|tonight|and|to|for|mon|tue|wed|thu|fri|sat|sun)[a-z]*\\b)[a-z])", options: .caseInsensitive)
    for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
        let ns = s as NSString
        let w = ns.substring(with: m.range(at: 1)).lowercased()
        guard let h = nums[w] ?? Int(w), (1...12).contains(h) else { continue }
        let mins = m.range(at: 2).location == NSNotFound ? "" : ":" + ns.substring(with: m.range(at: 2))
        let r = Range(m.range, in: out)!
        out.replaceSubrange(r, with: "at \(h)\(mins)\(h == 12 || h <= 6 ? "pm" : "am")")
    }
    return out
}

// The first sentence: the task's name.
func firstSentence(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let r = t.range(of: "[.!?](\\s|$)", options: .regularExpression) else { return t }
    return String(t[..<r.lowerBound])
}

// "task ..." or "note ..." said first chooses; else a day, a time or a to-do word makes it both, anything else
// a note. Returns the words without the choosing word. `todo` is the on-device model's answer when it has one.
func guessKind(_ words0: String, today: String, todo: Bool? = nil) -> (SaveAs, String) {
    let words = words0.trimmingCharacters(in: .whitespacesAndNewlines)
    if let m = words.range(of: "^(task|note)\\b[\\s,.:;-]*", options: [.regularExpression, .caseInsensitive]) {
        let rest = String(words[m.upperBound...])
        let kind: SaveAs = words.lowercased().hasPrefix("task") ? .task : .note
        return (kind, rest.isEmpty ? rest : rest.prefix(1).uppercased() + rest.dropFirst())
    }
    // "this morning" alone is when it happened, not a day for a task.
    let probe = oneLine(firstSentence(words)).replacingOccurrences(of: "\\b(in the |this )?(morning|afternoon|evening)\\b", with: " ", options: [.regularExpression, .caseInsensitive])
    let r = understand(spokenTimes(probe), today: today)
    if r.due != nil || r.plannedDay != nil || r.start != nil || r.time != nil { return (.both, words) }
    if words.range(of: "^(please )?(\(todoWords))\\b", options: [.regularExpression, .caseInsensitive]) != nil { return (.both, words) }
    return (todo == true ? .both : .note, words)
}

private func dayDate(_ day: String, _ fallback: Date) -> Date {
    let p = day.prefix(10).split(separator: "-").compactMap { Int($0) }
    guard p.count == 3 else { return fallback }
    return Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) ?? fallback
}

private func vaultPath(_ url: URL, _ s: VaultSettings) -> String { url.path.replacingOccurrences(of: s.root.path + "/", with: "") }

// Writes one recording. `day` (from Edit) replaces the day that was heard; no day at all means today.
func file(_ words0: String, as kind: SaveAs, day: String? = nil, project: ProjectRef? = nil, in s: VaultSettings, at d: Date = Date()) throws -> Saved {
    let words = words0.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { throw TaskError.noWords }
    let today = formatDate(d, "YYYY-MM-DD")
    var saved = Saved(at: d, words: words, kind: kind, title: noteName(firstSentence(words), max: 60), when: "", day: day, project: project?.path, projectName: project?.name)
    var line = spokenTimes(oneLine(firstSentence(words)))
    var r = understand(line, today: today)
    if let day { line = r.title + " on \(day)" + (r.time.map { " at \($0)" } ?? "") }
    else if r.due == nil && r.plannedDay == nil && r.start == nil { line += " today" }
    else { saved.heard = line.replacingOccurrences(of: r.title, with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces) }
    r = understand(line, today: today)

    // The files this save may change, read first. A checkbox task goes in its day's daily note.
    var paths = [vaultPath(dailyURL(s, d), s)]
    if kind != .note { paths.append(vaultPath(dailyURL(s, dayDate(r.due ?? r.plannedDay ?? r.start ?? today, d)), s)) }
    var before: [String: String?] = [:]
    for p in paths { before.updateValue(try read(s.root.appendingPathComponent(p)), forKey: p) }

    var touched = paths
    var link = ""
    if kind != .note {
        saved.title = r.title
        saved.when = taskWhen(r, today: today)
        let path = try saveTask(Capture(), note: line + "\n" + words, source: nil, project: project, in: s, at: d)
        if before[path] == nil { before.updateValue(nil, forKey: path); touched.append(path) }  // a new task note
        if s.taskSource == "builtin" || s.taskSource == "tasknotes" { link = " → [[\(((path as NSString).lastPathComponent as NSString).deletingPathExtension)]]" }
    }
    if kind != .task {
        try saveCapture(Capture(), note: words + link, to: .today, in: s, project: kind == .note ? project : nil, at: d)
    }
    for p in Set(touched).sorted() {
        let after = try read(s.root.appendingPathComponent(p)) ?? ""
        let b = before[p] ?? nil
        if b != after { saved.changes.append(Change(path: p, before: b, after: after)) }
    }
    // The new task note first, so taskPath finds it.
    saved.changes.sort { ($0.before == nil ? 0 : 1, $0.path) < ($1.before == nil ? 0 : 1, $1.path) }
    return saved
}

// Takes a save back out: each file goes back to what it held, unless it was changed since (then nothing is
// touched and the error says which).
func undo(_ saved: Saved, in s: VaultSettings) throws {
    for c in saved.changes {
        let now = try read(s.root.appendingPathComponent(c.path))
        if now != c.after { throw FilingError.changed(c.path) }
    }
    for c in saved.changes {
        let url = s.root.appendingPathComponent(c.path)
        if let b = c.before { try write(b, to: url, in: s.root) } else { try FileManager.default.removeItem(at: url) }
    }
}
