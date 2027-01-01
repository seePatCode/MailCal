// Every badge against the page it stands for. Linked with production code in a separate
// process, with synthetic pages. No sign-in, account loads or network.
// Beside a copy of the app's Info.plist, a program counts as MailCal itself and would overwrite
// your real profiles and settings. Never remove this.
if let owner = Bundle.main.bundleIdentifier { print("FAIL these tests would use the settings of", owner); exit(1) }
let app = NSApplication.shared
UnreadList.file = FileManager.default.temporaryDirectory.appendingPathComponent("mailcal-badges-\(getpid()).json")
func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
func expect(_ ok: Bool, _ reason: String) { if !ok { print("FAIL", reason); exit(1) } }

// Each count must come from the place the page itself keeps it. Titles are only hints.
let badges = AppDelegate()
badges.window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
badges.store = { _ in .nonPersistent() }
badges.memory = .low
badges.profiles = [Profile(id: UUID(), name: "g", messages: true, messenger: true), Profile(id: UUID(), name: "h", provider: .hostinger)]
badges.service = .calendar
func badgePage(_ i: Int, _ s: Service, _ html: String, host: String? = nil) -> Tab {
    let p = badges.profiles[i], view = badges.tab(p, s)
    view.stopLoading()
    view.loadHTMLString(html, baseURL: URL(string: "https://" + (host ?? p.kind.host(s)) + "/"))
    let limit = Date().addingTimeInterval(8)
    repeat { spin(0.1) } while Date() < limit && (view.isLoading || view.url?.host != (host ?? p.kind.host(s)))
    return view
}
var wrong: [String] = []  // every mismatch is listed, not just the first
func badge(_ got: Int?, _ want: Int?, _ what: String) {
    if got != want { wrong.append("\(what): \(got.map(String.init) ?? "none"), not \(want.map(String.init) ?? "none")") }
}
let chatRow = "<div role=row>chat</div>"
let messengerKey = badges.key(badges.profiles[0], .messenger)
let messengerTab = badgePage(0, .messenger, "<title>(1) Messenger</title><a role=link href='/t/' aria-label='Chats · 2 unread'></a>" + chatRow)
spin(3.5)
badge(badges.textCounts[messengerKey], 2, "Messenger's own count over its title")
messengerTab.evaluateJavaScript("document.title = '(1) Messenger'; document.querySelector('a').setAttribute('aria-label', 'Chats')")
spin(3.5)
badge(badges.textCounts[messengerKey], 0, "Messenger read")
let hostinger = badges.profiles[1].id
let hostingerTab = badgePage(1, .mail, "<title>(3) Inbox - a@b.c</title><div data-qa=inbox-unread-count><p>3</p></div>")
spin(2.5)
badge(badges.unreadCounts[hostinger], 3, "Hostinger inbox")
for title in ["(5) Spam - a@b.c", "Sent - a@b.c", "Lunch on Friday?", "(9) reasons to smile"] {
    hostingerTab.evaluateJavaScript("document.title = '\(title)'")
    spin(0.4)
    badge(badges.unreadCounts[hostinger], 3, "Hostinger at \"\(title)\"")
}
hostingerTab.evaluateJavaScript("document.querySelector('p').textContent = '0'")
spin(2.5)
badge(badges.unreadCounts[hostinger], 0, "Hostinger read")
badges.unreadCounts[hostinger] = 3
_ = badgePage(1, .mail, "<title>Sign in</title>", host: "auth.hostinger.com")
badges.textCounts[messengerKey] = 2
_ = badgePage(0, .messenger, "<title>Messenger</title><form><input name=email><input type=password name=pass></form>")
spin(4)
badge(badges.unreadCounts[hostinger], 0, "Hostinger signed out")
badge(badges.textCounts[messengerKey], 0, "Messenger signed out")
// A title seen during a hidden check must not reach the badge before the check ends.
let gmailID = badges.profiles[0].id, gmailKey = badges.key(badges.profiles[0], .mail)
badges.unreadCounts[gmailID] = 4
badges.bursting.insert(gmailKey)
let gmailTab = badgePage(0, .mail, "<title>Inbox - a@b.c - Gmail</title>")
spin(0.5)
badge(badges.unreadCounts[gmailID], 4, "Gmail half loaded")
badges.bursting.remove(gmailKey)
gmailTab.stopLoading()

