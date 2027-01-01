// Everything that touches the vault: finding it, reading LifeWorld's and Obsidian's settings, and writing
// captures. Pure logic plus plain file reads and writes, so the self-test runs all of it on a scratch vault.
import Foundation

// Where a capture came from. Filled by Context.swift; the self-test builds them by hand.
struct Capture {
    enum Kind { case page, video, mail, song, other, none }
    var kind: Kind = .none
    var app = ""            // "Safari", "Numbers"
    var title = ""          // page title, mail subject, song, window title
    var link: String?       // page URL (no timestamp), message:// link, song link
    var site: String?       // "Slow Reads" or the host
    var author: String?     // page author, mail sender, song artist, video channel
    var published: String?  // YYYY-MM-DD
    var seconds: Int?       // video or song position
    var words: Int?         // the page's article, when the browser let us read it
    var selection = ""
    var embeds: [String] = []  // picture files already in the vault, shown under the line; set by saveCapture
}

// A LifeWorld type whose notes live in a folder (Person, Project, Place…): what the @ list offers.
struct NoteType: Hashable { var name: String; var aliases: [String] = []; var folder: String }
// A note picked in the @ list: made in its type's folder on save if it isn't there yet.
struct OwnLink: Hashable { var name: String; var type: NoteType }

// A picture added to a capture: its bytes and file extension ("png", "jpg").
struct Picture: Equatable { var data: Data; var ext: String }

struct VaultSettings {
    var root: URL
    var name: String { root.lastPathComponent }
    var dailyFolder = ""
    var dailyFormat = "YYYY-MM-DD"
    var dailyTemplate = ""      // vault path without ".md", as Obsidian stores it
    var heading = "Quick notes"
    var newestOnTop = false
    var inboxFolder = "Inbox"
    var sourceFolder = ""       // LifeWorld's Source type folder; "" = Inbox/Sources
    var personFolder = ""       // LifeWorld's Person type folder; "" = Inbox/People
    var props: [String: [(String, String)]] = [:]  // each type's starting properties, as LifeWorld gives a new note
    // Tasks and projects, from LifeWorld's settings (Your vault, Projects) and its task fields.
    var tasksFolder = "Tasks"
    var projectsFolder = "Projects"
    var taskSource = "builtin"      // "builtin"/"tasknotes": a note per task; anything else: a "- [ ]" line in the daily note
    var taskTag = "task"
    var taskStatus = "open"
    var taskPriority = "normal"
    var titleInFilename = true
    var fields: [String: String] = [:]  // task properties renamed in TaskNotes' field mapping
    var planOnDay = false           // "Placing on a day" set to plan: checkbox tasks get ⏳, not 📅
    var checkboxTag = ""
    var attachmentFolder = "/"      // Obsidian's "Default location for new attachments": "/", "./", "./sub" or a folder
    func field(_ key: String) -> String { fields[key] ?? key }

    var readLaterTag = "read-later"  // the first of LifeWorld's "Tags that count"
    var readLaterOn = true         // LifeWorld's Read later part (on unless switched off)

    var sourcesDir: String { sourceFolder.isEmpty ? joinPath(inboxFolder, "Sources") : sourceFolder }
    // Always the inbox, not the Video type's folder (often a movie library): you file each video yourself.
    var videosDir: String { joinPath(inboxFolder, "Videos") }
    var peopleDir: String { personFolder.isEmpty ? joinPath(inboxFolder, "People") : personFolder }
    var noteTypes: [NoteType] = []  // LifeWorld's types that make a note in a folder, in its settings order
    // The @ list's types: Person always among them, since captured authors get Person notes anyway.
    var atTypes: [NoteType] {
        noteTypes.contains { $0.name.lowercased() == "person" } ? noteTypes
            : noteTypes + [NoteType(name: "Person", aliases: ["contact", "people"], folder: peopleDir)]
    }
    // The frontmatter lines a new note of this type starts with ("type: person" when LifeWorld gives none).
    func startLines(_ type: String) -> [String] {
        let p = props[type] ?? []
        return p.isEmpty ? ["type: \(type.lowercased())"] : p.map { "\($0.0): \(yaml($0.1))" }
    }
}

enum VaultError: LocalizedError {
    case noVault, unreadable(String), outside(String), badSettings(String)
    var errorDescription: String? {
        switch self {
        case .noVault: return "No Obsidian vault with LifeWorld was found."
        case .unreadable(let p): return "Could not read \(p), so nothing was written to it."
        case .outside(let p): return "\(p) is outside the vault, so nothing was written."
        case .badSettings(let p): return "The settings file \(p) could not be read, so nothing was saved."
        }
    }
}

// MARK: finding the vault and its settings

// No file: nil, so defaults apply. A file that is there but can't be read (damaged, half-written) is an error.
private func json(_ url: URL) throws -> [String: Any]? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    guard let d = try? Data(contentsOf: url), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    else { throw VaultError.badSettings(url.pathComponents.suffix(2).joined(separator: "/")) }
    return o
}
// A folder as typed -> "a/b": no leading, trailing or doubled slash, no "." or ".." step (LifeWorld's rule).
private func cleanFolder(_ v: Any?) -> String {
    ((v as? String) ?? "").trimmingCharacters(in: .whitespaces).split(separator: "/").filter { $0 != "." && $0 != ".." }.joined(separator: "/")
}

