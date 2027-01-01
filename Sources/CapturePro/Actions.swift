// The "/" menu (approved mockup "LifeWorld Capture Pro mockup"): save as a task, add to today, read later,
// link a project, add a person, change where it goes. Plus what a task needs: LifeWorld's quick add reading
// of "call Dana friday 3pm", and a task written the way LifeWorld writes one. Pure logic plus file reads.
import Foundation

// MARK: days as "YYYY-MM-DD" (LifeWorld's dates.js, same results)

private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
private func dayDate(_ s: String) -> Date? {
    let p = s.split(separator: "-").compactMap { Int($0) }
    return p.count == 3 ? utc.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) : nil
}
private func dayString(_ d: Date) -> String {
    let c = utc.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}
func addDays(_ day: String, _ n: Int) -> String { dayString(utc.date(byAdding: .day, value: n, to: dayDate(day)!)!) }
private func weekdayOf(_ day: String) -> Int { utc.component(.weekday, from: dayDate(day)!) - 1 }  // 0 = Sunday
private func validDay(_ y: Int, _ m: Int, _ d: Int) -> String? {
    let s = String(format: "%04d-%02d-%02d", y, m, d)
    return dayDate(s).map(dayString) == s ? s : nil  // 2/30 rolls to March, so it isn't a day
}

private let dowNames = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
private let monNames = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]

// The regex groups of the first match ("" for a group that didn't take part), or nil.
private func groups(_ pattern: String, _ s: String) -> [String]? {
    let re = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive), ns = s as NSString
    guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
}

private func dowIndex(_ w: String) -> Int? {
    let x = w.lowercased()
    guard x.count >= 3 else { return nil }
    let one = x.hasSuffix("s") ? String(x.dropLast()) : x
    return dowNames.firstIndex { $0.hasPrefix(x) || (x.hasPrefix(String($0.prefix(3))) && $0.hasPrefix(one)) }
}
private func nextDow(_ today: String, _ idx: Int, skipToday: Bool) -> String {
    var n = (idx - weekdayOf(today) + 7) % 7
    if n == 0 && skipToday { n = 7 }
    return addDays(today, n)
}

// A typed day -> "YYYY-MM-DD" or nil (LifeWorld's parseDayWord).
func parseDayWord(_ w: String, today: String) -> String? {
    var x = w.trimmingCharacters(in: .whitespaces).lowercased()
    if x.hasPrefix("on ") { x = String(x.dropFirst(3)) }
    x = x.replacingOccurrences(of: "[.,]+$", with: "", options: .regularExpression)
    if x.isEmpty { return nil }
    if x == "today" || x == "tonight" { return today }
    if x == "tomorrow" || x == "tmrw" { return addDays(today, 1) }
    if x == "yesterday" { return addDays(today, -1) }
    if x == "next week" { let n = (8 - weekdayOf(today)) % 7; return addDays(today, n == 0 ? 7 : n) }
    if let m = groups("^in ([0-9]{1,3}) (day|days|week|weeks)$", x) { return addDays(today, Int(m[1])! * (m[2].hasPrefix("week") ? 7 : 1)) }
    if let m = groups("^([0-9]{4})-([0-9]{1,2})-([0-9]{1,2})$", x) { return validDay(Int(m[1])!, Int(m[2])!, Int(m[3])!) }
    // A weekday is its next one (a week ahead when it is today); "next <weekday>" adds a week.
    if let m = groups("^(next |this )?([a-z]+)$", x), let i = dowIndex(m[2]) {
        let base = nextDow(today, i, skipToday: true)
        return m[1].lowercased() == "next " && base != addDays(today, 7) ? addDays(base, 7) : base
    }
    let year = Int(today.prefix(4))!
    func ahead(_ mo: Int, _ d: Int) -> String? {
        guard let s = validDay(year, mo, d) else { return nil }
        return s < today ? validDay(year + 1, mo, d) : s
    }
    if let m = groups("^([a-z]{3})[a-z]* ([0-9]{1,2})(?:st|nd|rd|th)?$", x), let mon = monNames.firstIndex(of: m[1]) { return ahead(mon + 1, Int(m[2])!) }
    if let m = groups("^([0-9]{1,2})(?:st|nd|rd|th)? ([a-z]{3})[a-z]*$", x), let mon = monNames.firstIndex(of: m[2]) { return ahead(mon + 1, Int(m[1])!) }
    if let m = groups("^([0-9]{1,2})/([0-9]{1,2})$", x) { return ahead(Int(m[1])!, Int(m[2])!) }
    return nil
}