// Gmail open but behind: the feed moves the badge once it has agreed with the page, and a
// page that only repeats its old number cannot move it back.
badges.setCount(1, for: gmailTab)
badges.compareFeed(gmailID, 1, with: gmailTab)
badges.compareFeed(gmailID, 0, with: gmailTab)
badge(badges.unreadCounts[gmailID], 0, "read elsewhere with Gmail open")
badges.setCount(1, for: gmailTab)
badge(badges.unreadCounts[gmailID], 0, "Gmail repeating its old number")
badges.setCount(2, for: gmailTab)
badge(badges.unreadCounts[gmailID], 2, "new mail seen by the page")
badges.compareFeed(gmailID, 0, with: gmailTab)
badge(badges.unreadCounts[gmailID], 2, "an unmoved feed")
badges.feedBeside[gmailID] = nil  // as when the inbox is opened again, showing an old number
badges.compareFeed(gmailID, 1, with: gmailTab)
badge(badges.unreadCounts[gmailID], 1, "Gmail opened already out of date")
badges.unreadCounts[gmailID] = 2
UserDefaults.standard.removeObject(forKey: "trustedFeeds")
badges.feedBeside[gmailID] = nil
for total in [40, 41] { badges.compareFeed(gmailID, total, with: gmailTab) }
badge(badges.unreadCounts[gmailID], 2, "a feed that never agreed with the page")

// A page known to be behind its badge is loaded again, when that loses nothing.
var reloaded: [Service] = []
badges.reloadPage = { reloaded.append($0.service) }
func behind(_ html: String, _ address: String = "https://mail.google.com/mail/u/0/#inbox") -> Tab {
    if let old = badges.tabs[gmailKey] { badges.close(old, key: gmailKey) }
    let view = badges.tab(badges.profiles[0], .mail)
    view.stopLoading()
    view.loadHTMLString(html, baseURL: URL(string: address))
    let limit = Date().addingTimeInterval(8)
    repeat { spin(0.1) } while Date() < limit && (view.isLoading || view.url?.fragment != URL(string: address)!.fragment)
    badges.feedBeside[gmailID] = nil
    badges.setCount(1, for: view)
    badges.compareFeed(gmailID, 1, with: view)  // the feed agrees once, so it is believed
    return view
}
func reloads(_ view: Tab, feed: Int) -> Int {
    reloaded = []
    badges.compareFeed(gmailID, feed, with: view)
    badges.refreshIfStale(view)
    spin(0.5)
    return reloaded.count
}
badge(reloads(behind("<p>inbox"), feed: 2), 1, "Gmail behind its badge")
badge(reloads(behind("<p>inbox"), feed: 0), 0, "Gmail read elsewhere needs no reload")
badge(reloads(behind("<div contenteditable=true>unsent</div>"), feed: 2), 0, "Gmail with a draft")
badge(reloads(behind("<input type=text><script>document.querySelector('input').value='a@b.c'</script>"), feed: 2), 0, "Gmail with a typed address")
badge(reloads(behind("<p>a message", "https://mail.google.com/mail/u/0/#inbox/FMfcgzQbfVkqLmNpRsTvWxYz"), feed: 2), 0, "Gmail while a message is being read")
let late = behind("<p>inbox")
reloaded = []
badges.compareFeed(gmailID, 2, with: late)
badges.setCount(2, for: late)  // the page catches up by itself
badges.refreshIfStale(late)
spin(0.5)
badge(reloaded.count, 0, "Gmail that caught up")
// Sleep cuts every page's connection, whether or not its count has moved.
let asleep = behind("<p>inbox")
reloaded = []
badges.afterWake()
spin(0.5)
badge(reloaded.filter { $0 == .mail && !asleep.stale }.count, 1, "Gmail after the Mac slept")
for t in badges.tabs.values { t.stale = false }
badges.reloadPage = { $0.reload() }

// The last picture of a view must not stand in front of mail that arrived after it was taken.
badges.unreadCounts[gmailID] = 1
badges.framedCounts[gmailKey] = 1
expect(!badges.outdated(gmailKey), "an up to date picture was refused")
badges.unreadCounts[gmailID] = 2
expect(badges.outdated(gmailKey), "a picture from before the new mail was kept")
badges.textCounts[messengerKey] = 1
badges.framedCounts[messengerKey] = nil
expect(badges.outdated(messengerKey), "a chat picture of unknown age hid a new message")
badges.framedCounts[gmailKey] = nil

