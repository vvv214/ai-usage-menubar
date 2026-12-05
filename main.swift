// AI Usage menu-bar item: Claude Code, Codex, Antigravity 5h / weekly usage.
// Reads only credentials the tools already store locally and calls the same
// endpoints / commands the tools themselves use.
import AppKit

// MARK: - Model

struct Window { let label: String; let used: Double; let reset: Date? }

struct ToolUsage {
    let name: String
    let letter: String
    var session: [Window] = []   // 5h windows (bar shows max)
    var weekly: [Window] = []    // weekly windows (bar shows max)
    var extra: [String] = []     // extra dropdown lines
    var error: String?
    var stale: String?           // last fetch failed; showing older data
    var updated = Date()
    var sessionMax: Double? { session.map(\.used).max() }
    var weeklyMax: Double? { weekly.map(\.used).max() }
}

// MARK: - Helpers

let home = FileManager.default.homeDirectoryForCurrentUser.path
let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
let isoPlain = ISO8601DateFormatter()
func parseDate(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) ?? isoPlain.date(from: $0) } }

func run(_ path: String, _ args: [String], cwd: String? = nil, timeout: TimeInterval = 30) -> String? {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
    let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    // Reading blocks until the process exits, so the timeout must kill it from another thread.
    var timedOut = false
    let killer = DispatchWorkItem { if p.isRunning { timedOut = true; p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit(); killer.cancel()
    return timedOut ? nil : String(data: data, encoding: .utf8)
}

func getJSON(_ url: String, headers: [String: String]) async throws -> [String: Any] {
    var req = URLRequest(url: URL(string: url)!, timeoutInterval: 20)
    headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
    let (data, resp) = try await URLSession.shared.data(for: req)
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    guard code == 200 else {
        let retry = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
        throw NSError(domain: "HTTP \(code)", code: code, userInfo: retry.map { ["retryAfter": $0] } ?? [:])
    }
    return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
}

func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue }

// MARK: - Providers

/// First executable named `name` in the usual install locations (launchd agents get a minimal PATH).
func findTool(_ name: String) -> String? {
    let dirs = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.gemini/bin", "\(home)/.npm-global/bin"]
        + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        // npm installs under nvm (newest Node first)
        + ((try? FileManager.default.contentsOfDirectory(atPath: "\(home)/.nvm/versions/node")) ?? [])
            .sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(home)/.nvm/versions/node/\($0)/bin" }
    return dirs.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
}

let claudeBin = findTool("claude")
// Claude Code's version, for the User-Agent of the usage request.
let claudeVersion = claudeBin.flatMap { run($0, ["--version"], timeout: 10) }?
    .split(separator: " ").first.map(String.init) ?? "2.1.150"

let claudeService = "Claude Code-credentials"

/// The whole Claude Code credential JSON from the Keychain.
func claudeCredentials() -> [String: Any]? {
    guard let raw = run("/usr/bin/security", ["find-generic-password", "-s", claudeService, "-w"]) else { return nil }
    return (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any]
}

/// Claude Code's OAuth access token, plus its expiry.
func claudeToken() -> (token: String, expires: Date)? {
    guard let o = claudeCredentials()?["claudeAiOauth"] as? [String: Any], let token = o["accessToken"] as? String
    else { return nil }
    return (token, Date(timeIntervalSince1970: (num(o["expiresAt"]) ?? 0) / 1000))
}

/// Let Claude Code renew its own expired login. The desktop app keeps a separate login, so nothing
/// else renews this one. Claude Code only renews when it makes an API call, so this sends one tiny
/// Haiku prompt (a few tokens, about once per 8-hour token lifetime). Claude Code writes the Keychain itself.
func refreshClaudeLogin() async -> Bool {
    let before = claudeToken()?.token
    guard let claudeBin else { return false }
    _ = run(claudeBin, ["-p", "Reply with OK", "--model", "haiku", "--no-session-persistence"], cwd: home, timeout: 90)
    guard let after = claudeToken(), after.token != before, after.expires > Date() else {
        FileHandle.standardError.write(Data("claude renewal: token not renewed\n".utf8)); return false
    }
    return true
}

/// After an HTTP 429 from Anthropic, leave Claude alone until the server's Retry-After has passed.
var claudeBackoffUntil = Date.distantPast
/// The usage endpoint's rate limit is shared with Claude Code itself, so ask at most every 5 minutes.
var lastClaude: (at: Date, usage: ToolUsage)?

func fetchClaude() async -> ToolUsage {
    if let last = lastClaude, Date().timeIntervalSince(last.at) < 300 { return last.usage }
    let u = await fetchClaudeNow()
    if u.error == nil { lastClaude = (Date(), u) }
    return u
}

func fetchClaudeNow() async -> ToolUsage {
    var u = ToolUsage(name: "Claude Code", letter: "C")
    if Date() < claudeBackoffUntil { u.error = "rate limited, retry at \(fmt.string(from: claudeBackoffUntil))"; return u }
    func backoff(_ seconds: Double = 15 * 60) { claudeBackoffUntil = Date().addingTimeInterval(seconds) }
    var cred = claudeToken()
    if let c = cred, c.expires < Date().addingTimeInterval(300) {
        guard await refreshClaudeLogin() else { backoff(); u.error = "login renewal failed"; return u }
        cred = claudeToken()
    }
    guard var token = cred?.token else { u.error = "no Claude Code login in Keychain"; return u }
    func get() async throws -> [String: Any] {
        try await getJSON("https://api.anthropic.com/api/oauth/usage",
                          headers: ["Authorization": "Bearer \(token)", "anthropic-beta": "oauth-2025-04-20",
                                    // Generic clients get HTTP 429 quickly; identify as Claude Code like its own /usage call.
                                    "User-Agent": "claude-code/\(claudeVersion)"])
    }
    do {
        let j: [String: Any]
        do { j = try await get() } catch let e as NSError where e.code == 401 {
            _ = await refreshClaudeLogin(); token = claudeToken()?.token ?? token; j = try await get()
        } catch let e as NSError where e.code == 429 {
            backoff(((e.userInfo["retryAfter"] as? Double) ?? 15 * 60) + 30); throw e
        }
        for l in j["limits"] as? [[String: Any]] ?? [] {
            let scope = ((l["scope"] as? [String: Any])?["model"] as? [String: Any])?["display_name"] as? String
            let w = Window(label: scope ?? (l["kind"] as? String ?? ""), used: num(l["percent"]) ?? 0,
                           reset: parseDate(l["resets_at"] as? String))
            switch l["group"] as? String {
            case "session": u.session.append(w)
            case "weekly": u.weekly.append(w)
            default: u.extra.append("\(w.label): \(Int(w.used))%")
            }
        }
        // Fallback to the older top-level fields if `limits` is absent.
        if u.session.isEmpty, let f = j["five_hour"] as? [String: Any], let p = num(f["utilization"]) {
            u.session.append(Window(label: "session", used: p, reset: parseDate(f["resets_at"] as? String)))
        }
        if u.weekly.isEmpty, let f = j["seven_day"] as? [String: Any], let p = num(f["utilization"]) {
            u.weekly.append(Window(label: "all models", used: p, reset: parseDate(f["resets_at"] as? String)))
        }
        if let s = j["spend"] as? [String: Any], let used = s["used"] as? [String: Any],
           let amt = num(used["amount_minor"]), let exp = num(used["exponent"]) {
            u.extra.append(String(format: "Extra usage spend: $%.2f%@", amt / pow(10, exp),
                                  (s["enabled"] as? Bool ?? false) ? "" : " (off)"))
        }
    } catch { u.error = (error as NSError).code == 401 ? "login expired: run claude once" : (error as NSError).domain }
    return u
}

func fetchCodex() async -> ToolUsage {
    var u = ToolUsage(name: "Codex", letter: "X")
    guard let data = FileManager.default.contents(atPath: "\(home)/.codex/auth.json"),
          let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let t = j["tokens"] as? [String: Any], let token = t["access_token"] as? String
    else { u.error = "no Codex ChatGPT login"; return u }
    var h = ["Authorization": "Bearer \(token)", "User-Agent": "codex_cli_rs"]
    if let acct = t["account_id"] as? String { h["ChatGPT-Account-Id"] = acct }
    do {
        let r = try await getJSON("https://chatgpt.com/backend-api/wham/usage", headers: h)
        func win(_ v: Any?, _ label: String) -> Window? {
            guard let w = v as? [String: Any], let p = num(w["used_percent"]) else { return nil }
            return Window(label: label, used: p, reset: num(w["reset_at"]).map { Date(timeIntervalSince1970: $0) })
        }
        let rl = r["rate_limit"] as? [String: Any] ?? [:]
        if let w = win(rl["primary_window"], "all models") { u.session.append(w) }
        if let w = win(rl["secondary_window"], "all models") { u.weekly.append(w) }
        for extra in r["additional_rate_limits"] as? [[String: Any]] ?? [] {
            let name = extra["limit_name"] as? String ?? "extra"
            let erl = extra["rate_limit"] as? [String: Any] ?? [:]
            if let w = win(erl["primary_window"], name) { u.session.append(w) }
            if let w = win(erl["secondary_window"], name) { u.weekly.append(w) }
        }
        if let plan = r["plan_type"] as? String { u.extra.append("Plan: \(plan)") }
        if let c = r["credits"] as? [String: Any] {
            let bal = (c["balance"] as? String) ?? num(c["balance"]).map { String(format: "%.0f", $0) } ?? "n/a"
            u.extra.append("Credits: \((c["has_credits"] as? Bool ?? false) ? "yes" : "no"), balance \(bal)")
        }
    } catch { u.error = (error as NSError).code == 401 ? "token expired: run codex once" : (error as NSError).domain }
    return u
}

/// True if Google's sign-in server answers at all (any HTTP status counts).
func googleReachable() async -> Bool {
    var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/")!)
    req.timeoutInterval = 5
    return (try? await URLSession.shared.data(for: req)) != nil
}

/// Each `agy` run is a full CLI start, so ask at most every 10 minutes.
var lastAntigravity: (at: Date, usage: ToolUsage)?

func fetchAntigravity() async -> ToolUsage {
    if let last = lastAntigravity, Date().timeIntervalSince(last.at) < 600 { return last.usage }
    let u = await fetchAntigravityNow()
    if u.error == nil { lastAntigravity = (Date(), u) }
    return u
}

func fetchAntigravityNow() async -> ToolUsage {
    var u = ToolUsage(name: "Antigravity", letter: "A")
    guard let agy = findTool("agy") else { u.error = "agy (Antigravity CLI) not found"; return u }
    // Offline, agy cannot renew its login and falls back to opening a Google sign-in page in the browser.
    guard await googleReachable() else { u.error = "offline"; return u }
    guard let out = run(agy, ["-p", "/usage", "--output-format", "json"], cwd: home, timeout: 45),
          let j = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
          let groups = ((j["command"] as? [String: Any])?["data"] as? [String: Any])?["groups"] as? [[String: Any]]
    else { u.error = "agy -p /usage failed"; return u }
    for g in groups {
        let gname = (g["name"] as? String ?? "").replacingOccurrences(of: " models", with: "").replacingOccurrences(of: " Models", with: "")
        for b in g["buckets"] as? [[String: Any]] ?? [] {
            let w = Window(label: gname, used: (1 - (num(b["remaining_fraction"]) ?? 1)) * 100,
                           reset: parseDate(b["reset_time"] as? String))
            let is5h = b["window"] as? String == "5h"
            if gname == "Gemini" {   // the menu bar shows only the Gemini group
                is5h ? u.session.append(w) : u.weekly.append(w)
            } else {                 // other groups (Claude and GPT) appear in the dropdown only
                u.extra.append(String(format: "%@ %@ %.0f%%  %@", gname, is5h ? "5h" : "weekly", w.used,
                                      w.reset.map { "resets \(fmt.string(from: $0))" } ?? ""))
            }
        }
    }
    return u
}

// MARK: - Menu-bar image
// Per tool: a small rounded badge with the letter knocked out, then 5h % over weekly %.

func usageColor(_ p: Double?) -> NSColor {
    guard let p else { return .secondaryLabelColor }
    return p >= 90 ? .systemRed : p >= 70 ? .systemOrange : .labelColor
}

func roundedFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let f = NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
}

