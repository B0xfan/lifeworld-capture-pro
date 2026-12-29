// -selftest: the filing rules and every vault write, on a scratch vault in a temporary folder (never a real
// vault). Prints one line per check and "DONE failures=N" for the cloud job. -demo: made-up screens.
import Foundation

func selfTest() -> Bool {
    var failures = 0
    func check(_ ok: Bool, _ name: String) { print((ok ? "ok   " : "FAIL ") + name); if !ok { failures += 1 } }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("lwvoice-selftest-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let d = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 29, hour: 9, minute: 12))!  // a Tuesday
    let today = "2026-12-29"
    func text(_ p: String) -> String? { try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8) }

    check(spokenTimes("Call Ana on Friday at three") == "Call Ana on Friday at 3pm", "spoken hour reads as afternoon")
    check(spokenTimes("at 10") == "at 10am" && spokenTimes("at 3:30") == "at 3:30pm", "digits without am/pm")
    check(spokenTimes("meet at 9 am") == "meet at 9 am" && spokenTimes("at 5pm") == "at 5pm", "a said am/pm is left alone")
    check(guessKind("Call Ana about the deposit on Friday at three and ask if the kiln is free.", today: today).0 == .both, "a day makes it both")
    check(guessKind("The light on the hill was great this morning", today: today).0 == .note, "a thought is a note, even with 'this morning'")
    check(guessKind("Buy more clay", today: today).0 == .both, "a to-do word makes it both")
    check(guessKind("I think the blue glaze works", today: today, todo: true).0 == .both, "the on-device model's to-do answer counts")
    check(guessKind("task light bulbs", today: today) == (.task, "Light bulbs"), "saying task first chooses task")
    check(guessKind("Note, call mom", today: today) == (.note, "Call mom"), "saying note first chooses note")
    check(spokenTimes("at one point I saw it") == "at one point I saw it", "'at one point' is no time")
    check(firstSentence("One thing. Two things.") == "One thing", "first sentence")
    check(firstSentence("Call Dr. Smith on Friday. Bring notes.") == "Call Dr. Smith on Friday", "'Dr.' does not end a sentence")
    check(firstSentence("Friday at 3 p.m. Then lunch.") == "Friday at 3 p.m.", "'p.m.' keeps its dot")
    check(firstSentence("Meet Ana at 3 p.m. on Friday. Bring the forms.") == "Meet Ana at 3 p.m. on Friday", "'p.m.' then a small letter is one sentence")
    check(spokenTimes("at seven tomorrow evening") == "at 7pm tomorrow evening" && spokenTimes("at three this afternoon") == "at 3pm this afternoon", "a half after the day word counts")
    check(guessKind("Note", today: today) == (.note, "Note"), "'Note' alone is still saved")
    check(spokenTimes("at three in the afternoon") == "at 3pm in the afternoon" && spokenTimes("at seven in the evening") == "at 7pm in the evening"
          && spokenTimes("at eleven in the morning") == "at 11am in the morning", "'in the evening' sets the half")
    check(spokenTimes("lunch at three forks") == "lunch at three forks", "'at three forks' is no time")
    check(spokenTimes("Call Ana at three about the deposit") == "Call Ana at 3pm about the deposit", "'at three about' is a time")

    do {
        try fm.createDirectory(at: root.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        let s = try readSettings(root)

        let both = try file("Call Ana about the deposit on Friday at three. Ask if the kiln is free.", as: .both, in: s, at: d)
        let task = text("Tasks/Call Ana about the deposit.md") ?? ""
        check(task.contains("due: 2027-01-01T15:00"), "task is due Friday 3 PM")
        check(task.contains("Ask if the kiln is free."), "task keeps all the words")
        let daily = text("2026-12-29.md") ?? ""
        check(daily.contains("## Quick notes") && daily.contains("- 09:12  Call Ana about the deposit") && daily.contains("→ [[Call Ana about the deposit]]"), "note in Quick notes, linked to the task")
        check(both.heard == "on Friday at 3pm" && both.changes.count == 2, "saved record")
        try undo(both, in: s)
        check(text("Tasks/Call Ana about the deposit.md") == nil && text("2026-12-29.md") == nil, "undo removes the task and the new daily note")

        // With no daily note at all, a task-only save records no change to it, so Undo still works.
        let lone = try file("Order clay on Friday", as: .task, in: s, at: d)
        try undo(lone, in: s)
        check(text("Tasks/Order clay.md") == nil && text("2026-12-29.md") == nil && text("2027-01-01.md") == nil, "undo works when no daily note exists")

        let later = try file("Tomorrow. Call the bank.", as: .both, in: s, at: d)
        check(text("Tasks/Call the bank.md")?.contains("planned_day: 2026-12-30") == true, "a first sentence of only a day lends it to the next")
        try undo(later, in: s)
        let when = try file("Friday at three", as: .task, in: s, at: d)
        check(when.kind == .note && text("2026-12-29.md")?.contains("Friday at three") == true, "only a day said is saved as a note, not refused")
        try undo(when, in: s)

        let move = try file("Move Friday meeting to Monday !high", as: .task, day: "2027-01-05", in: s, at: d)
        let mv = text("Tasks/Move meeting to Monday.md") ?? ""
        check(mv.contains("planned_day: 2027-01-05") && mv.contains("priority: high"), "a picked day beats a day word left in the name, and the priority stays")
        try undo(move, in: s)
        let water = try file("Water plants every day", as: .task, in: s, at: d)
        check(text("Tasks/Water plants every day.md") != nil, "a repeat gets no 'today' added")
        try undo(water, in: s)
        let water2 = try file("Water plants every day", as: .task, day: today, in: s, at: d)
        check(text("Tasks/Water plants every day.md") != nil, "a picked day never goes in a repeat's name")
        try undo(water2, in: s)
        let twice = try file("Friday. At three.", as: .task, in: s, at: d)
        check(twice.kind == .note, "two sentences of only when are saved as a note")
        try undo(twice, in: s)

        var boxes = s; boxes.taskSource = "checkbox"
        let box = try file("Buy clay tomorrow", as: .task, in: boxes, at: d)
        check(text("2026-12-30.md")?.contains("- [ ] Buy clay") == true, "checkbox tasks go in that day's daily note")
        try undo(box, in: boxes)
        check(text("2026-12-30.md") == nil, "undo takes the checkbox task out")

        // "Both" where the note can't be written: the task is taken back out, so a retry adds no second one.
        var out = s; out.dailyFormat = "[../../escape]"
        do { _ = try file("Buy glaze", as: .both, in: out, at: d); check(false, "a failed note is refused") }
        catch { check(text("Tasks/Buy glaze.md") == nil, "a failed note takes its task back out") }

        let start = "# Tuesday\n\n## Quick notes\n- 07:05  earlier\n"
        try start.write(to: root.appendingPathComponent("2026-12-29.md"), atomically: true, encoding: .utf8)
        let note = try file("The light on the hill was great", as: .note, in: s, at: d)
        check(text("2026-12-29.md")?.contains("- 09:12  The light on the hill was great") == true && note.changes.count == 1, "a note is one line, no task")
        try undo(note, in: s)
        check(text("2026-12-29.md") == start, "undo puts the daily note back exactly")

        let plain = try file("Order more clay", as: .task, in: s, at: d)
        check(text("Tasks/Order more clay.md")?.contains("planned_day: \(today)") == true, "no day said means today")
        check(text("2026-12-29.md") == start, "task only leaves the daily note alone")
        try undo(plain, in: s)

        let moved = try file("Call Ana on Friday", as: .task, day: "2027-01-05", in: s, at: d)
        check(text("Tasks/Call Ana.md")?.contains("planned_day: 2027-01-05") == true, "a day picked in Edit wins")
        try "changed".write(to: root.appendingPathComponent("Tasks/Call Ana.md"), atomically: true, encoding: .utf8)
        var refused = false
        do { try undo(moved, in: s) } catch FilingError.changed(_) { refused = true }
        check(refused && text("Tasks/Call Ana.md") == "changed", "undo leaves a note changed since alone")
    } catch {
        check(false, "vault writes: \(error.localizedDescription)")
    }
    print("DONE failures=\(failures)")
    return failures == 0
}

extension VoiceModel {
    func loadDemo(_ screen: String) {
        demo = true
        vaultName = "My Vault"
        welcomeDone = screen != "welcome"
        if screen == "welcome" { vaultName = nil }
        let cal = Calendar.current, base = cal.startOfDay(for: Date())
        func at(_ h: Int, _ mi: Int) -> Date { cal.date(byAdding: .minute, value: h * 60 + mi, to: base)! }
        let call = Saved(at: at(9, 12), words: "Call Ana about the deposit on Friday at three and ask if the kiln is free on Saturday.", kind: .both,
                         title: "Call Ana about the deposit", when: "Due Fri, 3:00 PM", heard: "Friday at three")
        today = [call,
                 Saved(at: at(8, 40), words: "Order more clay for the studio", kind: .task, title: "Order more clay for the studio", when: "On today"),
                 Saved(at: at(7, 5), words: "The light on the hill was great this morning", kind: .note, title: "The light on the hill was great this morning", when: "")]
        switch screen {
        case "listening": stage = .listening; rec.seconds = 9; rec.finished = "Call Ana about the deposit on Friday at three and ask"; rec.guess = "if the…"
        case "saved", "edit": stage = .saved(call)
        default: stage = .ready
        }
    }
}