// The tag LifeWorld's Read later list looks for first: its "Tags that count" as a list or comma text, without "#" or an end "/".
func readLaterTag(_ v: Any?) -> String {
    let all = (v as? [Any])?.compactMap { $0 as? String } ?? (v as? String)?.components(separatedBy: ",") ?? []
    return all.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "^#|/+$", with: "", options: .regularExpression) }
        .first { !$0.isEmpty } ?? "read-later"
}
// Minutes to read at 230 words a minute. Under 200 words gives none, as in LifeWorld: it is more likely a
// login page, a teaser or a page still loading than a one-minute read.
func readingMinutes(_ words: Int?) -> Int? {
    guard let words, words >= 200 else { return nil }
    return Int((Double(words) / 230).rounded())
}

// The vault LifeWorld is installed in: the open one first, else the most recently used. `obsidianJSON` is
// Obsidian's own list of vaults (the self-test passes a scratch one).
func findVault(obsidianJSON: URL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/obsidian/obsidian.json")) -> URL? {
    guard let vaults = (try? json(obsidianJSON))?["vaults"] as? [String: [String: Any]] else { return nil }
    let fm = FileManager.default
    let withLW = vaults.values.compactMap { v -> (URL, Bool, Double)? in
        guard let p = v["path"] as? String else { return nil }
        let u = URL(fileURLWithPath: p)
        guard fm.fileExists(atPath: u.appendingPathComponent(".obsidian/plugins/lifeworld").path) else { return nil }
        return (u, (v["open"] as? Bool) ?? false, (v["ts"] as? Double) ?? 0)
    }
    return withLW.sorted { ($0.1 ? 1 : 0, $0.2) > ($1.1 ? 1 : 0, $1.2) }.first?.0
}

// Daily notes from the free LifeWorld Capture plugin's own choices when it has them, else Obsidian's Daily
// notes settings; folders from LifeWorld's Source and Video types. Read only: never writes any settings file.
func readSettings(_ root: URL) throws -> VaultSettings {
    var s = VaultSettings(root: root)
    let obs = root.appendingPathComponent(".obsidian")
    if let dn = try json(obs.appendingPathComponent("daily-notes.json")) {
        s.dailyFolder = cleanFolder(dn["folder"])
        if let f = dn["format"] as? String, !f.trimmingCharacters(in: .whitespaces).isEmpty { s.dailyFormat = f }
        s.dailyTemplate = cleanFolder(dn["template"])
    }
    if let cap = try json(obs.appendingPathComponent("plugins/lifeworld-capture/data.json")) {
        if !cleanFolder(cap["dailyFolder"]).isEmpty { s.dailyFolder = cleanFolder(cap["dailyFolder"]) }
        if let f = cap["dailyFormat"] as? String, !f.isEmpty { s.dailyFormat = f }
        if !cleanFolder(cap["dailyTemplate"]).isEmpty { s.dailyTemplate = cleanFolder(cap["dailyTemplate"]) }
        if let h = cap["heading"] as? String { s.heading = headingName(h) }
        s.newestOnTop = (cap["newestOnTop"] as? Bool) ?? false
        if !cleanFolder(cap["inboxFolder"]).isEmpty { s.inboxFolder = cleanFolder(cap["inboxFolder"]) }
    }
    if let a = (try json(obs.appendingPathComponent("app.json")))?["attachmentFolderPath"] as? String, !a.isEmpty { s.attachmentFolder = a }
    let lw = try json(obs.appendingPathComponent("plugins/lifeworld/data.json"))
    let types = ((lw?["lifeworld"] as? [String: Any])?["bullets"] as? [String: Any])?["types"] as? [[String: Any]] ?? []
    func folder(_ name: String) -> String { cleanFolder(types.first { ($0["name"] as? String) == name }?["folder"]) }
    s.sourceFolder = folder("Source")
    s.personFolder = folder("Person")
    for t in types {
        guard let name = t["name"] as? String else { continue }
        if let p = t["props"] as? [String: Any] { s.props[name] = p.keys.sorted().compactMap { k in (p[k] as? String).map { (k, $0) } } }
        // A type with no folder yet: Person and Source have Capture Pro's own; LifeWorld asks for the others, so they wait.
        guard (t["where"] as? String) == "folder", !s.noteTypes.contains(where: { $0.name.lowercased() == name.lowercased() }) else { continue }
        let f = cleanFolder(t["folder"]), low = name.lowercased()
        let dir = !f.isEmpty ? f : low == "person" ? s.peopleDir : low == "source" ? s.sourcesDir : ""
        if !dir.isEmpty { s.noteTypes.append(NoteType(name: name, aliases: (t["aliases"] as? [Any])?.compactMap { $0 as? String } ?? [], folder: dir)) }
    }
    let rl = (lw?["read-later"] as? [String: Any])?["tags"]
    s.readLaterTag = readLaterTag(rl)
    s.readLaterOn = ((lw?["lifeworld"] as? [String: Any])?["parts"] as? [String: Any])?["read-later"] as? Bool != false
    let lwVault = (lw?["lifeworld"] as? [String: Any])?["vault"] as? [String: Any]
    let folders = lwVault?["folders"] as? [String: Any]
    if !cleanFolder(folders?["tasks"]).isEmpty { s.tasksFolder = cleanFolder(folders?["tasks"]) }
    if !cleanFolder(folders?["projects"]).isEmpty { s.projectsFolder = cleanFolder(folders?["projects"]) }
    s.planOnDay = (lwVault?["placeOnDay"] as? String) == "plan"
    let pj = lw?["a4-projects"] as? [String: Any] ?? [:]
    if let v = pj["source"] as? String, !v.isEmpty { s.taskSource = v }
    s.checkboxTag = (pj["cbTag"] as? String) ?? ""
    // Task fields: TaskNotes' own settings when it has a field mapping, else the copy LifeWorld keeps (its rule).
    var tn = pj["tnSnapshot"] as? [String: Any] ?? [:]
    if let own = try? json(obs.appendingPathComponent("plugins/tasknotes/data.json")), own["fieldMapping"] is [String: Any] { tn = own }
    if let v = tn["taskTag"] as? String, !v.isEmpty { s.taskTag = v }
    if let v = tn["defaultTaskStatus"] as? String, !v.isEmpty { s.taskStatus = v }
    if let v = tn["defaultTaskPriority"] as? String, !v.isEmpty { s.taskPriority = v }
    s.titleInFilename = (tn["storeTitleInFilename"] as? Bool) != false
    for (k, v) in tn["fieldMapping"] as? [String: Any] ?? [:] {
        if let v = v as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty { s.fields[k] = v }
    }
    return s
}