// A typed clock time -> "HH:MM" or nil. Needs am/pm or a colon; a bare "9" is never guessed.
func parseClock(_ s: String) -> String? {
    let x = s.lowercased().replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
    if x == "noon" { return "12:00" }
    if x == "midnight" { return "00:00" }
    if let m = groups("^([0-9]{1,2})(?::([0-9]{2}))?(am|pm)$", x) {
        var h = Int(m[1])!
        let mi = Int(m[2]) ?? 0
        guard (1...12).contains(h), mi <= 59 else { return nil }
        if m[3] == "pm" && h < 12 { h += 12 }
        if m[3] == "am" && h == 12 { h = 0 }
        return String(format: "%02d:%02d", h, mi)
    }
    if let m = groups("^([0-9]{1,2}):([0-9]{2})$", x), let h = Int(m[1]), let mi = Int(m[2]), h <= 23, mi <= 59 { return String(format: "%02d:%02d", h, mi) }
    return nil
}

private let dayRE = "(today|tonight|tomorrow|tmrw|next week|in [0-9]{1,3} (?:days?|weeks?)|[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}|[0-9]{1,2}/[0-9]{1,2}|(?:next |this )?(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]* [0-9]{1,2}(?:st|nd|rd|th)?|[0-9]{1,2}(?:st|nd|rd|th)? (?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*)"
private let repeatRE = "\\severy (other day|other week|other month|day|daily|weekdays?|week|weekly|month|monthly|year|yearly|[0-9]{1,3} (?:days?|weeks?|months?|years?)|(?:other |2nd |second )?(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*(?:\\s*(?:,|and|&)\\s*(?:mon|tue|wed|thu|fri|sat|sun)[a-z]*)*)\\b"

// What LifeWorld's quick add reads from a task's words.
struct TaskWords: Equatable {
    var title = ""
    var priority: String?
    var due: String?         // day the task is due
    var start: String?       // "starts monday"
    var plannedDay: String?  // a bare day: planned for that day, not due
    var plannedHalf: String? // "am" / "pm"
    var time: String?        // due time
    var startTime: String?
    var repeats = false
}