func renderBar(_ tools: [ToolUsage]) -> NSImage {
    let list = tools.isEmpty ? ["C", "X", "A"].map { ToolUsage(name: "", letter: $0) } : tools
    let numFont = roundedFont(9, .semibold), badgeFont = roundedFont(7.5, .heavy)
    let badge: CGFloat = 10, pad: CGFloat = 2, gap: CGFloat = 4, h: CGFloat = 22
    func txt(_ v: Double?) -> String { v.map { String(Int($0.rounded())) } ?? "–" }
    func attr(_ s: String, _ c: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: numFont, .foregroundColor: c, .kern: s.count > 2 ? -0.5 : 0])
    }
    // Each column is as wide as its widest number, so the item stays narrow.
    let cols = list.map { t -> (ToolUsage, NSAttributedString, NSAttributedString) in
        let dim = t.error != nil || t.stale != nil   // grey when the numbers are not current
        return (t, attr(txt(t.sessionMax), dim ? .tertiaryLabelColor : usageColor(t.sessionMax)),
                attr(txt(t.weeklyMax), dim ? .tertiaryLabelColor : usageColor(t.weeklyMax)))
    }
    let colW = cols.map { ceil(max($0.1.size().width, $0.2.size().width, 6)) }
    let width = colW.reduce(0, +) + CGFloat(list.count) * (badge + pad) + CGFloat(list.count - 1) * gap
    return NSImage(size: NSSize(width: width, height: h), flipped: false) { _ in
        var x: CGFloat = 0
        for (i, (t, top, bottom)) in cols.enumerated() {
            // Badge: filled rounded square, letter cut out.
            let r = NSRect(x: x, y: (h - badge) / 2, width: badge, height: badge)
            NSColor.labelColor.withAlphaComponent(t.error == nil ? 0.85 : 0.35).setFill()
            NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5).fill()
            let ls = NSAttributedString(string: t.letter, attributes: [.font: badgeFont, .foregroundColor: NSColor.black])
            let sz = ls.size()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            ls.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2 + 0.3))
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            x += badge + pad
            // Numbers, right-aligned in the column: 5h on top, weekly below.
            top.draw(at: NSPoint(x: x + colW[i] - top.size().width, y: 10.5))
            bottom.draw(at: NSPoint(x: x + colW[i] - bottom.size().width, y: 0.5))
            x += colW[i] + gap
        }
        return true
    }
}