// MARK: text helpers (ported from LifeWorld Capture's main.js, same output)

func joinPath(_ folder: String, _ name: String) -> String {
    let f = folder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    return f.isEmpty ? name : "\(f)/\(name)"
}
func headingName(_ h: String) -> String {
    let n = h.replacingOccurrences(of: "^#+\\s*", with: "", options: .regularExpression)
        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    return n.isEmpty ? "Quick notes" : n
}

// Moment-style date format: the tokens daily note formats use, and [literal] text.
func formatDate(_ d: Date, _ fmt: String) -> String {
    let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: d)
    let en = DateFormatter(); en.locale = Locale(identifier: "en_US_POSIX")
    func p2(_ n: Int?) -> String { String(format: "%02d", n ?? 0) }
    let tokens: [(String, () -> String)] = [
        ("YYYY", { String(c.year!) }), ("YY", { String(String(c.year!).suffix(2)) }),
        ("MMMM", { en.monthSymbols[c.month! - 1] }), ("MMM", { en.shortMonthSymbols[c.month! - 1] }),
        ("MM", { p2(c.month) }), ("M", { String(c.month!) }),
        ("dddd", { en.weekdaySymbols[c.weekday! - 1] }), ("ddd", { en.shortWeekdaySymbols[c.weekday! - 1] }),
        ("Do", { let n = c.day!; return "\(n)" + ((11...13).contains(n) ? "th" : [1: "st", 2: "nd", 3: "rd"][n % 10] ?? "th") }),
        ("DD", { p2(c.day) }), ("D", { String(c.day!) }),
        ("HH", { p2(c.hour) }), ("mm", { p2(c.minute) }), ("ss", { p2(c.second) }),
    ]
    var out = "", i = fmt.startIndex
    outer: while i < fmt.endIndex {
        if fmt[i] == "[", let close = fmt[i...].firstIndex(of: "]") {
            out += fmt[fmt.index(after: i)..<close]; i = fmt.index(after: close); continue
        }
        for (t, v) in tokens where fmt[i...].hasPrefix(t) { out += v(); i = fmt.index(i, offsetBy: t.count); continue outer }
        out.append(fmt[i]); i = fmt.index(after: i)
    }
    return out
}

// LifeWorld Today's renderTemplate: {{date}}, {{date:fmt}}, {{time}}, {{time:fmt}}, {{title}}.
func renderTemplate(_ tpl: String, _ d: Date, title: String) -> String {
    var s = tpl
    for key in ["date", "time"] {
        let re = try! NSRegularExpression(pattern: "\\{\\{\\s*\(key)\\s*:\\s*([^}]+?)\\s*\\}\\}")
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            let r = Range(m.range, in: s)!, f = String(s[Range(m.range(at: 1), in: s)!])
            s.replaceSubrange(r, with: formatDate(d, f))
        }
    }
    return s.replacingOccurrences(of: "\\{\\{\\s*date\\s*\\}\\}", with: formatDate(d, "YYYY-MM-DD"), options: .regularExpression)
        .replacingOccurrences(of: "\\{\\{\\s*time\\s*\\}\\}", with: formatDate(d, "HH:mm"), options: .regularExpression)
        .replacingOccurrences(of: "\\{\\{\\s*title\\s*\\}\\}", with: title, options: .regularExpression)
}