// LifeWorld's understand(): "call Dana friday 3pm" -> title "Call Dana", due Friday 15:00, afternoon.
// shortcut: "every …" repeats are not read; the words stay in the title and no day is set. Add LifeWorld's
// repeat rules when buyers ask for repeating tasks from the capture window.
func understand(_ text: String, today: String) -> TaskWords {
    var r = TaskWords()
    var s = " \(text) "
    func finish() -> TaskWords {
        r.title = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        if let f = r.title.first { r.title = f.uppercased() + r.title.dropFirst() }
        return r
    }
    // The first match the reader accepts is cut out of the title; a match it can't read stays in the words.
    func cut(_ pattern: String, _ read: ([String]) -> Bool) {
        let re = try! NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        var from = 0
        while true {
            let ns = s as NSString
            guard from < ns.length, let m = re.firstMatch(in: s, range: NSRange(location: from, length: ns.length - from)) else { return }
            let g = (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
            if read(g) { s = ns.replacingCharacters(in: m.range, with: " "); return }
            from = m.range.location + 1
        }
    }
    cut("\\s!(high|low|none|normal)\\b") { r.priority = $0[1].lowercased(); return true }
    cut("\\s(p1|p2|p3|p4)\\b") { r.priority = ["p1": "high", "p2": "normal", "p3": "low", "p4": "none"][$0[1].lowercased()]; return true }
    // A repeat LifeWorld can read ("every sunset" isn't one) leaves its words in the title and sets no day.
    cut(repeatRE) { g in
        let w = g[1].lowercased()
        let days = w.replacingOccurrences(of: "^(other |2nd |second )", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\s*(,|and|&)\\s*", with: ",", options: .regularExpression).split(separator: ",")
        r.repeats = groups("^(other day|other week|other month|day|daily|weekdays?|week|weekly|month|monthly|year|yearly|[0-9]{1,3} [a-z]+)$", w) != nil
            || (!days.isEmpty && days.allSatisfy { dowIndex(String($0)) != nil })
        return false
    }
    if r.repeats { return finish() }
    cut("\\s(?:starts?|start on|starting|from) \(dayRE)\\b") { g in parseDayWord(g[1], today: today).map { r.start = $0 } != nil }
    cut("\\s(?:due|by) \(dayRE)\\b") { g in parseDayWord(g[1], today: today).map { r.due = $0 } != nil }
    // "3pm", "at 9:30am", "4 p.m.", or "at 15:30" / "at noon" (a bare colon time needs "at": "Read Acts 2:38").
    cut("\\s(?:at\\s)?([0-9]{1,2}(?::[0-9]{2})?\\s?(?:am|pm|a\\.m\\.|p\\.m\\.))(?=\\s)") { g in parseClock(g[1]).map { r.time = $0 } != nil }
    if r.time == nil { cut("\\sat\\s([0-9]{1,2}:[0-9]{2}|noon|midnight)(?=\\s)") { g in parseClock(g[1]).map { r.time = $0 } != nil } }
    cut("\\s(?:in the |this )?(morning|afternoon|evening|tonight)\\b") { g in
        let w = g[1].lowercased()
        r.plannedHalf = w == "morning" ? "am" : "pm"
        if w == "tonight" { r.plannedDay = today }
        return true
    }
    cut("\\s(?:on )?\(dayRE)\\b") { g in parseDayWord(g[1], today: today).map { r.plannedDay = $0 } != nil }
    // "starts monday 9am" with no other day: the time goes with the start.
    if r.time != nil && r.start != nil && r.due == nil && r.plannedDay == nil && r.plannedHalf == nil { r.startTime = r.time; r.time = nil }
    if let t = r.time { r.plannedHalf = t < "13:00" ? "am" : "pm" }  // a clock time picks the half
    if r.time != nil && r.due == nil { r.due = r.plannedDay ?? today; r.plannedDay = nil }  // and lives on Due
    if r.plannedHalf != nil && r.plannedDay == nil && r.due == nil { r.plannedDay = today }
    if r.due != nil { r.plannedDay = nil }  // due always wins
    return finish()
}

// "Due Fri, Jan 1, 3:00 PM" / "On tomorrow" / "No day": the line beside "Task" in the window.
func taskWhen(_ r: TaskWords, today: String) -> String {
    func short(_ day: String) -> String {
        if day == today { return "today" }
        if day == addDays(today, 1) { return "tomorrow" }
        let p = day.split(separator: "-").compactMap { Int($0) }
        let wd = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][weekdayOf(day)]
        return "\(wd), \(monNames[p[1] - 1].capitalized) \(p[2])" + (day.prefix(4) == today.prefix(4) ? "" : " \(p[0])")
    }
    func clock(_ t: String) -> String {
        let p = t.split(separator: ":").compactMap { Int($0) }
        return String(format: "%d:%02d %@", p[0] % 12 == 0 ? 12 : p[0] % 12, p[1], p[0] < 12 ? "AM" : "PM")
    }
    if r.repeats { return "Repeats aren't read here yet" }
    if let d = r.due { return "Due \(short(d))" + (r.time.map { ", \(clock($0))" } ?? "") }
    if let d = r.plannedDay { return "On \(short(d))" + (r.plannedHalf.map { $0 == "am" ? ", morning" : ", afternoon" } ?? "") }
    if let d = r.start { return "Starts \(short(d))" }
    return "No day"
}

// MARK: writing a task where LifeWorld keeps them

struct ProjectRef: Hashable {
    var name: String
    var path: String  // vault path without ".md", as LifeWorld links a task's project
}

enum TaskError: LocalizedError {
    case noWords, onlyWhen
    var errorDescription: String? {
        switch self {
        case .noWords: return "Type what needs doing first."
        case .onlyWhen: return "Type what needs doing, not only when."
        }
    }
}

// TaskNotes' time stamp: local time with milliseconds and the offset ("2026-12-26T10:42:05.000-06:00").
func taskStamp(_ d: Date, _ tz: TimeZone = .current) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = tz; f.calendar = Calendar(identifier: .gregorian)
    f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSxxx"
    return f.string(from: d)
}

