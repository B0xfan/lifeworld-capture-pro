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
    var changes: [Change] = []  // only for Undo and Edit right after saving, so not kept in the app's list
    enum CodingKeys: String, CodingKey { case id, at, words, kind, title, when, heard, day, project, projectName }
}

enum FilingError: LocalizedError {
    case changed(String)
    var errorDescription: String? {
        switch self { case .changed(let p): return "\(p) was changed since, so it was left as it is. Remove the capture there by hand." }
    }
}

private let todoWords = "call|phone|text|email|e-mail|mail|buy|order|get|pick up|book|pay|send|remind me|remember to|need to|have to|must|should|don't forget|schedule|fix|finish|check|ask|tell|write|clean|make"

// Spoken times as Capture Pro reads typed ones: "at three" -> "at 3pm". A bare hour 1 to 6 is afternoon, 7 to 11
// morning, as people say them out loud, unless "(in the / this) morning / afternoon / evening" or "tonight" follows (after a
// day word too: "at seven tomorrow evening"); any other
// word after it must be a day or a joining word ("at one point", "at three forks" are no time).
// shortcut: "half past", "quarter to" are not read.
func spokenTimes(_ s: String) -> String {
    let nums = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]
    var out = s
    let re = try! NSRegularExpression(pattern: "\\bat (one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|[0-9]{1,2})(?::([0-9]{2}))?( ?o'clock)?(?! ?(?:[0-9]|am|pm|a\\.m\\.|p\\.m\\.|:))\\b(?:(?=\\s+(?:(?:today|tomorrow|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\\s+)?((?:in the |this )?(?:morning|afternoon|evening)|tonight|at night)\\b)|(?!\\s+(?!(?:on|today|tomorrow|and|to|for|about|with|this|next|please|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\\b)[a-z]))", options: .caseInsensitive)
    for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
        let ns = s as NSString
        let w = ns.substring(with: m.range(at: 1)).lowercased()
        guard let h = nums[w] ?? Int(w), (1...12).contains(h) else { continue }
        let mins = m.range(at: 2).location == NSNotFound ? "" : ":" + ns.substring(with: m.range(at: 2))
        let half = m.range(at: 4).location == NSNotFound ? nil : ns.substring(with: m.range(at: 4)).lowercased()
        let pm = half.map { !$0.contains("morning") } ?? (h == 12 || h <= 6)
        let r = Range(m.range, in: out)!
        out.replaceSubrange(r, with: "at \(h)\(mins)\(pm ? "pm" : "am")")
    }
    return out
}

// The first sentence: the task's name. "Dr. Smith" does not end one, nor does "3 p.m." unless a capital follows
// ("at 3 p.m. on Friday" is one sentence); "p.m." keeps its last dot, so it still reads as a time.
func firstSentence(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    let ends = try! NSRegularExpression(pattern: "(?<!\\b(?:[Dd]r|[Mm]rs?|[Mm]s|[Ss]t|[Jj]r|[Ss]r|vs))[.!?](?:\\s+|$)")
    let ns = t as NSString
    for m in ends.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
        let first = ns.substring(to: m.range.location)
        guard first.range(of: "\\b[aApP]\\.[mM]$", options: .regularExpression) != nil else { return first }
        let next = m.range.upperBound < ns.length ? ns.substring(with: NSRange(location: m.range.upperBound, length: 1)) : ""
        if next.isEmpty || next.first!.isUppercase { return first + "." }
    }
    return t
}

// "task ..." or "note ..." said first chooses; else a day, a time or a to-do word makes it both, anything else
// a note. Returns the words without the choosing word. `todo` is the on-device model's answer when it has one.
func guessKind(_ words0: String, today: String, todo: Bool? = nil) -> (SaveAs, String) {
    let words = words0.trimmingCharacters(in: .whitespacesAndNewlines)
    if let m = words.range(of: "^(task|note)\\b[\\s,.:;-]*", options: [.regularExpression, .caseInsensitive]) {
        let rest = String(words[m.upperBound...])
        let kind: SaveAs = words.lowercased().hasPrefix("task") ? .task : .note
        return (kind, rest.isEmpty ? words : rest.prefix(1).uppercased() + rest.dropFirst())  // "Note" alone is the note
    }
    // "this morning" alone is when it happened, not a day for a task.
    let probe = oneLine(firstSentence(words)).replacingOccurrences(of: "\\b(in the |this )?(morning|afternoon|evening)\\b", with: " ", options: [.regularExpression, .caseInsensitive])
    let r = understand(spokenTimes(probe), today: today)
    if r.due != nil || r.plannedDay != nil || r.start != nil || r.time != nil { return (.both, words) }
    if words.range(of: "^(please )?(\(todoWords))\\b", options: [.regularExpression, .caseInsensitive]) != nil { return (.both, words) }
    return (todo == true ? .both : .note, words)
}

