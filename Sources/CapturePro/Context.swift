// Reading the app you were in when you pressed the shortcut: your selection, then the page, message or song.
// Needs Accessibility (selection, window title) and, per app, macOS's "control this app" permission.
import AppKit
import ApplicationServices

enum Browser {
    static let safari = "com.apple.Safari"
    // Chrome's scripting words: Chrome, Edge, Brave, Arc, Dia.
    static let chromeLike: [String: String] = [
        "com.google.Chrome": "Chrome", "com.microsoft.edgemac": "Edge", "com.brave.Browser": "Brave",
        "company.thebrowser.Browser": "Arc", "company.thebrowser.dia": "Dia",
    ]
}

// Runs AppleScript; nil on any error (the app refused, the permission was declined, nothing open).
@MainActor func runScript(_ source: String) -> String? {
    var err: NSDictionary?
    // An app that hangs must not freeze the window for macOS's default two minutes.
    let out = NSAppleScript(source: "with timeout of 5 seconds\n\(source)\nend timeout")?.executeAndReturnError(&err)
    if let err { NSLog("CapturePro script: %@", err) }
    return err == nil ? out?.stringValue : nil
}
private func asLiteral(_ s: String) -> String {
    "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

// The page's author, date, site name, video position and word count, read by a page script. Safari and Chrome only run
// it with their "Allow JavaScript from Apple Events" switch on; without it (and always in Dia) this is nil.
private let pageScript = """
(function(){function m(s){var e=document.querySelector(s);return e?(e.getAttribute('content')||e.textContent||'').trim():''}
var a=m('meta[name="author"]')||m('meta[property="article:author"]')||m('[itemprop="author"] [itemprop="name"]')||m('a[rel="author"]');
if(location.hostname.indexOf('youtube.')>=0){var o=document.querySelector('#owner #channel-name a, ytd-channel-name a');if(o)a=o.textContent.trim()}
var t=document.querySelector('time[datetime]');
var d=m('meta[property="article:published_time"]')||m('meta[itemprop="datePublished"]')||m('meta[name="date"]')||(t?t.getAttribute('datetime'):'');
var v=document.querySelector('video');
// the longest one: a page's teasers can be <article> too, so a short one gives way to <main>
function n(s){return Math.max.apply(null,[0].concat([].map.call(document.querySelectorAll(s),function(e){return (e.innerText||'').split(/\\s+/).filter(Boolean).length})))}
var w=n('article');if(w<200)w=Math.max(w,n('main'))||n('body');
return [a,d,m('meta[property="og:site_name"]'),v?Math.floor(v.currentTime):'',w].join('\\t')})()
"""

// Which page to save, and whether the page script may read its details (it runs on the tab the browser reports).
struct PageRef: Equatable { var url: String; var title: String }
// The page on screen wins: Dia's Peek preview floats over the tab the browser reports.
// shortcut: any other difference (a browser spelling the same address two ways) also skips the details; fine while pages still save.
func pickPage(shown: PageRef?, script: PageRef?) -> (page: PageRef, details: Bool)? {
    if let s = shown, s.url.hasPrefix("http"), s.url != script?.url { return (s, false) }
    return script.map { ($0, true) }
}

// Which app a capture reads: the one whose window you are in (or Spotify, read with no window), else the one whose window
// is on top of the screen. An app can stay "front" with no window here: a menu bar app after a screenshot, or Obsidian
// with its window on another desktop.
func pickSource<A>(front: A?, inWindow: Bool, top: A?, last: A?) -> A? {
    inWindow ? front : (top ?? last ?? front)
}

@MainActor enum Context {
    static var trusted: Bool { AXIsProcessTrusted() }
    // Asks for Accessibility once (macOS shows its own box); later calls only check.
    static func askAccessibility() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    // Opens System Settings on the Accessibility list, where Capture Pro waits with its switch. macOS lets only you flip it.
    static func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    private static func ax(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }

    // The selected text: asked of the app directly, else copied with ⌘C and your clipboard put back.
    static func selection(of app: NSRunningApplication) -> String {
        guard trusted else { return "" }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        if let f = ax(el, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID(),
           let s = ax(f as! AXUIElement, kAXSelectedTextAttribute) as? String, !s.isEmpty { return s }
        return copyWithCommandC(to: app)
    }

    private static func copyWithCommandC(to app: NSRunningApplication) -> String {
        let pb = NSPasteboard.general
        // Every item and type, so pictures, files and rich text come back exactly as they were.
        let saved: [[(NSPasteboard.PasteboardType, Data)]] = (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
        let before = pb.changeCount
        let src = CGEventSource(stateID: .combinedSessionState)
        let keyC: CGKeyCode = 8
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: keyC, keyDown: down)
            e?.flags = .maskCommand
            e?.postToPid(app.processIdentifier)
        }
        func restore() {
            pb.clearContents()
            if !saved.isEmpty {
                pb.writeObjects(saved.map { pairs in
                    let item = NSPasteboardItem()
                    for (t, d) in pairs { item.setData(d, forType: t) }
                    return item
                })
            }
        }
        let deadline = Date().addingTimeInterval(0.35)
        while pb.changeCount == before && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        guard pb.changeCount != before else {
            // A slow app may still copy after we stopped waiting: put your clipboard back if it does.
            // shortcut: something you copy yourself in those 2 seconds is reverted too; rare, upgrade if it bites.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if pb.changeCount == before + 1 { restore() } }
            return ""
        }
        let text = pb.string(forType: .string) ?? ""
        restore()
        return text
    }

    // Whether the app has a window you are in (unknown without Accessibility: treated as no).
    static func hasFocusedWindow(_ app: NSRunningApplication) -> Bool {
        trusted && ax(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedWindowAttribute) != nil
    }

    // The ordinary app whose window is on top of the screen (Capture Pro's own left out).
    static func topWindowApp() -> NSRunningApplication? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 && (w[kCGWindowAlpha as String] as? Double ?? 1) > 0 {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { continue }
            return app
        }
        return nil
    }

    // The web page holding the keyboard focus in Dia or Arc, whose Peek preview floats over the tab AppleScript reports.
    // The outermost one, so a video player embedded in a page gives the page. Read before the capture window takes the keyboard.
    static func shownPage(of app: NSRunningApplication) -> PageRef? {
        guard ["company.thebrowser.dia", "company.thebrowser.Browser"].contains(app.bundleIdentifier ?? ""),
              trusted, var e = ax(AXUIElementCreateApplication(app.processIdentifier), kAXFocusedUIElementAttribute) else { return nil }
        var found: PageRef?
        for _ in 0..<200 {
            guard CFGetTypeID(e) == AXUIElementGetTypeID() else { break }
            let el = e as! AXUIElement
            if ax(el, kAXRoleAttribute) as? String == "AXWebArea" {
                let v = ax(el, "AXURL")
                if let url = (v as? URL)?.absoluteString ?? (v as? String) { found = PageRef(url: url, title: (ax(el, kAXTitleAttribute) as? String) ?? "") }
            }
            guard let p = ax(el, kAXParentAttribute) else { break }
            e = p
        }
        return found
    }

    static func windowTitle(of app: NSRunningApplication) -> String {
        guard trusted else { return "" }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        guard let w = ax(el, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return "" }
        return (ax(w as! AXUIElement, kAXTitleAttribute) as? String) ?? ""
    }

    // Where the capture came from. Runs after the window is up, so a first-time permission box doesn't delay it.
    static func read(_ app: NSRunningApplication, selection: String, shown: PageRef?) -> Capture {
        let bid = app.bundleIdentifier ?? ""
        var c = Capture(kind: .other, app: app.localizedName ?? "", selection: selection)
        if bid == Browser.safari || Browser.chromeLike[bid] != nil {
            let isSafari = bid == Browser.safari
            let tab = isSafari ? "current tab" : "active tab"
            let titleWord = isSafari ? "name" : "title"
            let script = runScript("tell application id \(asLiteral(bid)) to tell front window to return (URL of \(tab)) & (character id 9) & (\(titleWord) of \(tab))")
                .map { $0.components(separatedBy: "\t") }.map { PageRef(url: $0[0], title: $0.count > 1 ? $0[1] : "") }
            if let picked = pickPage(shown: shown, script: script) {
                let url = picked.page.url, details = picked.details
                if url.hasPrefix("http") {
                    c.kind = .page
                    c.link = url
                    c.title = picked.page.title
                    c.site = URL(string: url)?.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                    let js = isSafari
                        ? "tell application id \(asLiteral(bid)) to do JavaScript \(asLiteral(pageScript)) in current tab of front window"
                        : "tell application id \(asLiteral(bid)) to execute active tab of front window javascript \(asLiteral(pageScript))"
                    // Dia refuses page scripts without a special start-up switch: skip the try.
                    let meta = !details || bid == "company.thebrowser.dia" ? nil : runScript(js)?.components(separatedBy: "\t")
                    if let m = meta, m.count == 5 {
                        if !m[0].isEmpty, !m[0].hasPrefix("http") { c.author = m[0] }
                        c.published = dayOnly(m[1])
                        if !m[2].isEmpty { c.site = m[2] }
                        c.seconds = Int(m[3])
                        c.words = Int(m[4])
                    }
                    if let yt = youtubeVideo(url) {
                        c.kind = .video
                        c.words = nil
                        c.link = yt.link
                        c.site = "YouTube"
                        c.title = c.title.replacingOccurrences(of: "^\\(\\d+\\)\\s*", with: "", options: .regularExpression)
                            .replacingOccurrences(of: " - YouTube$", with: "", options: .regularExpression)
                    } else { c.seconds = nil }
                }
            }
        } else if bid == "com.apple.mail" {
            let s = """
            tell application "Mail"
              set s to selection
              if s is {} then return ""
              set m to item 1 of s
              return (subject of m) & (character id 9) & (sender of m) & (character id 9) & (message id of m) & (character id 9) & ((date received of m) as «class isot» as string)
            end tell
            """
            if let r = runScript(s)?.components(separatedBy: "\t"), r.count == 4 {
                c.kind = .mail
                c.title = r[0]
                c.author = senderName(r[1])
                c.link = "message://%3C" + (r[2].addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "<>"))) ?? r[2]) + "%3E"
                c.published = dayOnly(r[3])
            }
        } else if bid == "com.spotify.client" {
            let s = """
            tell application "Spotify"
              set t to current track
              return (name of t) & (character id 9) & (artist of t) & (character id 9) & (album of t) & (character id 9) & (spotify url of t) & (character id 9) & ((player position as integer) as string)
            end tell
            """
            if let r = runScript(s)?.components(separatedBy: "\t"), r.count == 5, !r[0].isEmpty {
                c.kind = .song
                c.title = r[0]
                c.author = r[1]
                c.site = r[2]  // the album
                c.link = spotifyLink(r[3])
                c.seconds = Int(r[4])
            }
        }
        if c.kind == .other { c.title = windowTitle(of: app) }
        return c
    }
}
