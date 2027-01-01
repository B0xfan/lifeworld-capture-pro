// Entry. No argument = the menu bar app. Checks:
//   --selftest          the vault logic on a scratch vault in a temporary folder (never the real vault)
//   --render <folder>   draws the capture window for each kind of source, and the settings window, to PNG files, off screen
import AppKit
import Carbon.HIToolbox
import SwiftUI

let args = CommandLine.arguments

if args.contains("--selftest") {
    exit(selfTest() ? 0 : 1)
}

if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
    MainActor.assumeIsolated { render(to: URL(fileURLWithPath: args[i + 1])) }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}

// MARK: self-test

func selfTest() -> Bool {
    var failed = 0, passed = 0
    func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1 } else { failed += 1; print("FAIL: \(what)") }
    }
    func eq(_ a: String, _ b: String, _ what: String) {
        check(a == b, what + (a == b ? "" : "\n  got:      \(a.debugDescription)\n  expected: \(b.debugDescription)"))
    }
    let d = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 10, minute: 42, second: 5))!

    // Dates
    eq(formatDate(d, "YYYY-MM-DD"), "2026-12-26", "date: plain")
    eq(formatDate(d, "MM-DD-YYYY"), "12-26-2026", "date: month first")
    eq(formatDate(d, "YYYY/MMMM/ddd D"), "2026/December/Sat 26", "date: names")
    eq(formatDate(d, "[Week of] YYYY-MM-DD"), "Week of 2026-12-26", "date: [literal] text")
    eq(formatDate(d, "HH:mm"), "10:42", "date: time")
    eq(formatDate(d, "MMMM Do, YYYY"), "December 26th, 2026", "date: Do")
    let d1 = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 1, day: 22))!
    eq(formatDate(d1, "Do"), "22nd", "date: Do 22nd")
    eq(renderTemplate("---\ndate: {{date:YYYY-MM-DD}}\n---\n# {{title}} {{time}}", d, title: "12-26-2026"), "---\ndate: 2026-12-26\n---\n# 12-26-2026 10:42", "template")

    // Quick notes heading (same results as LifeWorld Capture's insertUnderHeading)
    eq(insertUnderHeading("", heading: "Quick notes", entry: "- a"), "## Quick notes\n\n- a\n", "heading: empty note")
    eq(insertUnderHeading("---\ntype: x\n---\n\nBody\n", heading: "Quick notes", entry: "- a"), "---\ntype: x\n---\n\n## Quick notes\n\n- a\n\nBody\n", "heading: opens at the top, under the frontmatter")
    eq(insertUnderHeading("## Quick notes\n\n- a\n\n## WhatsApp\n", heading: "Quick notes", entry: "- b"), "## Quick notes\n\n- a\n- b\n\n## WhatsApp\n", "heading: end of the list")
    eq(insertUnderHeading("## Quick notes\n\n- a\n  > q\n\n## Next\n", heading: "Quick notes", entry: "- b\n  > r"), "## Quick notes\n\n- a\n  > q\n- b\n  > r\n\n## Next\n", "heading: after an entry with a quote")
    eq(insertUnderHeading("## Quick notes\n\n\n\n## WhatsApp\n", heading: "Quick notes", entry: "- a"), "## Quick notes\n\n- a\n\n## WhatsApp\n", "heading: empty section (the daily template)")
    eq(insertUnderHeading("## Quick notes\n- a\n- b\n", heading: "Quick notes", entry: "- c", newestOnTop: true), "## Quick notes\n- c\n- a\n- b\n", "heading: newest on top")
    eq(insertUnderHeading("Text\n", heading: "Captures", entry: "- a"), "Text\n\n## Captures\n\n- a\n", "heading: another heading goes at the end")
    eq(insertUnderHeading("---\n---\nBody\n", heading: "Quick notes", entry: "- a"), "---\n---\n\n## Quick notes\n\n- a\n\nBody\n", "heading: empty frontmatter stays on top")
    eq(insertUnderHeading("  ## Quick notes\n", heading: "Quick notes", entry: "- a"), "## Quick notes\n\n- a\n\n  ## Quick notes\n", "heading: an indented one is not the heading")
    eq(insertUnderHeading("---\na: 1\n---\n## Quick notes\r\n\r\n- a\r\n", heading: "Quick notes", entry: "- b"), "---\na: 1\n---\n## Quick notes\n\n- a\n- b\n", "heading: Windows line ends")

    // Names, links, values
    eq(noteName("A/B: C? [x] #y"), "A B C x y", "name: drops characters a file can't hold")
    eq(noteName("...hidden."), "hidden", "name: no leading or trailing dots")
    check(noteName(String(repeating: "word ", count: 40)).count <= 80, "name: capped at a word")
    eq(yaml("Slow Reads"), "Slow Reads", "yaml: plain")
    eq(yaml("Re: lease"), "\"Re: lease\"", "yaml: colon quoted")
    eq(yaml("[[Maya]]"), "\"[[Maya]]\"", "yaml: link quoted")
    eq(yaml("https://x.example/a?b=1#c"), "\"https://x.example/a?b=1#c\"", "yaml: link with # quoted")
    eq(youtubeVideo("https://www.youtube.com/watch?v=abc123&t=30s&list=x")?.link ?? "", "https://www.youtube.com/watch?v=abc123", "youtube: watch page")
    eq(youtubeVideo("https://youtu.be/abc123?t=4")?.id ?? "", "abc123", "youtube: short link")
    check(youtubeVideo("https://www.youtube.com/@channel") == nil, "youtube: a channel page is a page")
    eq(spotifyLink("spotify:track:4fbvXwMTXPWaFyaMWUm9CR"), "https://open.spotify.com/track/4fbvXwMTXPWaFyaMWUm9CR", "spotify link")
    eq(senderName("Dana Ortiz <dana@example.com>"), "Dana Ortiz", "mail: sender name")
    eq(senderName("\"Ortiz, Dana\" <dana@example.com>"), "Ortiz, Dana", "mail: quoted sender")
    eq(senderName("<dana@example.com>"), "dana@example.com", "mail: address only")
    eq(linkTarget("message://%3Cid@x%3E"), "message://%3Cid@x%3E", "link target: already safe")
    eq(linkTarget("https://x.example/a (b)"), "https://x.example/a%20%28b%29", "link target: spaces and parentheses encoded")
    eq(oneLine("Line one\n## Not a heading\r\tend"), "Line one ## Not a heading end", "one line: breaks become spaces")
    eq(dayOnly("2026-12-12T09:00:00Z") ?? "", "2026-12-12", "page date")
    check(dayOnly("Dec 12") == nil, "page date: not a date")
    eq(clock(167), "2:47", "clock")
    eq(clock(3725), "1:02:05", "clock: hours")

    // Shortcuts
    eq(Shortcut.standard.label, "⌃⌥⇧⌘L", "shortcut: Hyper-L label")
    eq(Shortcut(code: UInt32(kVK_ANSI_K), mods: UInt32(cmdKey | shiftKey), chars: "k")?.label ?? "<refused>", "⇧⌘K", "shortcut: letter with Shift and Command")
    check(Shortcut(code: UInt32(kVK_ANSI_K), mods: UInt32(shiftKey), chars: "k") == nil, "shortcut: Shift alone is refused")
    check(Shortcut(code: UInt32(kVK_ANSI_K), mods: 0, chars: "k") == nil, "shortcut: a plain key is refused")
    eq(Shortcut(code: UInt32(kVK_F5), mods: UInt32(controlKey), chars: "\u{F708}")?.label ?? "<refused>", "⌃F5", "shortcut: function key")
    eq(Shortcut(code: UInt32(kVK_Space), mods: UInt32(optionKey), chars: " ")?.label ?? "<refused>", "⌥Space", "shortcut: Space")
    eq(Shortcut(code: UInt32(kVK_ANSI_1), mods: UInt32(cmdKey), chars: "1")?.label ?? "<refused>", "⌘1", "shortcut: number")
    check(Shortcut(code: UInt32(kVK_Escape), mods: UInt32(cmdKey), chars: "\u{1B}") == nil, "shortcut: Esc is refused")
    check(Shortcut(code: 0x7F, mods: UInt32(cmdKey), chars: "\u{F739}") == nil, "shortcut: an unnamed special key is refused")

    check(everyAppUses(Shortcut(code: UInt32(kVK_ANSI_C), mods: UInt32(cmdKey), key: "C")), "shortcut: ⌘C is refused (Copy in every app)")
    check(everyAppUses(Shortcut(code: UInt32(kVK_ANSI_Z), mods: UInt32(cmdKey | shiftKey), key: "Z")), "shortcut: ⇧⌘Z is refused (Redo)")
    check(!everyAppUses(Shortcut(code: UInt32(kVK_ANSI_C), mods: UInt32(cmdKey | optionKey), key: "C")), "shortcut: ⌥⌘C is allowed")
    check(!everyAppUses(.standard), "shortcut: Hyper-L is allowed")

    // Daily lines
    let page = Capture(kind: .page, app: "Safari", title: "Notes that last", link: "https://slowreads.example/notes", site: "Slow Reads", author: "Maya Chen", published: "2026-12-12", selection: "The best tool\nasks for nothing.")
    eq(dailyEntry(page, note: "Use this for\nthe intro #writing", source: "Notes that last", at: d),
       "- 10:42  [[Notes that last]]: Use this for the intro #writing\n  > The best tool\n  > asks for nothing.", "line: page")
    eq(dailyEntry(page, note: "", source: "Notes that last", at: d), "- 10:42  [[Notes that last]]\n  > The best tool\n  > asks for nothing.", "line: page, no note")
    let video = Capture(kind: .video, app: "Dia", title: "How potters center clay", link: "https://www.youtube.com/watch?v=abc", site: "YouTube", seconds: 252)
    eq(dailyEntry(video, note: "Try the elbow brace", source: "How potters center clay", at: d),
       "- 10:42  [[How potters center clay]] at [4:12](https://www.youtube.com/watch?v=abc&t=252s): Try the elbow brace", "line: video at a second")
    let mail = Capture(kind: .mail, app: "Mail", title: "Re: [Studio] lease", link: "message://%3Cid@x%3E", author: "Dana Ortiz")
    eq(dailyEntry(mail, note: "Call Dana", source: nil, at: d), "- 10:42  [Re: (Studio) lease](message://%3Cid@x%3E) from Dana Ortiz: Call Dana", "line: mail")
    let song = Capture(kind: .song, app: "Spotify", title: "Holocene", link: "https://open.spotify.com/track/1", site: "Bon Iver", author: "Bon Iver", seconds: 167)
    eq(dailyEntry(song, note: "Playlist", source: nil, at: d), "- 10:42  [Holocene](https://open.spotify.com/track/1) by Bon Iver at 2:47: Playlist", "line: song")
    eq(dailyEntry(Capture(kind: .other, app: "Numbers", title: "Pricing.numbers"), note: "Check", source: nil, at: d), "- 10:42  Pricing.numbers (Numbers): Check", "line: other app")
    eq(dailyEntry(Capture(kind: .none), note: "Just a thought", source: nil, at: d), "- 10:42  Just a thought", "line: nothing to read")
    eq(dailyEntry(Capture(kind: .none, selection: "one\r## two"), note: "", source: nil, at: d), "- 10:42  \n  > one\n  > ## two", "line: old Mac line breaks stay in the quote")

    // Task words: same answers as LifeWorld's quick add (src/core/quickadd.js) on Saturday 2026-12-26
    func words(_ text: String) -> String {
        let r = understand(text, today: "2026-12-26")
        return [r.title, r.priority ?? "-", r.due ?? "-", r.start ?? "-", r.plannedDay ?? "-", r.plannedHalf ?? "-", r.time ?? "-", r.startTime ?? "-"].joined(separator: "|")
    }
    eq(words("call Dana friday 3pm"), "Call Dana|-|2027-01-01|-|-|pm|15:00|-", "task words: weekday and time")
    eq(words("pay rent tomorrow"), "Pay rent|-|-|-|2026-12-27|-|-|-", "task words: tomorrow is planned, not due")
    eq(words("dentist next monday at 9:30am"), "Dentist|-|2027-01-04|-|-|am|09:30|-", "task words: next monday")
    eq(words("review draft due jan 5 !high"), "Review draft|high|2027-01-05|-|-|-|-|-", "task words: due a month day, priority")
    eq(words("gym this morning"), "Gym|-|-|-|2026-12-26|am|-|-", "task words: this morning")
    eq(words("read Acts 2:38"), "Read Acts 2:38|-|-|-|-|-|-|-", "task words: a bare colon time stays in the title")
    eq(words("plan party starts monday 9am"), "Plan party|-|-|2026-12-28|-|-|-|09:00", "task words: the time goes with the start")
    eq(words("call mom tonight"), "Call mom|-|-|-|2026-12-26|pm|-|-", "task words: tonight")
    eq(words("ship it 2/1 p1"), "Ship it|high|-|-|2027-02-01|-|-|-", "task words: 2/1 is next year's, p1 is high")
    eq(words("meet at noon"), "Meet|-|2026-12-26|-|-|am|12:00|-", "task words: noon")
    eq(words("buy milk sat"), "Buy milk|-|-|-|2027-01-02|-|-|-", "task words: today's weekday is a week ahead")
    eq(words("sort photos in 3 days evening"), "Sort photos|-|-|-|2026-12-29|pm|-|-", "task words: in 3 days")
    eq(words("call Sam on 12 feb"), "Call Sam|-|-|-|2027-02-12|-|-|-", "task words: day before month")
    check(understand("water plants every monday", today: "2026-12-26").repeats, "task words: a repeat is noticed")
    eq(words("water plants every monday"), "Water plants every monday|-|-|-|-|-|-|-", "task words: a repeat keeps its words and sets no day")
    eq(words("watch every sunset tomorrow"), "Watch every sunset|-|-|-|2026-12-27|-|-|-", "task words: every sunset is not a repeat")
    eq(words("water plants every monday !high"), "Water plants every monday|high|-|-|-|-|-|-", "task words: a repeat keeps its priority")
    check(understand("stretch every weekday", today: "2026-12-26").repeats, "task words: every weekday repeats")
    eq(words("call Mo in ３ days 3pm"), "Call Mo in ３ days|-|2026-12-26|-|-|pm|15:00|-", "task words: full-width digits are left alone, no crash")
    check(parseDayWord("2/30", today: "2026-12-26") == nil, "task words: 2/30 is not a day")
    eq(taskWhen(understand("call Dana friday 3pm", today: "2026-12-26"), today: "2026-12-26"), "Due Fri, Jan 1 2027, 3:00 PM", "task line: due with a time")
    eq(taskWhen(understand("pay rent tomorrow", today: "2026-12-26"), today: "2026-12-26"), "On tomorrow", "task line: planned")
    eq(taskWhen(understand("just words", today: "2026-12-26"), today: "2026-12-26"), "No day", "task line: no day")
    eq(String(taskStamp(d, TimeZone(secondsFromGMT: -21600)!).suffix(6)), "-06:00", "task stamp: offset")

    // The "/" menu rows
    eq(menuItems(.actions, "ta").map(\.title).joined(separator: "|"), "Save as a task", "menu: typing narrows the actions")
    let person = NoteType(name: "Person", aliases: ["contact", "people"], folder: "People"), company = NoteType(name: "Company", folder: "Orgs")
    let ownNotes = ["Person": ["Lee Park", "Steph Ango", "Dana Ortiz"], "Company": ["Obsidian", "Stephens & Co"]]
    eq(menuItems(.people, "lee", types: [person], own: ownNotes).map(\.title).joined(separator: "|"), "Lee Park|Add “lee” as a new Person", "menu: a person, and adding a new one")
    eq(menuItems(.people, "lee park", types: [person], own: ownNotes).map(\.title).joined(separator: "|"), "Lee Park", "menu: no new-person row for a name already there")
    // The @ list, type first as in LifeWorld
    func at(_ q: String) -> String { atItems(q, types: [person, company], own: ownNotes, notes: ["Work/Obsidian plugins.md", "Studio lease.md"]).map(\.title).joined(separator: "|") }
    eq(wikiLink("Orgs/Mercury", shown: "Mercury", notes: ["Orgs/Mercury.md", "Topics/mercury.md"]), "[[Orgs/Mercury|Mercury]]", "link: the folder when two notes share the name")
    eq(wikiLink("Orgs/Mercury", shown: "Mercury", notes: ["Topics/Mercury.md"]), "[[Orgs/Mercury|Mercury]]", "link: the folder when another note has the name, though this one wasn't listed (a linked folder)")
    eq(wikiLink("Orgs/Acme", shown: "Acme", notes: ["Orgs/Acme.md", "Mercury.md"]), "[[Acme]]", "link: the name alone when it is the only one")
    eq(wikiLink("C# notes/Mercury", shown: "Mercury", notes: ["Topics/Mercury.md"]), "[[Mercury]]", "link: no folder a link can't hold (#)")
    eq(wikiLink("People/Robert", shown: "Bob", notes: ["People/Robert.md"]), "[[Robert|Bob]]", "link: the words as typed when they differ")
    eq(shownText("Call [[Orgs/Acme|Acme]] and [[Bo]]"), "Call [[Acme]] and [[Bo]]", "link: a line as it reads, for a file name")
    eq(at(""), "Person|Company|Note", "@ list: the types first")
    eq(atItems("", types: [person, company], own: [:], notes: []).map(\.icon).joined(separator: "|"), "person|building.2|doc.text", "@ list: each type with its icon")
    eq(at("co"), "Person|Company|Stephens & Co", "@ list: types starting so (Person by its other name, contact), then notes with a word starting so")
    eq(at("steph"), "Steph Ango|Stephens & Co", "@ list: notes of every type found by name")
    eq(at("steph "), "Steph Ango", "@ list: a space carries on a name")
    eq(at("people/St"), "Steph Ango|Add “St” as a new Person", "@ list: a type by its other name lists its notes, with a new one")
    eq(at("Person/Steph Ango"), "Steph Ango", "@ list: no new row for a name already there")
    eq(at("Person/steph ango "), "Steph Ango", "@ list: a space after a whole name still finds it")
    eq(at("Person/Mara Lopez"), "Add “Mara Lopez” as a new Person", "@ list: a new full name, spaces and all")
    eq(at("Company/Acme"), "Add “Acme” as a new Company", "@ list: a new note of another type")
    eq(at("Note/obsid"), "Obsidian plugins", "@ list: Note finds any note")
    eq(at("Note/"), "", "@ list: Note waits for a name")
    eq(at("Goal/x"), "", "@ list: a type it doesn't know closes the list")
    eq(at("team tomorrow"), "", "@ list: words that find nothing close the list")
    eq(at(" "), "", "@ list: @ then a space is plain text")
    eq(at("Person/and then a long sentence"), "", "@ list: four spaces in with nothing found closes it")
    eq(at("Person/Juan de la Cruz"), "Add “Juan de la Cruz” as a new Person", "@ list: a new name with three spaces can still be added")
    eq(at("zed"), "", "@ list: a new note is offered only after its type, so Return after @zed adds nothing")
    eq(atItems("Company/Acme Inc.", types: [company], own: ["Company": ["Acme Inc."]], notes: []).map(\.title).joined(separator: "|"), "Acme Inc.", "@ list: a note whose name ends in a period is no new note")
    eq(menuItems(.places, "lease", notes: ["Work/Studio lease.md", "Other.md"]).map(\.title).joined(separator: "|"), "Studio lease", "menu: find a note to send it to")
    eq(menuItems(.projects, "", projects: (1...10).map { ProjectRef(name: "P\($0)", path: "P\($0)") }).count.description, "8", "menu: at most 8 projects")
    MainActor.assumeIsolated {
        let m = CaptureModel()
        m.note = "a/b"; m.noteChanged()
        check(m.menu == nil, "menu: a / inside a word doesn't open it")
        m.note = "Call Dana friday 3pm /"; m.noteChanged()
        check(m.menu == .actions, "menu: a / after a space opens it")
        m.note += "ta"; m.noteChanged()
        eq(m.menuQuery, "ta", "menu: reads what's typed after the /")
        m.choose(m.items[0])
        check(m.menu == nil && m.dest == .task, "menu: Save as a task picks Task")
        eq(m.note, "Call Dana friday 3pm ", "menu: the / and what followed are taken out")
        m.note += "/"; m.noteChanged(); m.note += "x y"; m.noteChanged()
        check(m.menu == nil, "menu: a space closes the action list")
        m.note = "Ask "; m.noteChanged(); m.note = "Ask /"; m.noteChanged()
        m.choose(MenuItem(icon: "", title: "", pick: .open(.people)))
        check(m.menu == .people && m.note == "Ask /", "menu: Add a person opens the people list")
        m.note = "Ask /Lee Park"; m.noteChanged()
        m.choose(MenuItem(icon: "", title: "", pick: .own("Lee Park", person)))
        check(m.note == "Ask [[Lee Park]] " && m.linked == [OwnLink(name: "Lee Park", type: person)], "menu: a picked person is linked in your words")
        m.reset(keepWords: false)
        check(m.note.isEmpty && m.dest == .today && m.linked.isEmpty && m.project == nil, "menu: a new capture starts fresh")
    }

    // A scratch vault in a temporary folder
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("capturepro-selftest-\(getpid())")
    defer { try? fm.removeItem(at: tmp) }
    let root = tmp.appendingPathComponent("Vault")
    func put(_ path: String, _ text: String) {
        let u = root.appendingPathComponent(path)
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? text.write(to: u, atomically: true, encoding: .utf8)
    }
    func get(_ path: String) -> String { (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? "<missing>" }
    put(".obsidian/daily-notes.json", #"{"folder":"Daily/","format":"MM-DD-YYYY","template":"Templates/Day"}"#)
    put(".obsidian/plugins/lifeworld/data.json", #"{"lifeworld":{"bullets":{"types":[{"name":"Source","where":"folder","folder":""},{"name":"Video","where":"folder","folder":"Media/Videos","props":{"type":"video"}},{"name":"Person","where":"folder","folder":"People","aliases":["contact","people"],"props":{"type":"person","kind":"contact"}},{"name":"Company","where":"folder","folder":"Orgs","props":{"type":"company"}},{"name":"Goal","where":"folder","folder":""},{"name":"Meeting","where":"note"}]}}}"#)
    put(".obsidian/plugins/lifeworld-capture/data.json", #"{"inboxFolder":"01 Inbox","heading":"Quick notes","dailyFolder":""}"#)
    put("Templates/Day.md", "---\ndate: {{date:YYYY-MM-DD}}\n---\n\n## Quick notes\n\n\n\n## WhatsApp\n")
    let other = tmp.appendingPathComponent("Other")
    try? fm.createDirectory(at: other, withIntermediateDirectories: true)
    let list = tmp.appendingPathComponent("obsidian.json")
    try? #"{"vaults":{"a":{"path":"\#(other.path)","ts":9,"open":true},"b":{"path":"\#(root.path)","ts":5}}}"#.write(to: list, atomically: true, encoding: .utf8)
    try? fm.createDirectory(at: root.appendingPathComponent(".obsidian/plugins/lifeworld"), withIntermediateDirectories: true)
    eq(findVault(obsidianJSON: list)?.path ?? "", root.path, "vault: the one with LifeWorld, even when another is open")

    guard let s = try? readSettings(root) else { check(false, "settings: read"); print("\(passed) passed, \(failed) failed"); return false }
    eq(s.dailyFolder + "|" + s.dailyFormat + "|" + s.dailyTemplate, "Daily|MM-DD-YYYY|Templates/Day", "settings: daily notes")
    eq(s.sourcesDir + "|" + s.videosDir + "|" + s.inboxFolder + "|" + s.peopleDir, "01 Inbox/Sources|01 Inbox/Videos|01 Inbox|People", "settings: folders (videos wait in the inbox, whatever the Video type's folder)")
    eq(s.startLines("Source").joined(separator: ","), "type: source", "settings: a type with no properties gets type")
    eq(s.atTypes.map { "\($0.name):\($0.folder)" }.joined(separator: "|"), "Source:01 Inbox/Sources|Video:Media/Videos|Person:People|Company:Orgs", "settings: the @ list's types (Goal waits for a folder, Meeting stays in its note)")
    eq(VaultSettings(root: tmp).atTypes.map { "\($0.name):\($0.folder)" }.joined(), "Person:Inbox/People", "settings: with no LifeWorld types, the @ list still has Person")

    do {
        try saveCapture(page, note: "Use this", to: .today, in: s, at: d)
        eq(get("Daily/12-26-2026.md"), "---\ndate: 2026-12-26\n---\n\n## Quick notes\n\n- 10:42  [[Notes that last]]: Use this\n  > The best tool\n  > asks for nothing.\n\n## WhatsApp\n", "save: new daily note from the template")
        eq(get("01 Inbox/Sources/Notes that last.md"), "---\ntype: source\nlink: \"https://slowreads.example/notes\"\nauthor: \"[[Maya Chen]]\"\nsite: Slow Reads\npublished: 2026-12-12\ncaptured: 2026-12-26\n---\n", "save: Source note")
        try saveCapture(page, note: "Again", to: .today, in: s, at: d.addingTimeInterval(60))
        check(get("Daily/12-26-2026.md").contains("- 10:42  [[Notes that last]]: Use this\n  > The best tool\n  > asks for nothing.\n- 10:43  [[Notes that last]]: Again"), "save: second capture under the first")
        check(!fm.fileExists(atPath: root.appendingPathComponent("01 Inbox/Sources/Notes that last (Slow Reads).md").path), "save: same page reuses its Source note")
        eq(get("People/Maya Chen.md"), "---\nkind: contact\ntype: person\n---\n", "save: author gets a Person note with the Person type's properties")
        try saveCapture(Capture(kind: .page, app: "Safari", title: "Paul Graham", link: "https://paulgraham.example", author: "Paul Graham"), note: "", to: .today, in: s, at: d)
        check(get("01 Inbox/Sources/Paul Graham.md").contains("author: \"[[People/Paul Graham|Paul Graham]]\""), "save: a page named for its author links to the person, not to itself")
        put("People/Friends/Dana Ortiz.md", "---\ntype: person\n---\nKnown\n")
        put("People/Sam Lee.md", "---\naliases:\n  - Clay Lab\n---\n")
        eq((try personNote("dana ortiz", in: s)) ?? "", "People/Friends/Dana Ortiz", "person: found in a subfolder, any case")
        eq((try personNote("Clay Lab", in: s)) ?? "", "People/Sam Lee", "person: found by alias")
        eq(get("People/Friends/Dana Ortiz.md"), "---\ntype: person\n---\nKnown\n", "person: an existing note is left as it was")
        eq(aliases("---\naliases: [A, \"B c\"]\n---\n").joined(separator: "|"), "A|B c", "aliases: inline list")
        eq(aliases("---\nalias: Solo\n---\n").joined(separator: "|"), "Solo", "aliases: one value")
        var other = page; other.link = "https://elsewhere.example/notes"
        try saveCapture(other, note: "", to: .today, in: s, at: d)
        check(get("Daily/12-26-2026.md").contains("[[Notes that last (Slow Reads)]]"), "save: same title, other page gets its own Source note")
        try saveCapture(video, note: "Brace", to: .today, in: s, at: d)
        check(get("01 Inbox/Videos/How potters center clay.md").hasPrefix("---\ntype: video\n"), "save: YouTube gets a Video note in the inbox, with the Video type's properties")
        check(get("Daily/12-26-2026.md").contains("[[How potters center clay]] at [4:12]"), "save: the daily note links the Video note")
        let path = try saveCapture(page, note: "Read this later\nmore words", to: .inbox, in: s, at: d)
        eq(path, "01 Inbox/Read this later.md", "save: inbox note named from the first line")
        eq(get(path), "---\ntype: capture\ncreated: 2026-12-26T10:42\nsource: \"[[Notes that last]]\"\n---\n\nRead this later\nmore words\n\n> The best tool\n> asks for nothing.\n\nFrom [[Notes that last]]\n", "save: inbox note")
        let path2 = try saveCapture(page, note: "Read this later", to: .inbox, in: s, at: d)
        eq(path2, "01 Inbox/Read this later 2.md", "save: inbox never overwrites a note")
        eq(try saveCapture(Capture(), note: "???", to: .inbox, in: s, at: d), "01 Inbox/Capture 2026-12-26 10-42.md", "save: an inbox note is never a hidden file")
        put("01 Inbox/Sources/Windows page.md", "---\r\ntype: source\r\nlink: \"https://win.example/a\"\r\n---\r\n")
        var win = page; win.title = "Windows page"; win.link = "https://win.example/a"
        try saveCapture(win, note: "", to: .today, in: s, at: d)
        check(!fm.fileExists(atPath: root.appendingPathComponent("01 Inbox/Sources/Windows page (Slow Reads).md").path), "save: a Source note with Windows line ends is found")
        // Details from other apps are one line each, so a title or site can't add lines to a note.
        try saveCapture(Capture(kind: .other, app: "X", title: "Odd\n## Heading"), note: "", to: .today, in: s, at: d)
        check(!get("Daily/12-26-2026.md").contains("\n## Heading"), "save: a title's line break never becomes a heading")
        var odd = page; odd.title = "Odd"; odd.site = "Eve\n---"; odd.link = "https://odd.example/x"
        try saveCapture(odd, note: "", to: .today, in: s, at: d)
        check(get("01 Inbox/Sources/Odd.md").contains("\nsite: Eve ---\n"), "save: a line break never splits the frontmatter")
        // A daily note setting that leads out of the vault is refused.
        var out = s; out.dailyFolder = ""; out.dailyFormat = "[../../escape]"
        do { try saveCapture(Capture(), note: "x", to: .today, in: out, at: d); check(false, "save: outside the vault refused") }
        catch { check(!fm.fileExists(atPath: tmp.appendingPathComponent("escape.md").path) && !fm.fileExists(atPath: tmp.deletingLastPathComponent().appendingPathComponent("escape.md").path), "save: nothing written outside the vault") }
        // A daily note that can't be read as text is never replaced.
        let bad = dailyURL(s, d.addingTimeInterval(86400))
        try? fm.createDirectory(at: bad.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data([0xff, 0xfe, 0x00, 0xd8]).write(to: bad)
        do { try saveCapture(Capture(), note: "x", to: .today, in: s, at: d.addingTimeInterval(86400)); check(false, "save: unreadable note refused") }
        catch { check((try? Data(contentsOf: bad)) == Data([0xff, 0xfe, 0x00, 0xd8]), "save: unreadable note left as it was") }
        // The "/" menu's places
        let studio = ProjectRef(name: "Studio", path: "Projects/Studio")
        let tp = try saveCapture(page, note: "Call Dana friday 3pm\nbring the lease", to: .task, in: s, project: studio, at: d)
        eq(tp, "Tasks/Call Dana.md", "task: a note in LifeWorld's tasks folder")
        let ms = Int(d.timeIntervalSince1970 * 1000), stamp = taskStamp(d)
        eq(get(tp), "---\nstatus: open\npriority: normal\ndue: 2027-01-01T15:00\nprojects:\n  - \"[[Projects/Studio]]\"\ndateCreated: \(stamp)\ndateModified: \(stamp)\nreminders:\n  - id: rem_\(ms)\n    type: relative\n    relatedTo: due\n    offset: PT0M\ntags:\n  - task\nplanned_half: pm\n---\n\nbring the lease\n\n> The best tool\n> asks for nothing.\n\nFrom [[Notes that last]]\n", "task: fields as LifeWorld writes them")
        check(stamp.hasPrefix("2026-12-26T10:42:05.000"), "task: time stamp")
        eq(try saveCapture(Capture(), note: "Call Dana", to: .task, in: s, at: d), "Tasks/Call Dana-2.md", "task: never overwrites a task")
        check(get("Tasks/Call Dana-2.md").contains("\ndue:\n") && !get("Tasks/Call Dana-2.md").contains("reminders"), "task: no day, no reminder")
        do { try saveCapture(page, note: "  ", to: .task, in: s, at: d); check(false, "task: empty words refused") }
        catch { check(!fm.fileExists(atPath: root.appendingPathComponent("Tasks/untitled.md").path), "task: empty words refused, nothing written") }
        do { try saveCapture(Capture(kind: .page, app: "Safari", title: "Only when", link: "https://when.example/x"), note: "tomorrow 3pm", to: .task, in: s, at: d); check(false, "task: only a day refused") } catch { check(error.localizedDescription == TaskError.onlyWhen.localizedDescription && !fm.fileExists(atPath: root.appendingPathComponent("01 Inbox/Sources/Only when.md").path), "task: only a day refused, no Source note left behind") }
        var cb = s; cb.taskSource = "checkbox"; cb.checkboxTag = "todo"
        let cbPath = try saveCapture(Capture(), note: "Pay rent 12/30", to: .task, in: cb, project: studio, at: d)
        eq(cbPath, "Daily/12-30-2026.md", "task: a checkbox vault puts it in that day's note")
        check(get(cbPath).contains("## Tasks\n\n- [ ] Pay rent [[Studio]] #todo 📅 2026-12-30\n"), "task: the checkbox line")
        let rl = try saveCapture(page, note: "Long read", to: .readLater, in: s, project: studio, at: d)
        eq(get(rl), "---\ntype: capture\ncreated: 2026-12-26T10:42\nsource: \"[[Notes that last]]\"\nproject: \"[[Studio]]\"\ntags:\n  - read-later\n---\n\nLong read\n\n> The best tool\n> asks for nothing.\n\nFrom [[Notes that last]]\n", "read later: an inbox note marked to read")
        // LifeWorld's Read later list: reading time, its first tag, and what the menu says
        for (w, m) in [(nil, nil), (0, nil), (199, nil), (200, 1), (344, 1), (346, 2), (2300, 10)] as [(Int?, Int?)] { check(readingMinutes(w) == m, "read later: \(w ?? -1) words") }
        var long = page; long.words = 1150
        var clip = s; clip.readLaterTag = "to read"
        check(get(try saveCapture(long, note: "Timed read", to: .readLater, in: clip, at: d)).contains("\nminutes: 5\ntags:\n  - to read\n---\n"), "read later: minutes and the changed tag")
        check(!get(try saveCapture(long, note: "Timed inbox", to: .inbox, in: s, at: d)).contains("minutes"), "read later: no minutes on a plain inbox note")
        func lwSettings(_ json: String) throws -> VaultSettings {
            let v = tmp.appendingPathComponent("RL"), f = v.appendingPathComponent(".obsidian/plugins/lifeworld/data.json")
            try fm.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try json.write(to: f, atomically: true, encoding: .utf8)
            return try readSettings(v)
        }
        for (json, tag) in [("{}", "read-later"), (##"{"read-later":{"tags":["#Articles/","x"]}}"##, "Articles"), (#"{"read-later":{"tags":" , #later"}}"#, "later"),
                            (#"{"read-later":{"tags":[]}}"#, "read-later"), (#"{"read-later":{"tags":[7," "]}}"#, "read-later"), (#"{"read-later":{"tags":7}}"#, "read-later"), (#"{"read-later":"x"}"#, "read-later")] {
            eq(try lwSettings(json).readLaterTag, tag, "read later: tag from \(json)")
        }
        check(try lwSettings("{}").readLaterOn && lwSettings(#"{"lifeworld":{"parts":{"read-later":true}}}"#).readLaterOn, "read later: on unless switched off")
        check(try !lwSettings(#"{"lifeworld":{"parts":{"read-later":false}}}"#).readLaterOn, "read later: switched off")
        eq(menuItems(.actions, "read").map(\.detail).joined(), "Read later list", "menu: Read later goes to the list")
        eq(menuItems(.actions, "read", readLaterOn: false).map(\.detail).joined(), "Inbox, marked to read", "menu: Read later with the part off")
        put("Work/Studio lease.md", "# Lease\n\n- first\n")
        let sPerson = s.atTypes.first { $0.name == "Person" }!, sCompany = s.atTypes.first { $0.name == "Company" }!
        try saveCapture(Capture(), note: "Ask [[Lee Park]]", to: .note("Work/Studio lease.md"), in: s, linked: [OwnLink(name: "Lee Park", type: sPerson), OwnLink(name: "Not Linked", type: sPerson)], at: d)
        eq(get("Work/Studio lease.md"), "# Lease\n\n- first\n- 10:42  Ask [[Lee Park]]\n", "note: added to the end of a picked note")
        check(fm.fileExists(atPath: root.appendingPathComponent("People/Lee Park.md").path), "person: a picked person gets a Person note")
        check(!fm.fileExists(atPath: root.appendingPathComponent("People/Not Linked.md").path), "person: one taken out of the words gets none")
        try saveCapture(Capture(), note: "Call [[Acme]] about [[Dana Ortiz]]", to: .inbox, in: s, linked: [OwnLink(name: "Acme", type: sCompany), OwnLink(name: "Dana Ortiz", type: sPerson)], at: d)
        eq(get("Orgs/Acme.md"), "---\ntype: company\n---\n", "@ list: a new Company is made in its folder with its properties")
        eq(get("People/Friends/Dana Ortiz.md"), "---\ntype: person\n---\nKnown\n", "@ list: a note already there is left as it was")
        put("Orgs/Acme Inc..md", "Known\n")
        try saveCapture(Capture(), note: "Met [[Acme Inc.]] and [[Clay Lab]]", to: .note("Work/Studio lease.md"), in: s, linked: [OwnLink(name: "Acme Inc.", type: sCompany), OwnLink(name: "Clay Lab", type: sPerson)], at: d)
        check(!fm.fileExists(atPath: root.appendingPathComponent("Orgs/Acme Inc.md").path), "@ list: picking a note whose name ends in a period makes no second note")
        check(get("Work/Studio lease.md").contains("Met [[Acme Inc.]] and [[Sam Lee|Clay Lab]]"), "@ list: a name found as another note's alias links to that note")
        put("Topics/Mercury.md", "A topic\n")
        try saveCapture(Capture(), note: "Hired [[Mercury]] and [[Acme]]", to: .note("Work/Studio lease.md"), in: s, linked: [OwnLink(name: "Mercury", type: sCompany), OwnLink(name: "Acme", type: sCompany)], at: d)
        check(get("Work/Studio lease.md").contains("Hired [[Orgs/Mercury|Mercury]] and [[Acme]]"), "@ list: a new note sharing its name with another links by its folder, so it opens the one picked")
        eq(get("Topics/Mercury.md"), "A topic\n", "@ list: the other note of that name is left as it was")
        let inboxed = try saveCapture(Capture(), note: "[[Mercury]]", to: .inbox, in: s, linked: [OwnLink(name: "Mercury", type: sCompany)], at: d)
        check(get(inboxed).contains("[[Orgs/Mercury|Mercury]]") && inboxed.hasSuffix("/Mercury.md"), "@ list: an Inbox note named for a pick links to the pick, not to itself")
        let lead = NoteType(name: "Lead", folder: s.inboxFolder)
        let leadSaved = try saveCapture(Capture(), note: "[[Zora]]", to: .inbox, in: s, linked: [OwnLink(name: "Zora", type: lead)], at: d)
        check(leadSaved.hasSuffix("/Zora 2.md") && get(joinPath(s.inboxFolder, "Zora.md")).hasPrefix("---"), "@ list: a type kept in the Inbox folder keeps its new note; the capture takes the next name")
        put("Orgs/Old/Zeta.md", "old\n"); put("Orgs/Zeta.md", "now\n")
        eq(try ownNote("Zeta", sCompany, in: s) ?? "", "Orgs/Zeta", "@ list: a note right in the type's folder before one further down")
        put("Topics/Lee Park.md", "A topic\n")
        let filed = try saveCapture(Capture(), note: "Call [[Lee Park]] soon", to: .inbox, in: s, linked: [OwnLink(name: "Lee Park", type: sPerson)], at: d)
        check(filed.hasSuffix("/Call Lee Park soon.md") && get(filed).contains("Call [[People/Lee Park|Lee Park]] soon"), "@ list: a folder in a link stays out of the Inbox note's name")
        do { try saveCapture(Capture(), note: "x", to: .note("Gone.md"), in: s, at: d); check(false, "note: a missing note refused") }
        catch { check(!fm.fileExists(atPath: root.appendingPathComponent("Gone.md").path), "note: a missing note is not made") }
        try saveCapture(Capture(), note: "Glaze test", to: .today, in: s, project: studio, at: d)
        check(get("Daily/12-26-2026.md").contains("- 10:42  Glaze test [[Studio]]"), "today: a linked project goes on the line")
        put("Projects/Studio.md", "---\ntype: project\nstatus: active\n---\n")
        put("Projects/Old.md", "---\ntype: project\nstatus: done\n---\n")
        put("Projects/Home.md", "---\ntype: area\n---\n")
        put("Projects/Plain.md", "Just a note\n")
        eq(openProjects(s).map(\.name).joined(separator: "|"), "Home|Studio", "projects: areas first, open projects only")
        check(vaultNotes(s).contains("Work/Studio lease.md") && !vaultNotes(s).contains(where: { $0.hasPrefix(".obsidian") }), "notes: every note, hidden folders left out")

        // A damaged settings file stops the save instead of quietly using defaults.
        put(".obsidian/plugins/lifeworld-capture/data.json", #"{"inboxFolder":"#)
        do { _ = try readSettings(root); check(false, "settings: a damaged file is refused") }
        catch { check(error.localizedDescription.contains("lifeworld-capture/data.json"), "settings: a damaged file is refused") }
        fm.createFile(atPath: root.appendingPathComponent(".obsidian/plugins/lifeworld-capture/data.json").path, contents: Data())
        check((try? readSettings(root)) == nil, "settings: an empty file is refused too")
        // A template typed with ".md" is still found.
        var tplMd = s; tplMd.dailyTemplate = "Templates/Day.md"
        try saveCapture(Capture(), note: "x", to: .today, in: tplMd, at: d.addingTimeInterval(2 * 86400))
        check(get("Daily/12-28-2026.md").hasPrefix("---\ndate: 2026-12-28\n"), "save: a template named with .md is used")

        // Pictures: saved where Obsidian puts attachments, named as Obsidian names pasted ones, shown under the line.
        let pic = Picture(data: Data([0x89, 0x50, 0x4e, 0x47]), ext: "png")
        var att = s; att.attachmentFolder = "Assets/Images"
        try saveCapture(page, note: "With a picture", to: .today, in: att, pictures: [pic, pic], at: d.addingTimeInterval(3 * 86400))
        check(get("Daily/12-29-2026.md").contains("- 10:42  [[Notes that last]]: With a picture\n  ![[Pasted image 20261229104205.png]]\n  ![[Pasted image 20261229104205 1.png]]\n  > The best tool\n"), "pictures: shown under the daily line, before the quote")
        check((try? Data(contentsOf: root.appendingPathComponent("Assets/Images/Pasted image 20261229104205 1.png"))) == pic.data, "pictures: written into the attachment folder, never over each other")
        var rel = s; rel.attachmentFolder = "./attachments"
        let pn = try saveCapture(Capture(), note: "Pic note", to: .inbox, in: rel, pictures: [pic], at: d)
        eq(get(pn), "---\ntype: capture\ncreated: 2026-12-26T10:42\n---\n\nPic note\n\n![[Pasted image 20261226104205.png]]\n", "pictures: in an inbox note")
        check(fm.fileExists(atPath: root.appendingPathComponent("01 Inbox/attachments/Pasted image 20261226104205.png").path), "pictures: \"./\" means beside the note")
        try saveCapture(Capture(), note: "", to: .today, in: s, pictures: [pic], at: d.addingTimeInterval(4 * 86400))
        check(fm.fileExists(atPath: root.appendingPathComponent("Pasted image 20261230104205.png").path), "pictures: \"/\" means the vault's top folder")
        do { try saveCapture(Capture(), note: "x", to: .note("Gone too.md"), in: att, pictures: [pic], at: d.addingTimeInterval(5 * 86400)); check(false, "pictures: a failed save is refused") }
        catch { check(!fm.fileExists(atPath: root.appendingPathComponent("Assets/Images/Pasted image 20261231104205.png").path), "pictures: a failed save leaves no picture behind") }

        // ⌘V: what counts as a picture on the clipboard
        let pb = NSPasteboard(name: NSPasteboard.Name("capturepro-selftest-\(getpid())"))
        defer { pb.releaseGlobally() }
        let bmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let pngData = bmp.representation(using: .png, properties: [:])!, tiffData = bmp.tiffRepresentation!
        pb.clearContents(); pb.setData(pngData, forType: .png)
        check(pictures(from: pb) == [Picture(data: pngData, ext: "png")], "paste: a copied picture")
        pb.declareTypes([.png, .string], owner: nil); pb.setData(pngData, forType: .png); pb.setString("https://img.example/a.png", forType: .string)
        check(pictures(from: pb).count == 1, "paste: a browser's Copy Image (the picture plus its address)")
        pb.declareTypes([.tiff, .string], owner: nil); pb.setData(tiffData, forType: .tiff); pb.setString("Words from Pages", forType: .string)
        check(pictures(from: pb).isEmpty, "paste: text that carries a picture along pastes as text")
        pb.clearContents(); pb.setData(tiffData, forType: .tiff)
        check(pictures(from: pb).first?.ext == "png", "paste: a TIFF picture becomes PNG")
        let tiffFile = tmp.appendingPathComponent("shot.tiff"), pngFile = tmp.appendingPathComponent("shot.png"), txtFile = tmp.appendingPathComponent("notes.txt")
        try tiffData.write(to: tiffFile); try pngData.write(to: pngFile); try Data("hi".utf8).write(to: txtFile)
        pb.clearContents(); pb.writeObjects([pngFile as NSURL, tiffFile as NSURL])
        check(pictures(from: pb).map(\.ext) == ["png", "png"] && pictures(from: pb).first?.data == pngData, "paste: picture files copied in Finder, kept as they are or made PNG")
        pb.clearContents(); pb.writeObjects([txtFile as NSURL])
        check(pictures(from: pb).isEmpty, "paste: a file that isn't a picture is not added")
    } catch {
        check(false, "save threw: \(error)")
    }

    // Which page: Dia's Peek preview floats over the tab the browser reports, so the page on screen wins.
    let tab = PageRef(url: "https://www.youtube.com/results?search_query=clay", title: "clay - YouTube")
    let peek = PageRef(url: "https://www.youtube.com/watch?v=abc", title: "How potters center clay - YouTube")
    check(pickPage(shown: peek, script: tab).map { $0.page == peek && !$0.details } == true, "page: a Peek preview beats the tab behind it, without that tab's details")
    check(pickPage(shown: tab, script: tab).map { $0.page == tab && $0.details } == true, "page: the tab on screen gets its details read")
    check(pickPage(shown: nil, script: tab).map { $0.page == tab && $0.details } == true, "page: nothing read on screen falls back to the tab")
    check(pickPage(shown: PageRef(url: "about:blank", title: ""), script: tab)?.page == tab, "page: a shown page that isn't on the web is ignored")
    check(pickPage(shown: peek, script: nil).map { $0.page == peek && !$0.details } == true, "page: the page on screen alone is enough")

    // Which app: one left in front with no window of its own gives way to the window on top.
    check(pickSource(front: "Obsidian", inWindow: false, top: "Dia", last: "Obsidian") == "Dia", "source: an app with no window in front gives way to the window on top")
    check(pickSource(front: "Obsidian", inWindow: true, top: "Dia", last: nil) == "Obsidian", "source: the app whose window you are in")
    check(pickSource(front: "CleanYard", inWindow: false, top: nil, last: "Dia") == "Dia", "source: a menu bar app in front falls back to the last app")
    check(pickSource(front: "Safari", inWindow: false, top: nil, last: nil) == "Safari", "source: nothing else known keeps the front app")

    // A strip along the top moves the window: the note box fills the rest, and a drag there selects words.
    MainActor.assumeIsolated {
        let host = NSHostingView(rootView: CaptureView(model: CaptureModel()))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = host
        w.setContentSize(host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let top = NSPoint(x: host.bounds.midX, y: host.isFlipped ? 10 : host.bounds.height - 10)
        let hit = host.hitTest(host.convert(top, to: host.superview))
        check(hit is DragHandle.Strip, "window: the top strip is there to drag the window by (hit \(hit.map { String(describing: type(of: $0)) } ?? "nothing"))")

        // The real window grows with what it holds (a long quote, the person list), so nothing is cut off, the strip included.
        let pc = PanelController(), m = pc.model
        m.capture = Capture(kind: .page, app: "Dia", title: "The Philosophy of Obsidian", link: "https://example.com", selection: String(repeating: "A long quote that fills the box. ", count: 20))
        m.note = "Ask /"; m.noteChanged()
        m.vault = s; m.lists = ([], ["Person": (1...8).map { "Person \($0)" }], []); m.menu = .people
        let p = pc.panel
        p.setFrameAutosaveName("")  // the test never moves the window's saved spot
        p.setFrameOrigin(NSPoint(x: 100, y: 100)); p.orderFront(nil)
        for _ in 0..<5 { p.contentView?.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        let need = (p.contentView as? NSHostingView<CaptureView>)?.fittingSize.height ?? 0
        check(p.frame.height >= need - 1, "window: grows to fit a long quote and the person list (window \(Int(p.frame.height)), needs \(Int(need)))")
        if let vis = (p.screen ?? NSScreen.main)?.visibleFrame {
            check(p.frame.minY >= vis.minY - 1 && p.frame.maxY <= vis.maxY + 1, "window: grown near the bottom of the screen, it stays on screen (\(p.frame) in \(vis))")
        }
        if let cv = p.contentView {
            let hit2 = cv.hitTest(cv.convert(NSPoint(x: cv.bounds.midX, y: cv.isFlipped ? 10 : cv.bounds.height - 10), to: cv.superview))
            check(hit2 is DragHandle.Strip, "window: the drag strip is still at the top when the window is full (hit \(hit2.map { String(describing: type(of: $0)) } ?? "nothing"))")
        }
        p.orderOut(nil)

        // Typing @ or [[ opens a list; the pick goes into your words as a link.
        let t = CaptureModel()
        t.vault = s
        t.note = "I listened to a podcast with @"; t.noteChanged()
        check(t.menu == .at, "pickers: @ after a space opens the type list")
        t.lists = ([], ["Person": ["Alexa Gomez", "Steph Ango"], "Company": [], "Source": [], "Video": []], ["Companies/Obsidian.md", "Work/Obsidian plugins.md"])
        eq(t.items.map(\.title).joined(separator: "|"), "Source|Video|Person|Company|Note", "pickers: LifeWorld's types, in its order")
        if let p = t.items.first(where: { $0.title == "Person" }) { t.choose(p) }
        t.noteChanged()  // the window does this when the words change
        check(t.note == "I listened to a podcast with @Person/" && t.menu == .at, "pickers: picking a type puts it after the @ and keeps the list open")
        for ch in "Steph Ango" { t.note.append(ch); t.noteChanged(); if t.menu == nil { break } }
        check(t.menu == .at, "pickers: the list stays open through the space in a name")
        if let first = t.items.first { t.choose(first) }
        eq(t.note, "I listened to a podcast with [[Steph Ango]] ", "pickers: the person picked goes in as a link")
        check(t.linked.map(\.name) == ["Steph Ango"], "pickers: the person picked is linked to the capture")
        t.note += "who is the CEO of [["; t.noteChanged()
        check(t.menu != nil, "pickers: [[ opens the note list")
        t.note += "obsid"; t.noteChanged()
        eq(t.items.map(\.title).joined(separator: "|"), "Obsidian|Obsidian plugins|Link to “obsid”", "pickers: notes found by name, plus a new one")
        if let first = t.items.first { t.choose(first) }
        eq(t.note, "I listened to a podcast with [[Steph Ango]] who is the CEO of [[Obsidian]] ", "pickers: the note picked goes in as a link")
        t.note += "mail me at john@"; t.noteChanged()
        check(t.menu == nil, "pickers: an @ inside a word (an email address) opens nothing")
        t.note = "Meet @"; t.noteChanged(); t.note += " "; t.noteChanged()
        check(t.menu == nil, "pickers: @ followed by a space closes the list")
        t.note = "Ping @"; t.noteChanged(); t.note += "team tomorrow"; t.noteChanged()
        check(t.menu == nil, "pickers: words after @ that aren't a name close the list, so Return starts a new line")
        t.note = "Met @"; t.noteChanged()
        for ch in "Person/Mara Lopez" { t.note.append(ch); t.noteChanged(); if t.menu == nil { break } }
        eq(t.items.last?.title ?? "", "Add “Mara Lopez” as a new Person", "pickers: a new two-word name can be added after its type")
        if let last = t.items.last { t.choose(last) }
        eq(t.note, "Met [[Mara Lopez]] ", "pickers: the new name goes in as a link")
        _ = try? saveCapture(Capture(), note: t.note, to: .inbox, in: s, linked: t.linked, at: d)
        eq(get("People/Mara Lopez.md"), "---\nkind: contact\ntype: person\n---\n", "pickers: the new person gets a note in the Person folder on save")
        t.note = "Met @"; t.noteChanged(); t.note += "Dana Ortiz"; t.noteChanged()
        check(t.menu == nil, "pickers: a new name with no type first is just words (Return starts a new line)")
        t.note = "Met @"; t.noteChanged(); t.note += "steph ango"; t.noteChanged()
        eq(t.items.first?.title ?? "", "Steph Ango", "pickers: a known person typed in small letters with a space is still found")
        t.note = "See [["; t.noteChanged(); t.note += "Brand new"; t.noteChanged()
        if let last = t.items.last { t.choose(last) }
        eq(t.note, "See [[Brand new]] ", "pickers: a name that is no note yet still goes in as a link")
        t.note = "Learn [["; t.noteChanged(); t.note += "Node.js"; t.noteChanged()
        if let last = t.items.last { t.choose(last) }
        eq(t.note, "Learn [[Node.js]] ", "pickers: a new note's name keeps its dot")
        t.lists = ([], [:], ["Companies/Obsidian.md", "Topics/Obsidian.md"])
        t.note = "See [["; t.noteChanged(); t.note += "Obsid"; t.noteChanged()
        if let c = t.items.first(where: { $0.detail == "Companies" }) { t.choose(c) }
        eq(t.note, "See [[Companies/Obsidian|Obsidian]] ", "pickers: of two notes with one name, the one picked is linked by its folder")
    }

    print("\(passed) passed, \(failed) failed")
    return failed == 0
}

// MARK: off-screen pictures of the window

@MainActor func render(to folder: URL) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let samples: [(String, Capture, String)] = [
        ("page", Capture(kind: .page, app: "Safari", title: "Notes that last", link: "https://slowreads.example", site: "Slow Reads", author: "Maya Chen", published: "2026-12-12",
                         selection: "The best capture tool asks for nothing up front: it keeps the words, remembers where they came from, and lets you sort later."), "Use this for the LifeWorld Capture manual intro #writing"),
        ("video", Capture(kind: .video, app: "Dia", title: "How potters center clay", link: "https://www.youtube.com/watch?v=x", site: "YouTube", author: "Clay Lab", seconds: 252), "Try the elbow brace next session"),
        ("mail", Capture(kind: .mail, app: "Mail", title: "Re: Studio lease renewal", link: "message://x", author: "Dana Ortiz"), "Call Dana friday 3pm about the lease"),
        ("song", Capture(kind: .song, app: "Spotify", title: "Holocene", link: "https://open.spotify.com/track/x", site: "Bon Iver", author: "Bon Iver", seconds: 167), "Playlist for the studio open day"),
        ("other", Capture(kind: .other, app: "Numbers", title: "Pricing.numbers", selection: "Shipping: 12.50"), ""),
    ]
    for (name, c, note) in samples {
        let m = CaptureModel()
        m.capture = c
        m.note = note
        for (look, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            snap(CaptureView(model: m).padding(30).background(Color(red: 0.42, green: 0.56, blue: 0.66)), "capture-\(name)-\(look)", appearance, to: folder)
        }
    }
    // The "/" menu: the actions, a project list, a person being added, a note being found, and a task picked.
    let bg = Color(red: 0.42, green: 0.56, blue: 0.66)
    let mail = samples[2].1
    let demo: VaultSettings = {
        var v = VaultSettings(root: FileManager.default.temporaryDirectory.appendingPathComponent("capturepro-render-none"))
        v.noteTypes = ["Person", "Company", "Project", "Place", "Topic"].map { NoteType(name: $0, folder: $0 + "s") }
        return v
    }()
    let menus: [(String, (CaptureModel) -> Void)] = [
        ("actions", { $0.note = "Call Dana friday 3pm about the lease /"; $0.noteChanged() }),
        ("projects", { $0.note = "Glaze order /"; $0.noteChanged(); $0.lists = ([ProjectRef(name: "Home", path: "P/Home"), ProjectRef(name: "Spring show", path: "P/Spring show"), ProjectRef(name: "Studio lease", path: "P/Studio lease")], [:], []); $0.menu = .projects; $0.pick = 1 }),
        ("people", { $0.vault = demo; $0.note = "Ask /"; $0.noteChanged(); $0.lists = ([], ["Person": ["Lee Park", "Maya Chen"]], []); $0.menu = .people; $0.note = "Ask /lee" }),
        ("places", { $0.note = "Lease notes /"; $0.noteChanged(); $0.lists = ([], [:], ["Work/Studio lease.md", "Work/Lease renewal 2027.md"]); $0.menu = .places; $0.note = "Lease notes /lease" }),
        ("mention", { $0.vault = demo; $0.note = "Podcast with @"; $0.noteChanged() }),
        ("mention-person", { $0.vault = demo; $0.note = "Podcast with @"; $0.noteChanged(); $0.lists = ([], ["Person": ["Lee Park", "Maya Chen", "Steph Ango", "Stella Reyes"]], []); $0.note += "Person/St"; $0.noteChanged() }),
        ("mention-new", { $0.vault = demo; $0.note = "Podcast with @"; $0.noteChanged(); $0.lists = ([], ["Person": ["Lee Park", "Steph Ango"]], []); $0.note += "Person/Mara Lopez"; $0.noteChanged() }),
        ("link", { $0.note = "Podcast with [[Steph Ango]] who is the CEO of [["; $0.noteChanged(); $0.lists = ([], [:], ["Companies/Obsidian.md", "Work/Obsidian plugins.md"]); $0.note += "Obsid"; $0.noteChanged() }),
        ("task", { $0.note = "Call Dana friday 3pm about the lease"; $0.dest = .task; $0.project = ProjectRef(name: "Studio lease", path: "P/Studio lease") }),
    ]
    for (name, set) in menus {
        let m = CaptureModel()
        m.capture = mail
        set(m)
        snap(CaptureView(model: m).padding(30).background(bg), "menu-\(name)-dark", .darkAqua, to: folder)
    }

    // A pasted picture
    let photo = NSImage(size: NSSize(width: 240, height: 160), flipped: false) { r in
        NSGradient(starting: NSColor(red: 0.85, green: 0.55, blue: 0.35, alpha: 1), ending: NSColor(red: 0.30, green: 0.40, blue: 0.55, alpha: 1))?.draw(in: r, angle: 35)
        return true
    }
    if let t = photo.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
        let m = CaptureModel()
        m.capture = samples[0].1
        m.note = "Glaze colors to try"
        m.pictures = [Picture(data: png, ext: "png"), Picture(data: png, ext: "png")]
        snap(CaptureView(model: m).padding(30).background(bg), "capture-picture-dark", .darkAqua, to: folder)
    }

    let ask = CaptureModel()
    ask.needsAccess = true
    snap(CaptureView(model: ask).padding(30).background(Color(red: 0.42, green: 0.56, blue: 0.66)), "capture-needs-access-dark", .darkAqua, to: folder)

    // The settings window: as it opens, while recording, keys taken, and with Accessibility off.
    let states: [(String, (SettingsModel) -> Void)] = [
        ("normal", { _ in }),
        ("recording", { $0.recording = true }),
        ("taken", { $0.problem = "macOS already uses ⌘Space. Your shortcut is still ⌃⌥⇧⌘L." }),
        ("no-access", { $0.hasAccess = false; $0.atLogin = false }),
    ]
    for (name, set) in states {
        let m = SettingsModel()
        m.vault = "Pottery Studio"; m.atLogin = true; m.hasAccess = true
        set(m)
        for (look, appearance) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
            snap(SettingsView(model: m), "settings-\(name)-\(look)", appearance, to: folder)
        }
    }
}

// A real window off screen: the note box is an AppKit view, which ImageRenderer can't draw.
@MainActor func snap(_ view: some View, _ name: String, _ appearance: NSAppearance.Name, to folder: URL) {
    _ = NSApplication.shared
    let host = NSHostingView(rootView: view)
    host.frame.size = host.fittingSize
    let w = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    w.appearance = NSAppearance(named: appearance)
    w.contentView = host
    host.layoutSubtreeIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
    host.cacheDisplay(in: host.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name).png"))
    print("\(name).png")
}