// The first line is the task (read for its day and time); the lines under it, the selection and where it came
// from go in the task's body. A task note in LifeWorld's tasks folder, with the fields LifeWorld's quick add
// writes; a "- [ ]" line under "## Tasks" in the day's daily note when the vault keeps tasks as checkboxes.
// shortcut: planned_order is left out (most tasks have none), so a new task sorts as LifeWorld sorts unordered ones.
func saveTask(_ c: Capture, note: String, source: String?, project: ProjectRef?, in s: VaultSettings, at d: Date) throws -> String {
    let lines = note.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
    guard let first = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { throw TaskError.noWords }
    let today = formatDate(d, "YYYY-MM-DD")
    let r = understand(oneLine(lines[first]), today: today)
    guard !r.title.isEmpty else { throw TaskError.onlyWhen }
    let body = captureBody(c, note: lines[(first + 1)...].joined(separator: "\n"), source: source, at: d)

    guard s.taskSource == "builtin" || s.taskSource == "tasknotes" else {
        var line = "- [ ] \(r.title)"
        if let project { line += " [[\(project.name)]]" }
        let tag = s.checkboxTag.trimmingCharacters(in: .whitespaces)
        if !tag.isEmpty { line += tag.hasPrefix("#") ? " \(tag)" : " #\(tag)" }
        let day = (r.due.map { String($0.prefix(10)) } ?? r.plannedDay)
        if let day { line += " \(s.planOnDay ? "⏳" : "📅") \(day)" }
        var when = d
        if let p = day?.split(separator: "-").compactMap({ Int($0) }), p.count == 3 {  // that day's daily note
            when = Calendar(identifier: .gregorian).date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) ?? d
        }
        let quote = body.isEmpty ? "" : "\n" + body.components(separatedBy: "\n").map { $0.isEmpty ? "  >" : "  > \($0)" }.joined(separator: "\n")
        return try addToDaily(s, when, heading: "Tasks", entry: line + quote)
    }

    let title = r.title.replacingOccurrences(of: "[\\x00-\\x1f\\x7f]", with: "", options: .regularExpression)
    let base0 = shownText(title).replacingOccurrences(of: "[<>:\"/\\\\|?*#\\[\\]]", with: "", options: .regularExpression)
        .replacingOccurrences(of: "^\\.+|\\.+$", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    let base = base0.isEmpty ? "untitled" : base0
    let folder = s.tasksFolder
    var name = base, n = 2
    while FileManager.default.fileExists(atPath: s.root.appendingPathComponent(joinPath(folder, name + ".md")).path) {
        guard n <= 999 else { name = "\(base.prefix(50))-\(Int(d.timeIntervalSince1970 * 1000))"; break }
        name = "\(base)-\(n)"; n += 1
    }
    let stamp = taskStamp(d)
    var due: String?
    if let day = r.due { due = r.time.map { "\(day)T\($0)" } ?? day }
    var fm = ["---"]
    if !(s.titleInFilename && name == base && title == base) { fm.append("\(s.field("title")): \(yaml(title))") }
    fm += ["\(s.field("status")): \(yaml(s.taskStatus))", "\(s.field("priority")): \(yaml(r.priority ?? s.taskPriority))", "\(s.field("due")):" + (due.map { " \($0)" } ?? "")]
    if let start = r.start { fm.append("\(s.field("scheduled")): " + (r.startTime.map { "\(start)T\($0)" } ?? start)) }
    if let project { fm += ["\(s.field("projects")):", "  - \(yaml("[[\(project.path)]]"))"] }
    fm += ["\(s.field("dateCreated")): \(stamp)", "\(s.field("dateModified")): \(stamp)"]
    // A task with a time rings "At the time", as LifeWorld's new tasks do.
    if r.time != nil {
        fm += ["\(s.field("reminders")):", "  - id: rem_\(Int(d.timeIntervalSince1970 * 1000))", "    type: relative", "    relatedTo: due", "    offset: PT0M"]
    }
    fm += ["tags:", "  - \(yaml(s.taskTag))"]
    if let p = r.plannedDay { fm.append("planned_day: \(p)") }
    if let h = r.plannedHalf, r.plannedDay != nil || r.due != nil { fm.append("planned_half: \(h)") }
    fm.append("---")
    let path = joinPath(folder, name + ".md")
    try write(fm.joined(separator: "\n") + "\n\n" + (body.isEmpty ? "" : body + "\n"), to: s.root.appendingPathComponent(path), in: s.root)
    return path
}