// Writes one recording. `day` (from Edit) replaces the day that was heard; no day at all means today.
func file(_ words0: String, as kind0: SaveAs, day: String? = nil, project: ProjectRef? = nil, in s: VaultSettings, at d: Date = Date()) throws -> Saved {
    let words = words0.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { throw TaskError.noWords }
    let today = formatDate(d, "YYYY-MM-DD")
    var kind = kind0
    // The task is the first sentence; one that says only when ("Tomorrow. Call the bank.") lends its day to the
    // next. Words with nothing to do in them are saved as a note, never refused (a refused recording retries forever).
    var first = firstSentence(words)
    if kind != .note, understand(spokenTimes(oneLine(first)), today: today).title.isEmpty {
        let rest = String(words.dropFirst(first.count)).trimmingCharacters(in: CharacterSet(charactersIn: ".!?").union(.whitespacesAndNewlines))
        if !rest.isEmpty { first = firstSentence(rest) + " " + first }
        if understand(spokenTimes(oneLine(first)), today: today).title.isEmpty { kind = .note }  // "Friday. At three."
    }
    var saved = Saved(at: d, words: words, kind: kind, title: noteName(firstSentence(words), max: 60), when: "", day: day, project: project?.path, projectName: project?.name)
    var line = spokenTimes(oneLine(first))
    var r = understand(line, today: today)
    // A day picked in Edit goes first, so it is read before any day word left in the name ("Move Friday meeting to Monday").
    if r.repeats { }  // shortcut: repeats are not read (as on the Mac), so they go in as said with no day; read them when the Mac does
    else if let day { line = "on \(day) " + r.title + (r.time.map { " at \($0)" } ?? "") + (r.priority.map { " !\($0)" } ?? "") }
    else if r.due == nil && r.plannedDay == nil && r.start == nil { line += " today" }
    else { saved.heard = line.replacingOccurrences(of: r.title, with: "", options: .caseInsensitive).trimmingCharacters(in: .whitespaces) }
    r = understand(line, today: today)

    // The files this save may change, read first. A checkbox task goes in its day's daily note.
    var paths = [vaultPath(dailyURL(s, d), s)]
    if kind != .note { paths.append(vaultPath(dailyURL(s, dayNoon(r.due ?? r.plannedDay ?? r.start ?? today, d)), s)) }
    var before: [String: String?] = [:]
    for p in paths { before.updateValue(try read(s.root.appendingPathComponent(p)), forKey: p) }

    var touched = paths
    var taskFile: String?
    do {
        var link = ""
        if kind != .note {
            saved.title = r.title
            saved.when = taskWhen(r, today: today)
            let path = try saveTask(Capture(), note: line + "\n" + words, source: nil, project: project, in: s, at: d)
            taskFile = path
            if before[path] == nil { before.updateValue(nil, forKey: path); touched.append(path) }  // a new task note
            if s.taskSource == "builtin" || s.taskSource == "tasknotes" { link = " → [[\(((path as NSString).lastPathComponent as NSString).deletingPathExtension)]]" }
        }
        if kind != .task {
            try saveCapture(Capture(), note: words + link, to: .today, in: s, project: kind == .note ? project : nil, at: d)
        }
    } catch {
        // All or nothing: a task written before the note failed is taken back out, so the retry adds no second one.
        if let p = taskFile {
            let url = s.root.appendingPathComponent(p)
            if let b = before[p] ?? nil { try? write(b, to: url, in: s.root) } else { try? FileManager.default.removeItem(at: url) }
        }
        throw error
    }
    for p in Set(touched).sorted() {
        let b = before[p] ?? nil
        // A daily note that is still missing (a task-only save) is no change; recording it as "" blocked Undo.
        guard let after = try read(s.root.appendingPathComponent(p)), b != after else { continue }
        saved.changes.append(Change(path: p, before: b, after: after))
    }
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