// Category tabs decide which feed counts the same mail as the page.
let savedFeeds = UserDefaults.standard.stringArray(forKey: "wholeInboxFeed")
for (html, whole) in [("<table><tr class=zA><td>m</table>", true), ("<div role=tab aria-label='Primary, 3 new'></div>", false), ("<p>loading", false)] {
    let view = badgePage(0, .mail, html)
    badges.askCount(view)
    spin(0.4)
    if badges.wholeInboxFeed.contains(gmailID.uuidString) != whole { wrong.append("feed for \(html)") }
}
UserDefaults.standard.set(savedFeeds, forKey: "wholeInboxFeed")

// A hidden check that reads nothing is tried again in a minute, but only once.
for (attempt, soon) in [(1, true), (2, false)] {
    badges.close(badges.tabs[messengerKey]!, key: messengerKey)
    let silent = badgePage(0, .messenger, "<title>Messenger</title>")
    badges.bursting = [messengerKey]
    badges.textCounts[messengerKey] = 2
    badges.endBurst(silent, key: messengerKey)
    let wait = Date().timeIntervalSince(badges.lastBurst[messengerKey]!)
    if (wait > 200) != soon { wrong.append("attempt \(attempt) after an unread check waits wrongly") }
    badge(badges.textCounts[messengerKey], 2, "a check that read nothing")
    _ = badgePage(0, .messenger, "<title>Messenger</title>")
}

// Every place a number is shown must agree, for hidden profiles and switched-off chats too.
badges.profiles.append(Profile(id: UUID(), name: "quiet", hideUnread: true))
badges.unreadCounts = [gmailID: 3, hostinger: 1_200, badges.profiles[2].id: 7_966]
badges.textCounts = [messengerKey: 2, badges.key(badges.profiles[0], .messages): 4, badges.key(badges.profiles[1], .messenger): 50]
badges.rebuildSidebar()
badges.refreshUnread()
let drawn = badges.rail.subviews.compactMap { ($0 as? NSTextField)?.toolTip }.filter { $0.hasSuffix(" unread") }
    .compactMap { Int($0.dropLast(7)) }
badge(drawn.reduce(0, +), 1_209, "sidebar")
badge(Int(app.dockTile.badgeLabel ?? "0"), 1_209, "Dock")
badge(badges.handoff().badge, 1_209, "window closed")

// With checking off nothing would correct a count, so none is kept without its page.
badges.backgroundCheck = false
badges.close(badges.tabs[messengerKey]!, key: messengerKey)
badge(badges.textCounts[messengerKey], nil, "a closed chat with checking off")
badges.backgroundCheck = true
for (k, t) in badges.tabs { badges.close(t, key: k) }
expect(wrong.isEmpty, "badge mismatches:\n  " + wrong.joined(separator: "\n  "))
print("PASS badges")