// MARK: what the menu lists

private let closedProjects = ["done", "failed", "dropped", "idea", "cold-storage", "backlog"]  // as LifeWorld's task-card picker

// Areas, then open projects, each A to Z: notes right in LifeWorld's projects folder with "type: project" or "type: area".
func openProjects(_ s: VaultSettings) -> [ProjectRef] {
    let dir = s.root.appendingPathComponent(s.projectsFolder)
    let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    var out: [(ProjectRef, Bool)] = []
    for f in files where f.pathExtension == "md" {
        guard let text = try? String(contentsOf: f, encoding: .utf8) else { continue }
        let type = frontmatterValue(text, "type")?.lowercased(), status = frontmatterValue(text, "status")?.lowercased() ?? ""
        guard type == "project" || type == "area", type == "area" || !closedProjects.contains(status) else { continue }
        let name = f.deletingPathExtension().lastPathComponent
        out.append((ProjectRef(name: name, path: joinPath(s.projectsFolder, name)), type == "area"))
    }
    return out.sorted { ($0.1 ? 0 : 1, $0.0.name.lowercased()) < ($1.1 ? 0 : 1, $1.0.name.lowercased()) }.map(\.0)
}

// The notes in a type's folder and below, A to Z.
// shortcut: names only, not aliases (that means reading every note); read them if people ask.
func notesIn(_ folder: String, _ s: VaultSettings) -> [String] {
    let dir = s.root.appendingPathComponent(folder)
    let files = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?.compactMap { $0 as? URL } ?? []
    return Set(files.filter { $0.pathExtension == "md" }.map { $0.deletingPathExtension().lastPathComponent })
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
}