// Puts `entry` (one bullet, maybe with indented lines under it) at the end of the list under "## <heading>",
// or opens the heading: "Quick notes" at the top of the body under the frontmatter, any other at the end.
// Same rules as LifeWorld Capture's insertUnderHeading; never writes inside the frontmatter.
func insertUnderHeading(_ text0: String, heading: String, entry: String, newestOnTop: Bool = false) -> String {
    let name = headingName(heading), headingLine = "## \(name)"
    let text = text0.replacingOccurrences(of: "\r\n", with: "\n")
    var fmEnd = text.startIndex
    if text.hasPrefix("---\n"), let close = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
        fmEnd = text[close.upperBound...].firstIndex(of: "\n").map { text.index(after: $0) } ?? text.endIndex
    }
    let head = String(text[..<fmEnd]), body = String(text[fmEnd...])
    var lines = body.components(separatedBy: "\n")
    let isHeading = { (l: String) in l.hasPrefix(headingLine) && l.dropFirst(headingLine.count).allSatisfy { $0 == " " || $0 == "\t" } }
    guard let h = lines.firstIndex(where: isHeading) else {
        if name == "Quick notes" {
            let rest = body.replacingOccurrences(of: "^(?:[ \\t]*\\n)+", with: "", options: .regularExpression)
            let lead = head.isEmpty ? "" : "\n"
            if rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "\(head)\(lead)\(headingLine)\n\n\(entry)\n" }
            return "\(head)\(lead)\(headingLine)\n\n\(entry)\n\n\(rest.hasSuffix("\n") ? rest : rest + "\n")"
        }
        let trimmed = text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        return "\(trimmed)\(trimmed.isEmpty ? "" : "\n\n")\(headingLine)\n\n\(entry)\n"
    }
    var i = h + 1
    while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
    let first = i
    var last = -1
    while i < lines.count, lines[i].range(of: "^\\s*[-*+] ", options: .regularExpression) != nil
            || (last != -1 && lines[i].range(of: "^\\s{2,}\\S", options: .regularExpression) != nil) { last = i; i += 1 }
    if last == -1 {
        var rest = Array(lines[(h + 1)...])
        while let f = rest.first, f.trimmingCharacters(in: .whitespaces).isEmpty { rest.removeFirst() }
        var out = Array(lines[...h]) + ["", entry]
        if !rest.isEmpty { out += [""] + rest }
        var s = out.joined(separator: "\n"); if !s.hasSuffix("\n") { s += "\n" }
        return head + s
    }
    lines.insert(entry, at: newestOnTop ? first : last + 1)
    return head + lines.joined(separator: "\n")
}