// Notifications can be turned off for each view by itself, whichever way the news arrives:
// from an open page, the unread feed or a hidden check, and with the window closed too.
let alerts = AppDelegate()
alerts.window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
alerts.store = { _ in .nonPersistent() }
alerts.memory = .low
alerts.profiles = [Profile(id: UUID(), name: "loud", messenger: true), Profile(id: UUID(), name: "muted", messenger: true, muted: [0])]
alerts.service = .calendar
var heard: [String] = []
alerts.posted = { heard.append($0) }
func news(_ i: Int, _ s: Service, _ how: String) -> Bool {
    let p = alerts.profiles[i], k = alerts.key(p, s)
    heard = []
    if how == "feed" {
        for ids in [["a"], ["a", "b"]] {
            alerts.feedArrived(p.id, status: 200, xml: "<fullcount>\(ids.count)</fullcount>" + ids.map { "<entry><id>\($0)</id></entry>" }.joined())
        }
        alerts.feedSeen[p.id] = nil
    } else {
        let view = alerts.tab(p, s)
        view.stopLoading()
        view.loadHTMLString("<p>page", baseURL: alerts.profiles[i].kind.home(s))
        let limit = Date().addingTimeInterval(8)
        repeat { spin(0.1) } while Date() < limit && (view.isLoading || view.url?.host != p.kind.host(s))
        if how == "page" {
            view.evaluateJavaScript("new Notification('hello'); 0")
            spin(0.5)
            alerts.close(view, key: k)
        } else {
            if s == .mail { alerts.unreadCounts[p.id] = 1 } else { alerts.textCounts[k] = 1 }
            alerts.bursting = [k]
            alerts.burstSeen[k] = 2
            alerts.endBurst(view, key: k)
        }
    }
    return heard.contains { $0.hasPrefix("\(p.id.uuidString)|\(s.rawValue)|") }
}
let routes: [(Service, String)] = [(.mail, "page"), (.mail, "feed"), (.mail, "check"), (.calendar, "page"), (.messenger, "page"), (.messenger, "check")]
func mismatched(_ i: Int, silent: Set<Int>) -> [String] {
    routes.filter { news(i, $0.0, $0.1) == silent.contains($0.0.rawValue) }.map { "\(alerts.profiles[i].name) \($0.0.label) by \($0.1)" }
}
var misheard = mismatched(0, silent: []) + mismatched(1, silent: [0])
badge(alerts.unreadCounts[alerts.profiles[1].id], 2, "a muted inbox is still counted")
expect(misheard.isEmpty && wrong.isEmpty, "notifications that ignored their setting:\n  " + (misheard + wrong).joined(separator: "\n  "))
// The switches themselves: the menu bar lists every view, and a right-click has the same ones.
alerts.rebuildSidebar()
alerts.refreshProfileUI()
func switches() -> [NSMenuItem] { alerts.profilesMenu.items.first { $0.title == "Show Notifications From" }!.submenu!.items.filter { $0.action != nil } }
func flip(_ entry: NSMenuItem) { _ = entry.target!.perform(entry.action!, with: entry) }
func ticks() -> [Bool] { switches().map { $0.state == .on } }
expect(switches().map(\.title) == ["Mail", "Calendar", "Messenger", "Mail", "Calendar", "Messenger"], "notification switches: \(switches().map(\.title))")
expect(ticks() == [true, true, true, false, true, true], "a switch misstates its setting")
flip(switches()[3])
flip(switches()[2])
expect(ticks() == [true, true, false, true, true, true] && alerts.profiles[1].muted == nil, "a switch changed the wrong view")
misheard = mismatched(0, silent: [3]) + mismatched(1, silent: [])
expect(misheard.isEmpty, "after switching:\n  " + misheard.joined(separator: "\n  "))
func rightClick(_ row: Int) -> [NSMenuItem] {
    let frame = alerts.railRows[row].frame
    return alerts.profileMenu(at: NSPoint(x: frame.midX, y: frame.minY + 28))!.items.filter { $0.title.hasSuffix("Notifications") }
}
expect(rightClick(1).map(\.title) == ["Show Mail Notifications", "Show Calendar Notifications"] && rightClick(2).map(\.state) == [.off], "right-click switches")
flip(rightClick(1)[1])
flip(rightClick(2)[0])
expect(ticks() == [true, true, true, true, false, true], "a right-click switch changed the wrong view")
// The window-closed program goes by the same rule, from what is saved for it.
let passed = try! JSONDecoder().decode(Handoff.self, from: JSONEncoder().encode(alerts.handoff()))
let quietID = alerts.profiles[1].id.uuidString
expect(passed.silenced(quietID + "|1|n1") && !passed.silenced(quietID + "|0|feed.a") && !passed.silenced("test"), "the setting was lost with the window closed")
// Profiles saved before this existed still load, with everything on.
let older = try! JSONDecoder().decode([Profile].self, from: Data("[{\"id\":\"\(quietID)\",\"name\":\"old\"}]".utf8))
expect(older[0].muted == nil, "older profiles")
print("PASS notifications")