// Every note in the vault (path with ".md"), for "Change where it goes". Hidden folders (.obsidian, .trash) are left out.
func vaultNotes(_ s: VaultSettings) -> [String] {
    let root = s.root.standardizedFileURL.path + "/"
    let files = FileManager.default.enumerator(at: s.root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?.compactMap { $0 as? URL } ?? []
    return files.filter { $0.pathExtension == "md" }.map { $0.standardizedFileURL.path.replacingOccurrences(of: root, with: "") }
        .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
}

// MARK: the menu itself

enum MenuMode { case actions, projects, people, at, places, links }

enum MenuPick: Hashable {
    case dest(Destination), open(MenuMode), project(ProjectRef), type(String), own(String, NoteType), link(String)
}

struct MenuItem: Identifiable, Hashable {
    var icon: String
    var title: String
    var detail = ""
    var pick: MenuPick
    var id: String { "\(pick)" }
}

// The rows for what's typed after the "/": the actions, or a list to pick from, narrowed by the words.
func menuItems(_ mode: MenuMode, _ query: String, projects: [ProjectRef] = [], types: [NoteType] = [], own: [String: [String]] = [:], notes: [String] = [], readLaterOn: Bool = true) -> [MenuItem] {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    func has(_ s: String) -> Bool { q.isEmpty || s.lowercased().contains(q) }
    switch mode {
    case .actions:
        return [
            MenuItem(icon: "checkmark.square", title: "Save as a task", detail: "sets the day from your words", pick: .dest(.task)),
            MenuItem(icon: "sun.max", title: "Add to today's note", pick: .dest(.today)),
            MenuItem(icon: "clock", title: "Read later", detail: readLaterOn ? "Read later list" : "Inbox, marked to read", pick: .dest(.readLater)),
            MenuItem(icon: "square.grid.2x2", title: "Link a project", pick: .open(.projects)),
            MenuItem(icon: "person", title: "Add a person", pick: .open(.people)),
            MenuItem(icon: "arrow.down.to.line", title: "Change where it goes", pick: .open(.places)),
        ].filter { has($0.title) }
    case .projects:
        return projects.filter { has($0.name) }.prefix(8).map { MenuItem(icon: "square.grid.2x2", title: $0.name, pick: .project($0)) }
    case .people:  // "Add a person" in the "/" menu: the @ list with Person already picked
        return atItems("person/\(query)", types: types, own: own, notes: notes)
    case .at:
        return atItems(query, types: types, own: own, notes: notes)
    case .places:
        let fixed: [Destination] = [.today, .inbox, .task, .readLater]
        let places = fixed.filter { has($0.label) }.map { MenuItem(icon: $0.icon, title: $0.label, pick: .dest($0)) }
        guard !q.isEmpty else { return places }
        let found = notes.filter { ($0 as NSString).lastPathComponent.lowercased().contains(q) }.prefix(6)
            .map { MenuItem(icon: "doc.text", title: Destination.note($0).label, detail: ($0 as NSString).deletingLastPathComponent, pick: .dest(.note($0))) }
        return places + found
    case .links:
        guard !q.isEmpty else { return [] }
        var out = notes.filter { linkName($0).lowercased().contains(q) }.prefix(8)
            .map { MenuItem(icon: "doc.text", title: linkName($0), detail: ($0 as NSString).deletingLastPathComponent, pick: .link($0)) }
        let typed = noteName(query)
        if !typed.isEmpty, !notes.contains(where: { linkName($0).lowercased() == typed.lowercased() }) {
            out.append(MenuItem(icon: "plus", title: "Link to “\(typed)”", detail: "no note yet", pick: .link(typed)))
        }
        return out
    }
}

// The @ list, as LifeWorld's: "" lists the types; "pe" the types starting so, then the notes of every type;
// "Person/st" that type's notes, with "Add “St” as a new Person" when none is called that; "Note/" any note.
// A new note is offered only after its type, so Return after "Ping @team" never makes one.
// No rows after a space closes the list: the @ was just text ("Ping @team tomorrow").
func atItems(_ query: String, types: [NoteType], own: [String: [String]], notes: [String]) -> [MenuItem] {
    if query.hasPrefix(" ") { return [] }  // "@ " is plain text
    let low = { (s: String) in s.trimmingCharacters(in: .whitespaces).lowercased() }
    func add(_ name: String, _ t: NoteType) -> MenuItem { MenuItem(icon: "plus", title: "Add “\(name)” as a new \(t.name)", pick: .own(name, t)) }
    if let slash = query.firstIndex(of: "/") {
        let picked = low(String(query[..<slash])), q = String(query[query.index(after: slash)...]), name = noteName(q)
        let lost = q.filter { $0 == " " }.count >= 4  // four spaces in with nothing found: a sentence ("Juan de la Cruz" has three)
        if picked == "note" {
            guard !low(q).isEmpty else { return [] }
            let hits = found(notes, low(q), name: linkName)
            return hits.isEmpty && lost ? [] : hits.prefix(8).map { MenuItem(icon: "doc.text", title: linkName($0), detail: ($0 as NSString).deletingLastPathComponent, pick: .link($0)) }
        }
        guard let t = types.first(where: { ([$0.name] + $0.aliases).contains { low($0) == picked } }) else { return [] }
        let hits = found(own[t.name] ?? [], low(q)) { $0 }  // trimmed: a space after a whole name still finds it
        if hits.isEmpty && lost { return [] }
        var out = hits.prefix(7).map { MenuItem(icon: typeIcon(t), title: $0, pick: .own($0, t)) }
        if !name.isEmpty, !hits.contains(where: { noteName($0).lowercased() == name.lowercased() }) { out.append(add(name, t)) }
        return out
    }
    let q = query.lowercased()
    let typeRows = (types + [NoteType(name: "Note", folder: "")]).filter { ([$0.name] + $0.aliases).contains { $0.lowercased().hasPrefix(q) } }
        .map { MenuItem(icon: typeIcon($0), title: $0.name, detail: "›", pick: .type($0.name)) }
    if q.isEmpty { return typeRows }
    // Not trimmed, as in LifeWorld: "steph " finds "Steph Ango" but not "Steph", so a space after a whole name ends the list.
    let hits = found(types.flatMap { t in (own[t.name] ?? []).map { (name: $0, type: t) } }, q) { $0.name }
    if hits.isEmpty && q.contains(" ") { return [] }
    let exact = hits.filter { $0.name.lowercased() == low(q) }
    let rows = (exact + hits.filter { $0.name.lowercased() != low(q) }).map { MenuItem(icon: typeIcon($0.type), title: $0.name, detail: $0.type.name, pick: .own($0.name, $0.type)) }
    return Array((typeRows + rows).prefix(8))
}

// What's typed found as LifeWorld finds notes: a word of the name starts with it ("plan the" finds "Plan the garden"),
// names that start with it first, then A to Z. `q` is in small letters.
func found<T>(_ items: [T], _ q: String, name: (T) -> String) -> [T] {
    func starts(_ n: String) -> Bool {
        let s = n.lowercased()
        if s.hasPrefix(q) { return true }
        var from = s.startIndex
        while let r = s.range(of: #"[\s.-]+"#, options: .regularExpression, range: from..<s.endIndex) {
            if s[r.upperBound...].hasPrefix(q) { return true }
            from = r.upperBound
        }
        return false
    }
    func first(_ x: T) -> Int { name(x).lowercased().hasPrefix(q) ? 0 : 1 }
    return items.filter { starts(name($0)) }.sorted {
        first($0) != first($1) ? first($0) < first($1) : name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending
    }
}

// A type's icon, as LifeWorld picks it from the type's name or other names; a bookmark for any other type.
func typeIcon(_ t: NoteType) -> String {
    let icons = ["person": "person", "project": "folder", "goal": "target", "habit": "repeat", "topic": "number", "video": "film", "movie": "film",
                 "source": "book", "company": "building.2", "place": "mappin.and.ellipse", "location": "mappin.and.ellipse", "note": "doc.text"]
    for n in [t.name] + t.aliases { if let i = icons[n.lowercased().replacingOccurrences(of: "[-_ ]", with: "", options: .regularExpression)] { return i } }
    return "bookmark"
}

// A note's name as a [[link]] writes it: no folder, no ".md".
func linkName(_ path: String) -> String {
    let name = (path as NSString).lastPathComponent
    return name.hasSuffix(".md") ? String(name.dropLast(3)) : name
}