// MARK: - Cache (read by the VS Code status-bar extension)

let cachePath = "\(home)/Library/Caches/ai-usage-menubar/usage.json"

/// The numbers saved by the previous run, so a restart shows them (grey if the first fetch fails).
func readCache() -> [ToolUsage] {
    guard let data = FileManager.default.contents(atPath: cachePath),
          let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let arr = j["tools"] as? [[String: Any]] else { return [] }
    let updated = parseDate(j["updated"] as? String) ?? Date()
    return arr.compactMap { d in
        guard let name = d["name"] as? String, let letter = d["letter"] as? String, d["error"] == nil else { return nil }
        var t = ToolUsage(name: name, letter: letter)
        for w in d["windows"] as? [[String: Any]] ?? [] {
            let win = Window(label: w["label"] as? String ?? "", used: num(w["used"]) ?? 0, reset: parseDate(w["reset"] as? String))
            (w["kind"] as? String == "5h") ? t.session.append(win) : t.weekly.append(win)
        }
        t.extra = d["extra"] as? [String] ?? []
        t.updated = updated
        return t.session.isEmpty && t.weekly.isEmpty ? nil : t
    }
}
func writeCache(_ tools: [ToolUsage]) {
    let arr: [[String: Any]] = tools.map { t in
        var d: [String: Any] = ["name": t.name, "letter": t.letter]
        if let v = t.sessionMax { d["session"] = v }
        if let v = t.weeklyMax { d["weekly"] = v }
        if let e = t.error { d["error"] = e }
        if let e = t.stale { d["stale"] = e }
        func w(_ kind: String, _ w: Window) -> [String: Any] {
            var o: [String: Any] = ["kind": kind, "label": w.label, "used": w.used]
            if let r = w.reset { o["reset"] = isoPlain.string(from: r) }
            return o
        }
        d["windows"] = t.session.map { w("5h", $0) } + t.weekly.map { w("Weekly", $0) }
        d["extra"] = t.extra
        return d
    }
    let obj: [String: Any] = ["updated": isoPlain.string(from: Date()), "tools": arr]
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) else { return }
    try? FileManager.default.createDirectory(atPath: (cachePath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? data.write(to: URL(fileURLWithPath: cachePath), options: .atomic)
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    var tools: [ToolUsage] = []
    var lastUpdate: Date?
    let interval: TimeInterval = 120   // the Claude usage endpoint rate-limits frequent polling

    func applicationDidFinishLaunching(_ n: Notification) {
        item.menu = NSMenu(); item.menu?.delegate = self
        tools = readCache()
        draw(); refresh()
        Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            // Give Wi-Fi time to reconnect after wake.
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self?.refresh() }
        }
        DistributedNotificationCenter.default().addObserver(forName: showNote, object: nil, queue: .main) { [weak self] _ in self?.popUpAtMouse() }
    }

    // Same dropdown, shown at the mouse (used by the VS Code status-bar item); closes on click elsewhere.
    func popUpAtMouse() {
        let prev = NSWorkspace.shared.frontmostApplication
        let menu = NSMenu(); menuNeedsUpdate(menu)
        NSApp.activate(ignoringOtherApps: true)
        // Open upward/leftward when the mouse is near the bottom/right edge (e.g. VS Code's status bar).
        var at = NSEvent.mouseLocation
        if let vf = NSScreen.screens.first(where: { NSMouseInRect(at, $0.frame, false) })?.visibleFrame {
            if at.y - menu.size.height < vf.minY { at.y += menu.size.height }
            at.x = min(at.x, vf.maxX - menu.size.width)
        }
        menu.popUp(positioning: nil, at: at, in: nil)
        if let prev, prev != NSRunningApplication.current { prev.activate() }
    }

    @objc func refresh() {
        Task {
            async let c = fetchClaude(); async let x = fetchCodex(); async let a = fetchAntigravity()
            let r = await [c, x, a]
            await MainActor.run {
                // If a fetch fails (e.g. HTTP 429), keep that tool's last good numbers.
                let old = Dictionary(self.tools.map { ($0.letter, $0) }, uniquingKeysWith: { a, _ in a })
                self.tools = r.map { new in
                    guard let e = new.error, var keep = old[new.letter], keep.error == nil else { return new }
                    keep.stale = e; return keep
                }
                writeCache(self.tools); self.lastUpdate = Date(); self.draw()
            }
        }
    }

    func draw() {
        item.button?.image = renderBar(tools)
        item.button?.toolTip = "AI usage: top = 5h, bottom = weekly (C Claude, X Codex, A Antigravity)"
    }

    // Dropdown is rebuilt each time it opens.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false   // draw info rows in normal (not disabled grey) text
        for (s, header) in detailLines(tools) {
            if s.isEmpty { menu.addItem(.separator()); continue }
            let mi = NSMenuItem(title: s, action: nil, keyEquivalent: ""); mi.indentationLevel = header ? 0 : 1
            let f = header ? NSFont.boldSystemFont(ofSize: 13) : NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            mi.attributedTitle = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: NSColor.labelColor]); menu.addItem(mi)
        }
        if let d = lastUpdate { menu.addItem(NSMenuItem(title: "Updated \(fmt.string(from: d))", action: nil, keyEquivalent: "")) }
        let r = NSMenuItem(title: "Refresh now", action: #selector(refresh), keyEquivalent: "r")
        r.target = self; menu.addItem(r)
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }
}

let fmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "EEE HH:mm"; return f }()

/// Dropdown text as (line, isHeader); "" marks a separator.
func detailLines(_ tools: [ToolUsage]) -> [(String, Bool)] {
    let rel = RelativeDateTimeFormatter(); rel.unitsStyle = .abbreviated
    var out: [(String, Bool)] = []
    func w(_ kind: String, _ w: Window) {
        let r = w.reset.map { "resets \(fmt.string(from: $0)) (\(rel.localizedString(for: $0, relativeTo: Date())))" } ?? ""
        out.append((String(format: "%@ %3.0f%%  %@  %@", kind, w.used, w.label, r), false))
    }
    for t in tools {
        out.append((t.name, true))
        if let e = t.error { out.append(("⚠︎ \(e)", false)) }
        if let e = t.stale { out.append(("⚠︎ showing data from \(fmt.string(from: t.updated)) (\(e))", false)) }
        t.session.forEach { w("5h    ", $0) }
        t.weekly.forEach { w("Weekly", $0) }
        t.extra.forEach { out.append(($0, false)) }
        out.append(("", false))
    }
    return out
}

let showNote = Notification.Name("local.ai-usage-menubar.show")
// Claude Code finds its Keychain login via $USER; make sure child processes have it under launchd.
setenv("USER", NSUserName(), 0); setenv("LOGNAME", NSUserName(), 0)
if CommandLine.arguments.contains("--show") {   // ask the running app to pop up its dropdown at the mouse
    DistributedNotificationCenter.default().postNotificationName(showNote, object: nil, userInfo: nil, deliverImmediately: true)
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--preview"), i + 1 < CommandLine.arguments.count {
    let sample = [("C", 4.0, 100.0), ("X", 0.0, 68.0), ("A", 75.0, 2.0)].map { l, a, b -> ToolUsage in
        var t = ToolUsage(name: "", letter: l); t.session = [Window(label: "", used: a, reset: nil)]
        t.weekly = [Window(label: "", used: b, reset: nil)]; return t }
    let img = renderBar(sample), scale: CGFloat = 4
    let out = NSImage(size: NSSize(width: (img.size.width + 16) * scale, height: img.size.height * 2 * scale), flipped: false) { _ in
        for (k, dark) in [(0, true), (1, false)] {
            let y = CGFloat(k) * img.size.height * scale
            (dark ? NSColor(white: 0.15, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(x: 0, y: y, width: (img.size.width + 16) * scale, height: img.size.height * scale).fill()
            NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                renderBar(sample).draw(in: NSRect(x: 8 * scale, y: y, width: img.size.width * scale, height: img.size.height * scale))
            }
        }
        return true
    }
    let rep = NSBitmapImageRep(data: out.tiffRepresentation!)!
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    print("width \(img.size.width) pt"); exit(0)
}

if CommandLine.arguments.contains("--renew-claude") {   // renew Claude Code's login now (for checking)
    let sem = DispatchSemaphore(value: 0)
    Task { print(await refreshClaudeLogin() ? "renewed" : "renewal failed"); sem.signal() }
    sem.wait(); exit(0)
}

if CommandLine.arguments.contains("--dump") {   // print the dropdown text and exit (for checking)
    let sem = DispatchSemaphore(value: 0)
    Task {
        async let c = fetchClaude(); async let x = fetchCodex(); async let a = fetchAntigravity()
        for (s, h) in detailLines(await [c, x, a]) { print(h ? "\n" + s : "  " + s) }
        sem.signal()
    }
    sem.wait(); exit(0)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