// The app's own look: what each state must show, and when nothing may move.
let looks = AppDelegate()
looks.store = { _ in .nonPersistent() }
looks.profiles = [Profile(id: UUID(), name: "Alex", messenger: true), Profile(id: UUID(), name: "northwindtrading.co"), Profile(id: UUID(), name: "Studio")]
looks.unreadCounts = [looks.profiles[0].id: 2]
looks.buildWindow()
looks.window.setFrameAutosaveName("")
looks.window.setFrame(NSRect(x: 0, y: 0, width: 800, height: 900), display: false)
looks.window.alphaValue = 0
looks.window.orderBack(nil)
stillness = { false }
func pictures() -> [NSButton] { looks.rail.subviews.compactMap { $0 as? NSButton }.filter { $0.frame.width == 36 } }
func label(_ text: String) -> NSTextField { looks.rail.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == text }! }
looks.rebuildSidebar()
expect(pictures()[0].layer?.mask != nil && pictures()[1].layer?.mask == nil, "only a picture with a badge makes room for one")
expect(label("northwindtrading.co").font != label("Studio").font && label("Alex").font?.pointSize == 10, "only a long name is set narrower")
let usual = nameLabel("mode.coach", selected: false, frame: label("Alex").frame), wide = nameLabel("bluebirdcafe.co", selected: false, frame: label("Alex").frame)
for name in [usual, wide] { expect(name.intrinsicContentSize.width <= name.frame.width, "\(name.stringValue) was cut short") }
expect(usual.font == label("Studio").font, "a name that fits was narrowed")
expect(label("northwindtrading.co").toolTip == "northwindtrading.co", "a shortened name must still be readable")
expect(label("2").layer?.animation(forKey: "spring") == nil, "a badge moved without news")
func after(_ count: Int) -> Bool {
    looks.unreadCounts[looks.profiles[0].id] = count
    looks.rebuildSidebar()
    return label("\(count)").layer?.animation(forKey: "spring") != nil
}
expect(after(3), "a new message did not show")
expect(!after(1), "reading a message made its badge jump")
looks.current = 2
looks.rebuildSidebar()
expect(pictures()[2].layer?.animation(forKey: "spring") != nil, "the picked picture did not settle")
looks.rebuildSidebar()
expect(pictures()[2].layer?.animation(forKey: "spring") == nil, "it moved again on a redraw")
stillness = { true }
looks.current = 0
expect(!after(9) && pictures()[0].layer?.animation(forKey: "spring") == nil && looks.selectionCard.frame == looks.railRows[0].frame, "Reduce Motion ignored")
func strength(_ row: Int) -> CGFloat { looks.railRows[row].icons[1].contentTintColor!.alphaComponent }
let resting = strength(1)
looks.hoverRow(at: NSPoint(x: 36, y: looks.railRows[1].frame.midY))
expect(looks.hoverCard.alphaValue == 1 && looks.hoverCard.frame == looks.railRows[1].frame && strength(1) > resting, "entry under the pointer not lit")
looks.rebuildSidebar()
expect(looks.hoverCard.alphaValue == 1 && strength(1) > resting, "a new count put the light out")
looks.hoverRow(at: NSPoint(x: 36, y: looks.railRows[0].frame.midY))
expect(looks.hoverCard.alphaValue == 0, "the selected entry was lit twice")
looks.hoverRow(at: nil)
expect(strength(1) == resting, "icons stayed bright")
looks.window.setContentSize(NSSize(width: 800, height: 460))
looks.window.contentView?.layoutSubtreeIfNeeded()
looks.rebuildSidebar()
expect(!looks.railScroll.fadesTop && looks.railScroll.fadesBottom && looks.railScroll.layer?.mask != nil, "a cut-off sidebar has hard edges")
looks.window.setContentSize(NSSize(width: 800, height: 900))
looks.window.contentView?.layoutSubtreeIfNeeded()
looks.rebuildSidebar()
expect(looks.railScroll.layer?.mask == nil, "a sidebar that fits was faded")
let broken = looks.tab(looks.profiles[0], .mail)
broken.stopLoading()
looks.loadFailed(broken, URLError(.notConnectedToInternet))
expect(looks.statusLabel.stringValue == "You’re Offline" && !looks.statusDetail.isHidden && !looks.statusIcon.isHidden, "offline page")
looks.loadFailed(broken, URLError(.cannotFindHost))
expect(looks.statusLabel.stringValue == "Couldn’t Open Mail" && looks.statusDetail.stringValue == "MailCal can’t reach Mail right now.", "failure page")
looks.loadFailed(broken, URLError(.serverCertificateUntrusted, userInfo: [NSLocalizedDescriptionKey: "The certificate is invalid."]))
expect(looks.statusDetail.stringValue == "The certificate is invalid.", "a security failure must say so")
broken.failure = nil
looks.updatePlaceholder()
expect(looks.statusDetail.isHidden && looks.statusIcon.isHidden && looks.retryButton.isHidden, "a retry kept the failure on screen")
broken.loadHTMLString("<p>x", baseURL: URL(string: "https://login.example.com/"))
let titled = Date().addingTimeInterval(5)
while Date() < titled, broken.url?.host != "login.example.com" { spin(0.1) }
looks.updateTitle()
expect(looks.titleLabel.stringValue.hasSuffix("on login.example.com") && looks.window.title.hasSuffix("on login.example.com"), "the title must name a site that isn't your mail's")
print("PASS looks")