// A name a file and a [[link]] can hold: drops / \ : * ? " < > | # ^ [ ] and control characters.
func noteName(_ s: String, max: Int = 80) -> String {
    var t = s.replacingOccurrences(of: "[\\\\/:*?\"<>|#^\\[\\]\\x00-\\x1f]", with: " ", options: .regularExpression)
        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: "^\\.+", with: "", options: .regularExpression)
        .replacingOccurrences(of: "[.\\s]+$", with: "", options: .regularExpression)
    if t.count > max {
        let cut = String(t.prefix(max))
        if let sp = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: sp) > max / 2 { t = String(cut[..<sp]) } else { t = cut }
    }
    return t
}
// A link safe inside (markdown) parentheses: spaces, brackets and parentheses percent-encoded.
func linkTarget(_ s: String) -> String {
    var out = ""
    for ch in s.unicodeScalars { out += " ()<>[]".unicodeScalars.contains(ch) ? String(format: "%%%02X", ch.value) : String(ch) }
    return out
}
// One line of text from another app (a title, a name): control characters and line breaks become spaces.
func oneLine(_ s: String) -> String {
    s.replacingOccurrences(of: "[\\x00-\\x1f\\x7f\\u2028\\u2029]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
}
// Text safe inside [markdown](link) brackets.
func linkText(_ s: String) -> String { s.replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")") }
func clock(_ seconds: Int) -> String {
    seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) : String(format: "%d:%02d", seconds / 60, seconds % 60)
}
// A YAML value: quoted when it could be read as something else.
func yaml(_ s: String) -> String {
    let plain = s.range(of: "^[A-Za-z0-9][^:#\\n\"'\\[\\]{},&*!|>%@`]*$", options: .regularExpression) != nil && !s.hasSuffix(" ")
    return plain ? s : "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

// MARK: links from what the apps give

// YouTube watch page -> (video link without a time, video id). nil for any other page.
func youtubeVideo(_ url: String) -> (link: String, id: String)? {
    guard let u = URLComponents(string: url), let host = u.host?.lowercased() else { return nil }
    var id: String?
    if host == "youtu.be" { id = u.path.split(separator: "/").first.map(String.init) }
    else if host.hasSuffix("youtube.com") {
        if u.path == "/watch" { id = u.queryItems?.first { $0.name == "v" }?.value }
        else if u.path.hasPrefix("/shorts/") || u.path.hasPrefix("/live/") { id = u.path.split(separator: "/").dropFirst().first.map(String.init) }
    }
    guard let v = id, !v.isEmpty else { return nil }
    return ("https://www.youtube.com/watch?v=\(v)", v)
}
// spotify:track:ID -> https://open.spotify.com/track/ID (links that open in the browser or the app).
func spotifyLink(_ uri: String) -> String {
    let p = uri.split(separator: ":")
    return p.count == 3 && p[0] == "spotify" ? "https://open.spotify.com/\(p[1])/\(p[2])" : uri
}
// "Dana Ortiz <dana@example.com>" -> "Dana Ortiz"; a bare address stays as it is.
func senderName(_ s: String) -> String {
    if let lt = s.firstIndex(of: "<") {
        let n = s[..<lt].trimmingCharacters(in: CharacterSet(charactersIn: " \""))
        if !n.isEmpty { return n }
        return String(s[s.index(after: lt)...].prefix { $0 != ">" })
    }
    return s.trimmingCharacters(in: .whitespaces)
}
// Any page date ("2026-12-12T09:00:00Z", "2026-12-12") -> "2026-12-12"; nil when it isn't a date.
func dayOnly(_ s: String?) -> String? {
    guard let s, let r = s.range(of: "^\\d{4}-\\d{2}-\\d{2}", options: .regularExpression) else { return nil }
    return String(s[r])
}

// MARK: what gets written

// The bullet for the daily note, with the selection as a quote under it. `source` is the Source or Video
// note's name for pages and videos.
func dailyEntry(_ c: Capture, note: String, source: String?, at d: Date) -> String {
    let words = note.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\s*\\n\\s*", with: " ", options: .regularExpression)
    var lead: String
    switch c.kind {
    case .page: lead = source.map { "[[\($0)]]" } ?? linkOrTitle(c)
    case .video:
        lead = source.map { "[[\($0)]]" } ?? linkOrTitle(c)
        if let s = c.seconds, let l = c.link { lead += " at [\(clock(s))](\(l)&t=\(s)s)" }
    case .mail: lead = linkOrTitle(c) + (c.author.map { " from \($0)" } ?? "")
    case .song:
        lead = linkOrTitle(c) + (c.author.map { " by \($0)" } ?? "") + (c.seconds.map { " at \(clock($0))" } ?? "")
    case .other: lead = c.title.isEmpty ? c.app : "\(c.title) (\(c.app))"
    case .none: lead = ""
    }
    var line = "- \(formatDate(d, "HH:mm"))  " + [lead, words].filter { !$0.isEmpty }.joined(separator: lead.isEmpty ? "" : ": ")
    // Before the quote: a line after "> ..." would be drawn inside the quote.
    for e in c.embeds { line += "\n  ![[\(e)]]" }
    let quote = c.selection.trimmingCharacters(in: .whitespacesAndNewlines)
    if !quote.isEmpty {
        line += "\n" + quote.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? "  >" : "  > \($0)" }.joined(separator: "\n")
    }
    return line
}
private func linkOrTitle(_ c: Capture) -> String {
    let t = linkText(c.title.isEmpty ? (c.link ?? c.app) : c.title)
    return c.link.map { "[\(t)](\(linkTarget($0)))" } ?? t
}

func read(_ url: URL) throws -> String? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    guard let s = try? String(contentsOf: url, encoding: .utf8) else { throw VaultError.unreadable(url.lastPathComponent) }
    return s
}
func write(_ s: String, to url: URL, in root: URL) throws { try write(Data(s.utf8), to: url, in: root) }
func write(_ data: Data, to url: URL, in root: URL) throws {
    // A daily note format or folder setting must never lead out of the vault.
    guard url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path + "/") else { throw VaultError.outside(url.lastPathComponent) }
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url, options: .atomic)
}

// Pictures go where Obsidian puts pasted ones, named the way Obsidian names them ("Pasted image 20261228083705.png").
// `noteFolder` is the folder of the note they go into, for the "./" settings. Returns where each was written.
func savePictures(_ pics: [Picture], noteFolder: String, in s: VaultSettings, at d: Date) throws -> [URL] {
    let a = s.attachmentFolder.trimmingCharacters(in: .whitespaces)
    let dir = a == "/" ? "" : a.hasPrefix("./") ? joinPath(noteFolder, cleanFolder(String(a.dropFirst(2)))) : cleanFolder(a)
    var urls: [URL] = []
    for p in pics {
        let base = "Pasted image \(formatDate(d, "YYYYMMDDHHmmss"))"
        var name = "\(base).\(p.ext)", n = 1
        while FileManager.default.fileExists(atPath: s.root.appendingPathComponent(joinPath(dir, name)).path) { name = "\(base) \(n).\(p.ext)"; n += 1 }
        let url = s.root.appendingPathComponent(joinPath(dir, name))
        try write(p.data, to: url, in: s.root)
        urls.append(url)
    }
    return urls
}
func frontmatterValue(_ text0: String, _ key: String) -> String? {
    let text = text0.replacingOccurrences(of: "\r\n", with: "\n")
    guard text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else { return nil }
    for l in text[..<end.lowerBound].split(separator: "\n") where l.hasPrefix("\(key):") {
        return l.dropFirst(key.count + 1).trimmingCharacters(in: CharacterSet(charactersIn: " \""))
    }
    return nil
}

