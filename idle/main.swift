import AppKit
import UserNotifications

// MailCalIdle: what MailCal turns into while its window is closed. It keeps the Dock icon,
// the badge and notification clicks, and starts a short-lived copy of itself each minute
// to check for mail. It never loads WebKit. Opening the window turns it back into MailCal.

/// Opens a page out of sight in a separate, short-lived MailCal and returns what it read.
func askWebKit(_ arguments: [String], limit: TimeInterval) -> String? {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: Bundle.main.bundlePath + "/Contents/MacOS/MailCal")
    p.arguments = arguments
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    DispatchQueue.global().asyncAfter(deadline: .now() + limit) { if p.isRunning { p.terminate() } }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
}

func announce(_ id: String, _ title: String, _ body: String, _ subtitle: String?, _ state: Handoff) {
    guard !state.silenced(id) else { return }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    if let subtitle { content.subtitle = subtitle }
    if state.sound { content.sound = .default }
    let sent = DispatchSemaphore(value: 0)
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
        if let error { NSLog("MailCal: couldn't post notification (%@)", error.localizedDescription) }
        sent.signal()
    }
    _ = sent.wait(timeout: .now() + 5)
}

/// One round of checks, run in a process of its own so its memory goes away with it.
/// Prints the new badge total as soon as mail is known, and again after any page check.
func check() {
    guard var state = Handoff.load(), state.background else { return }
    let now = Date()
    let several = state.accounts.count > 1
    let whole = Set(UserDefaults.standard.stringArray(forKey: "wholeInboxFeed") ?? [])
    func report() {
        state.save()
        print(state.badge)
        fflush(stdout)
    }
    let asked = state.accounts.filter {
        let id = $0.id.uuidString
        return $0.google && $0.opened && !state.signedOut.contains(id) && !state.unsupported.contains(id)
            && (state.retries[id]?.due ?? .distantPast) <= now
    }
    var answers: [UUID: (Int, String)] = [:]
    let lock = NSLock(), group = DispatchGroup()
    for a in asked {
        group.enter()
        fetchGmailFeed(a.id, whole: whole.contains(a.id.uuidString)) { status, xml in
            lock.lock(); answers[a.id] = (status, xml); lock.unlock()
            group.leave()
        }
    }
    _ = group.wait(timeout: .now() + 25)
    lock.lock(); let settled = answers; lock.unlock()
    for a in asked {
        var (status, xml) = settled[a.id] ?? (0, "")
        if (300..<400).contains(status) || status == 401 || status == 403 {
            // The saved cookies may merely be out of date. Only WebKit, which can renew
            // them, gets to decide that an account is signed out.
            let answer = askWebKit(["--feed", a.id.uuidString], limit: 40)?.split(separator: "\n", maxSplits: 1)
            status = answer?.first.flatMap { Int($0) } ?? 0
            xml = answer?.count == 2 ? String(answer![1]) : ""
        }
        let fresh = state.feedArrived(a.id.uuidString, status: status, xml: xml, at: now)
        report()  // saved before announcing, so a click that ends this check can't repeat it
        for mail in fresh.prefix(3) {
            announce("\(a.id.uuidString)|0|feed.\(mail.id)", String(mail.from.prefix(200)), String(mail.subject.prefix(500)),
                     several ? a.name : nil, state)
        }
    }
    guard let every = pageCheckInterval(), let key = state.dueBurst(at: now, every: every) else { return }
    state.lastBurst[key] = now
    state.save()
    guard let n = askWebKit(["--count", key], limit: 60).flatMap({ Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) else {
        // Nothing could be read: once, look again in a minute rather than a full wait.
        if state.missed?.contains(key) != true {
            state.missed = (state.missed ?? []).union([key])
            state.lastBurst[key] = now.addingTimeInterval(60 - every)
            state.save()
        }
        return
    }
    state.missed?.remove(key)
    let before = state.counts[key]
    state.counts[key] = max(0, min(n, 99_999))
    report()
    let parts = key.split(separator: "/")
    if let before, n > before, let a = state.accounts.first(where: { $0.id.uuidString == parts[0] }) {
        announce("\(parts[0])|\(parts[1])|burst.\(Int(now.timeIntervalSince1970))",
                 parts[1] == "0" ? "New mail" : "New in \(parts[1] == "2" ? "Messages" : "Messenger")",
                 "\(n) unread", several ? a.name : nil, state)
    }
}

/// Started by macOS each minute when MailCal is set to quit with its window. It steps aside
/// as soon as MailCal itself is running, so the two never use a stored sign-in together.
if CommandLine.arguments.contains("--agent") {
    func inUse() -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "local.mailcal").contains { $0.processIdentifier != getpid() && $0.activationPolicy == .regular }
    }
    guard MemoryMode.saved == .none, !inUse() else { exit(0) }
    let watch = DispatchSource.makeTimerSource(queue: .global())
    watch.schedule(deadline: .now() + 0.5, repeating: 0.5)
    watch.setEventHandler { if inUse() { exit(0) } }
    watch.resume()
    check()
    exit(0)
}

if CommandLine.arguments.contains("--check") {
    check()
    exit(0)
}

final class Idle: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    var checker: Process?
    var timer: Timer?

    func applicationDidFinishLaunching(_ note: Notification) {
        UNUserNotificationCenter.current().delegate = self
        let menu = NSMenu()
        menu.addItem(withTitle: "Open MailCal", action: #selector(open), keyEquivalent: "n").target = self
        menu.addItem(withTitle: "Quit MailCal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let bar = NSMenu(), holder = NSMenuItem()
        holder.submenu = menu
        bar.addItem(holder)
        NSApp.mainMenu = bar
        let state = Handoff.load()
        show(state?.badge ?? 0)
        guard state?.background == true else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 5
        tick()
    }

    func show(_ badge: Int) { NSApp.dockTile.badgeLabel = badge > 0 ? "\(badge)" : nil }

    func tick() {
        guard checker == nil else { return }
        let p = Process(), out = Pipe()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["--check"]
        p.standardOutput = out
        out.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            if let last = String(decoding: data, as: UTF8.self).split(separator: "\n").last, let n = Int(last) {
                DispatchQueue.main.async { self.show(n) }
            }
        }
        p.terminationHandler = { _ in DispatchQueue.main.async { self.checker = nil } }
        if (try? p.run()) != nil { checker = p }
    }

    /// Turns back into the full app. A check in flight is stopped first, so two
    /// programs never use the same stored sign-in for long.
    func wake(_ arguments: [String] = []) {
        checker?.terminate()
        become("MailCal", arguments + ["--resumed"])
    }

    @objc func open() { wake() }

    /// Built when the icon is right-clicked, from what the last check saved.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        Handoff.load().map { unreadMenu($0, target: self, action: #selector(openFromDock(_:))) }
    }
    @objc func openFromDock(_ sender: NSMenuItem) {
        if let nid = sender.representedObject as? String { wake(["--notification", nid]) }
    }

    func applicationWillTerminate(_ note: Notification) { checker?.terminate() }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        wake()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: { $0.scheme?.lowercased() == "mailto" }) { wake(["--open", url.absoluteString]) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let id = response.notification.request.identifier
        completionHandler()
        DispatchQueue.main.async { self.wake(["--notification", id]) }
    }
}

let app = NSApplication.shared
let idle = Idle()
app.delegate = idle
app.setActivationPolicy(.regular)
app.run()