// Every part of a sidebar entry that lights up under the pointer must open it, in every order.
// Real presses are sent through the window, since pressing a button directly hides dead spots.
let presses = AppDelegate()
presses.store = { _ in .nonPersistent() }
presses.profiles = [Profile(id: UUID(), name: "Alex", messages: true, messenger: true), Profile(id: UUID(), name: "Studio", messages: true)]
presses.unreadCounts = [presses.profiles[0].id: 2]
presses.textCounts = [presses.key(presses.profiles[0], .messages): 1, presses.key(presses.profiles[0], .messenger): 1234]
presses.buildWindow()
presses.window.setFrameAutosaveName("")
presses.window.setFrame(NSRect(x: 0, y: 0, width: 800, height: 900), display: false)
presses.window.alphaValue = 0
presses.window.orderBack(nil)
presses.rebuildSidebar()
func press(_ point: NSPoint, wobble: CGFloat = 0) {
    let place = presses.rail.convert(point, to: nil)
    func event(_ type: NSEvent.EventType, _ dy: CGFloat = 0) -> NSEvent {
        .mouseEvent(with: type, location: NSPoint(x: place.x, y: place.y + dy), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: presses.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    if wobble != 0 { NSApp.postEvent(event(.leftMouseDragged, wobble), atStart: false) }
    NSApp.postEvent(event(.leftMouseUp, wobble), atStart: false)  // the release a press waits for
    presses.window.sendEvent(event(.leftMouseDown))
    while NSApp.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: true) != nil {}
}
// In sidebar order: two profiles, then their chats.
let entries: [(Int, Service)] = [(0, .mail), (1, .mail), (0, .messages), (0, .messenger), (1, .messages)]
var dead: Set<String> = []
expect(presses.railRows.count == entries.count, "sidebar entries: \(presses.railRows.count)")
for (from, start) in entries.enumerated() {
    for (to, goal) in entries.enumerated() where from != to {
        let card = presses.railRows[to].frame
        // The picture, its badge, the name, and the card's plain edge.
        let spots = [("picture", NSPoint(x: card.midX, y: card.minY + 28)), ("badge", NSPoint(x: card.midX + 21, y: card.minY + 11)),
                     ("name", NSPoint(x: card.midX, y: card.minY + 57)), ("edge", NSPoint(x: card.minX + 3, y: card.minY + 30))]
        for (part, spot) in spots {
            (presses.current, presses.service) = start
            presses.show()
            press(spot)
            let title = "\(presses.profiles[goal.0].name)  \(goal.1.label)"
            if presses.current != goal.0 || presses.service != goal.1 || presses.currentTab?.isHidden != false
                || presses.titleLabel.stringValue.trimmingCharacters(in: .whitespaces) != title {
                dead.insert("\(start.1.label) \(start.0) to \(goal.1.label) \(goal.0): \(part)")
            }
        }
    }
}
(presses.current, presses.service) = entries[2]
presses.show()
press(NSPoint(x: presses.railRows[0].frame.midX, y: presses.railRows[0].frame.minY + 28), wobble: 6)
if presses.service != .mail { dead.insert("Messages 0 to Mail 0: an unsteady click") }
for (k, t) in presses.tabs { presses.close(t, key: k) }
expect(dead.isEmpty, "presses that did not switch:\n  " + dead.sorted().joined(separator: "\n  "))
print("PASS presses")
try? FileManager.default.removeItem(at: UnreadList.file)
exit(0)