// The page's or video's own note, made once: found by name when its link matches, else made with
// LifeWorld's type property. A different page with the same title gets "Title (Site)", then a number.
// Returns the note's name for the [[link]].
func sourceNote(_ c: Capture, in s: VaultSettings, at d: Date, notes: () -> [String]) throws -> String? {
    guard (c.kind == .page || c.kind == .video), let link = c.link else { return nil }
    let dir = c.kind == .video ? s.videosDir : s.sourcesDir
    let base = noteName(c.title.isEmpty ? (c.site ?? link) : c.title)
    guard !base.isEmpty else { return nil }
    var candidates = [base]
    if let site = c.site.map({ noteName($0) }), !site.isEmpty, site != base { candidates.append("\(base) (\(site))") }
    candidates += (2...20).map { "\(base) \($0)" }
    for name in candidates {
        let url = s.root.appendingPathComponent(joinPath(dir, name + ".md"))
        guard let existing = try read(url) else {
            var fm = ["---"] + s.startLines(c.kind == .video ? "Video" : "Source") + ["link: \(yaml(link))"]
            // With this note counted: a page called "Paul Graham" by Paul Graham links to the person, not to itself.
            if let a = c.author, !a.isEmpty { fm.append("author: \(yaml(try personNote(a, in: s).map { wikiLink($0, shown: linkName($0), notes: notes() + [joinPath(dir, name + ".md")]) } ?? a))") }
            if let site = c.site, !site.isEmpty { fm.append("site: \(yaml(site))") }
            if let p = c.published { fm.append("published: \(p)") }
            fm.append("captured: \(formatDate(d, "YYYY-MM-DD"))")
            fm.append("---")
            try write(fm.joined(separator: "\n") + "\n", to: url, in: s.root)
            return name
        }
        if frontmatterValue(existing, "link") == link { return name }
    }
    return nil
}

// The author's Person note: found by name or alias (any case) in LifeWorld's Person folder or below,
// else made there with the Person type's starting properties, as LifeWorld's @ links do. Returns its path, no ".md".
func personNote(_ who: String, in s: VaultSettings) throws -> String? {
    try ownNote(who, NoteType(name: "Person", folder: s.peopleDir), in: s)
}
// A note of a type, the same way: found in the type's folder or below, else made there with its starting properties.
// Returns its path in the vault without ".md" ("Orgs/Acme"), so a link can name the folder when it must.
func ownNote(_ who: String, _ t: NoteType, in s: VaultSettings) throws -> String? {
    let name = noteName(who)
    guard !name.isEmpty else { return nil }
    let dir = s.root.appendingPathComponent(t.folder)
    // As picked too: a note called "Acme Inc." is found, though a new note's name would drop the end period.
    let wants = Set([name, who.trimmingCharacters(in: .whitespaces)].map { $0.lowercased() })
    // Paths inside the type's folder as the search gives them ("Friends/Dana Ortiz.md"), kept as the vault names them.
    // Least nested first: "Topics/Obsidian" before "Topics/Old/Obsidian".
    if let found = FileManager.default.enumerator(atPath: dir.path)?.compactMap({ $0 as? String }).filter({ $0.hasSuffix(".md") })
        .sorted(by: { $0.filter { $0 == "/" }.count < $1.filter { $0 == "/" }.count }) {
        func rel(_ f: String) -> String { ((t.folder as NSString).appendingPathComponent(f) as NSString).deletingPathExtension }
        if let f = found.first(where: { wants.contains(linkName($0).lowercased()) }) { return rel(f) }
        for f in found {
            guard let text = try? String(contentsOf: dir.appendingPathComponent(f), encoding: .utf8) else { continue }
            if aliases(text).contains(where: { wants.contains($0.lowercased()) }) { return rel(f) }
        }
    }
    let url = dir.appendingPathComponent(name + ".md"), path = (t.folder as NSString).appendingPathComponent(name)
    // Missed by the search (a linked folder, say) but there: link to it, never write over it.
    if FileManager.default.fileExists(atPath: url.path) { return path }
    try write((["---"] + s.startLines(t.name) + ["---"]).joined(separator: "\n") + "\n", to: url, in: s.root)
    return path
}
// A [[link]] to the note at `path` (no ".md"), as Obsidian writes one: the name alone, or the folder too when
// another of `notes` (vault paths with ".md") has that name (a Company and a Topic both called "Obsidian");
// "|shown" when the words differ. Asked as "another path", so a note the list missed (a linked folder) still counts.
func wikiLink(_ path: String, shown: String, notes: [String]) -> String {
    let name = (path as NSString).lastPathComponent
    let shared = notes.contains { linkName($0).caseInsensitiveCompare(name) == .orderedSame && $0.caseInsensitiveCompare(path + ".md") != .orderedSame }
    let target = shared && !path.contains(where: { "#|^".contains($0) }) ? path : name  // "C# notes/…" would read as a heading
    return target == shown ? "[[\(shown)]]" : "[[\(target)|\(shown)]]"
}
// The words a line shows, links as read: "Call [[Orgs/Acme|Acme]]" is "Call [[Acme]]", for a file name made from it.
func shownText(_ line: String) -> String {
    line.replacingOccurrences(of: #"\[\[[^\]|]*\|([^\]]*)\]\]"#, with: "[[$1]]", options: .regularExpression)
}
// A note's aliases: "aliases: [A, B]", "aliases: A, B" or a "- A" list under it (Obsidian's forms).
func aliases(_ text0: String) -> [String] {
    let text = text0.replacingOccurrences(of: "\r\n", with: "\n")
    guard text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 4)..<text.endIndex) else { return [] }
    let lines = text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound].components(separatedBy: "\n")
    let clean = { (v: Substring) in v.trimmingCharacters(in: CharacterSet(charactersIn: " \"'")) }
    guard let i = lines.firstIndex(where: { $0.hasPrefix("aliases:") || $0.hasPrefix("alias:") }) else { return [] }
    let v = lines[i].drop { $0 != ":" }.dropFirst().trimmingCharacters(in: .whitespaces)
    if !v.isEmpty { return v.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).split(separator: ",").map(clean).filter { !$0.isEmpty } }
    return lines[(i + 1)...].prefix { $0.hasPrefix("  -") || $0.hasPrefix("- ") }.map { clean($0.drop { $0 != "-" }.dropFirst()) }.filter { !$0.isEmpty }
}

