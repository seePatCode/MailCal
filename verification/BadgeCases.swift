// Every badge against the page it stands for. Linked with production code in a separate
// process, with synthetic pages. No sign-in, account loads or network.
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
try? FileManager.default.removeItem(at: UnreadList.file)
exit(0)