// Today's daily note, made from the daily note template when it doesn't exist yet.
func dailyURL(_ s: VaultSettings, _ d: Date) -> URL {
    s.root.appendingPathComponent(joinPath(s.dailyFolder, formatDate(d, s.dailyFormat) + ".md"))
}

enum Destination: Hashable {
    case today, inbox, task, readLater, note(String)  // note: a vault path with ".md"
    var label: String {
        switch self {
        case .today: return "Today"
        case .inbox: return "Inbox"
        case .task: return "Task"
        case .readLater: return "Read later"
        case .note(let p): return ((p as NSString).lastPathComponent as NSString).deletingPathExtension
        }
    }
    var icon: String {
        switch self {
        case .today: return "sun.max"
        case .inbox: return "tray"
        case .task: return "checkmark.square"
        case .readLater: return "clock"
        case .note: return "doc.text"
        }
    }
}

// Puts `entry` under the heading in the daily note for `d`, made from the daily note template when it doesn't
// exist yet. Returns the note's vault path.
func addToDaily(_ s: VaultSettings, _ d: Date, heading: String, entry: String) throws -> String {
    let url = dailyURL(s, d)
    var text = try read(url)
    if text == nil, !s.dailyTemplate.isEmpty {
        let tpl = s.root.appendingPathComponent(s.dailyTemplate.hasSuffix(".md") ? s.dailyTemplate : s.dailyTemplate + ".md")
        text = try read(tpl).map { renderTemplate($0, d, title: formatDate(d, s.dailyFormat)) }
    }
    try write(insertUnderHeading(text ?? "", heading: heading, entry: entry, newestOnTop: s.newestOnTop), to: url, in: s.root)
    return url.path.replacingOccurrences(of: s.root.path + "/", with: "")
}

// A note's body for a capture: your words, the selection as a quote, then where it came from.
func captureBody(_ c: Capture, note: String, source: String?, at d: Date) -> String {
    let entry = dailyEntry(c, note: note, source: source, at: d)
    // The bullet without its time; the note's own words stay whole (the daily line joins them into one).
    let quote = entry.components(separatedBy: "\n").dropFirst().map { String($0.dropFirst(2)) }.joined(separator: "\n")
    let from = dailyEntry(Capture(kind: c.kind, app: c.app, title: c.title, link: c.link, site: c.site, author: c.author, seconds: c.seconds), note: "", source: source, at: d)
        .replacingOccurrences(of: "^- \\d\\d:\\d\\d  ", with: "", options: .regularExpression)
    return [note.trimmingCharacters(in: .whitespacesAndNewlines), quote, from.isEmpty ? "" : "From \(from)"].filter { !$0.isEmpty }.joined(separator: "\n\n")
}

// Writes one capture and returns the vault path of the note it went into. `project` is linked from it;
// each note picked in the @ list that your words still link to is made in its type's folder when it isn't there.
@discardableResult
func saveCapture(_ c0: Capture, note: String, to dest: Destination, in s: VaultSettings, project: ProjectRef? = nil, linked: [OwnLink] = [], pictures: [Picture] = [], at d: Date = Date()) throws -> String {
    // What other apps give is one line each (a page title can hold a line break); only the selection keeps its lines.
    var c = c0
    c.app = oneLine(c.app); c.title = oneLine(c.title)
    c.link = c.link.map(oneLine).flatMap { $0.isEmpty ? nil : $0.replacingOccurrences(of: " ", with: "%20") }
    c.site = c.site.map(oneLine); c.author = c.author.map(oneLine); c.published = dayOnly(c.published)
    if dest == .task {  // before any note is made
        guard let first = note.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { throw TaskError.noWords }
        if understand(oneLine(first), today: formatDate(d, "YYYY-MM-DD")).title.isEmpty { throw TaskError.onlyWhen }
    }
    let folder: String
    switch dest {
    case .today: folder = (dailyURL(s, d).path.replacingOccurrences(of: s.root.path + "/", with: "") as NSString).deletingLastPathComponent
    // shortcut: a checkbox task goes in that day's daily note, but "./" pictures go by the tasks folder; fine unless "./" is used with checkbox tasks.
    case .task: folder = s.tasksFolder
    case .note(let p): folder = (p as NSString).deletingLastPathComponent
    case .inbox, .readLater: folder = s.inboxFolder
    }
    let picURLs = try savePictures(pictures, noteFolder: folder, in: s, at: d)
    c.embeds = picURLs.map(\.lastPathComponent)
    // An Inbox note's name, from the first line as it reads (else the page title, else the time), numbered when taken.
    func inboxName() -> String {
        let firstLine = shownText(note.split(separator: "\n").first.map(String.init) ?? "")
        // A first line with nothing a file name can hold ("???") falls back, so the note is never a hidden ".md".
        let title = [firstLine, c.title].map { noteName($0) }.first { !$0.isEmpty } ?? "Capture \(formatDate(d, "YYYY-MM-DD HH-mm"))"
        var name = title, n = 2
        while FileManager.default.fileExists(atPath: s.root.appendingPathComponent(joinPath(s.inboxFolder, name + ".md")).path) { name = "\(title) \(n)"; n += 1 }
        return name
    }
    func finish() throws -> String {
        var listed: [String]?  // every note in the vault, read once per save and only when a link needs it
        func notes() -> [String] { if listed == nil { listed = vaultNotes(s) }; return listed! }
        let source = try sourceNote(c, in: s, at: d, notes: notes)
        var note = note
        // Found by another name ("Bob" for Robert): the link goes to the note and still reads as typed.
        // Every note made first, so a new note that shares a name with another gets its folder in the link;
        // the Inbox note about to be written counts too, so "[[Acme]]" in "Inbox/Acme" doesn't open itself.
        let made = try linked.filter { note.contains("[[\($0.name)]]") }.compactMap { p in try ownNote(p.name, p.type, in: s).map { (p.name, $0) } }
        let inbox = dest == .inbox || dest == .readLater ? inboxName() : nil  // after the notes are made: a type kept in the Inbox folder has taken its name
        if !made.isEmpty { listed = nil }  // notes just made are in the list
        let all = made.isEmpty ? [] : notes() + (inbox.map { [joinPath(s.inboxFolder, $0 + ".md")] } ?? [])
        for (shown, path) in made { note = note.replacingOccurrences(of: "[[\(shown)]]", with: wikiLink(path, shown: shown, notes: all)) }
        let line = { dailyEntry(c, note: project.map { "\(note.trimmingCharacters(in: .whitespacesAndNewlines)) [[\($0.name)]]" } ?? note, source: source, at: d) }
        switch dest {
        case .today:
            return try addToDaily(s, d, heading: s.heading, entry: line())
        case .task:
            return try saveTask(c, note: note, source: source, project: project, in: s, at: d)
        case .note(let path):
            let url = s.root.appendingPathComponent(path)
            guard let text = try read(url) else { throw VaultError.unreadable(path) }
            let body = text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let lastLine = body.components(separatedBy: "\n").last ?? ""
            let gap = body.isEmpty ? "" : lastLine.range(of: "^\\s*([-*+] |>)", options: .regularExpression) != nil ? "\n" : "\n\n"
            try write(body + gap + line() + "\n", to: url, in: s.root)
            return path
        case .inbox, .readLater:
            let name = inbox ?? inboxName()
            var fm = ["---", "type: capture", "created: \(formatDate(d, "YYYY-MM-DD[T]HH:mm"))"]
            if let source { fm.append("source: \(yaml("[[\(source)]]"))") } else if let l = c.link { fm.append("source_url: \(yaml(l))") }
            if let project { fm.append("project: \(yaml("[[\(project.name)]]"))") }
            if dest == .readLater {
                if let m = readingMinutes(c.words) { fm.append("minutes: \(m)") }
                fm += ["tags:", "  - \(yaml(s.readLaterTag))"]
            }
            fm.append("---")
            let url = s.root.appendingPathComponent(joinPath(s.inboxFolder, name + ".md"))
            try write(fm.joined(separator: "\n") + "\n\n" + captureBody(c, note: note, source: source, at: d) + "\n", to: url, in: s.root)
            return joinPath(s.inboxFolder, name + ".md")
        }
    }
    // A save that fails leaves no stray pictures behind (a retry writes them again).
    do { return try finish() } catch { for u in picURLs { try? FileManager.default.removeItem(at: u) }; throw error }
}
