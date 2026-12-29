// Linked with production code in a separate process. No sign-in, account loads or network.
// Beside a copy of the app's Info.plist, a program counts as MailCal itself and would overwrite
// your real profiles and settings. Never remove this.
if let owner = Bundle.main.bundleIdentifier { print("FAIL these tests would use the settings of", owner); exit(1) }
let app = NSApplication.shared
UnreadList.file = FileManager.default.temporaryDirectory.appendingPathComponent("mailcal-unread-\(getpid()).json")
let subject = AppDelegate()
subject.window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
subject.service = .calendar
subject.memory = .standard  // the original gates; the low-memory modes have their own below
func spin(_ seconds: Double) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}
func addView(_ name: String, _ age: Double, _ html: String, baseURL: URL? = nil) {
    let profile = Profile(id: UUID(), name: name)
    subject.profiles.append(profile)
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let view = Tab(frame: .zero, configuration: config)
    view.profileID = profile.id
    view.service = .calendar
    view.lastActive = Date().addingTimeInterval(-age)
    subject.tabs[subject.key(profile, .calendar)] = view
    view.loadHTMLString("<!doctype html><body>" + html, baseURL: baseURL)
}
func ready() {
    let deadline = Date().addingTimeInterval(20)
    while subject.tabs.values.contains(where: { $0.isLoading }), Date() < deadline { spin(0.05) }
    precondition(!subject.tabs.values.contains(where: { $0.isLoading }), "fixture load timeout")
}
func retained() -> [String] {
    subject.profiles.filter { subject.tabs[subject.key($0,.calendar)] != nil }.map { $0.name }
}
addView("selected", 1000, "selected")
for i in 1...9 { addView("clean-\(i)", Double(90+i), "clean") }
ready()
subject.housekeep()
spin(1)
let clean = retained()
print("Retained after 10 clean pages:", clean)
addView("draft", 1000, "<div contenteditable=true>unsent</div>")
addView("textarea", 1000, "<textarea>message</textarea>")
addView("expired", 1000, "clean")
ready()
subject.housekeep()
spin(1)
let after = retained()
print("Retained after idle sweep:", after)
func expect(_ ok: Bool, _ reason: String) {
    if !ok { print("FAIL", reason); exit(1) }
}
expect(clean == ["selected","clean-1","clean-2"], "warm budget or order")
expect(after == clean + ["draft","textarea"], "unsafe idle sweep")
addView("switch", 5, "clean")
addView("field", 950, "<input><script>document.querySelector('input').value='edited'</script>")
addView("choice", 950, "<select><option>A<option>B</select><script>document.querySelector('select').selectedIndex=1</script>")
addView("frame", 950, "<iframe srcdoc='<textarea>draft</textarea>'></iframe>")
ready()
subject.trimViews()
spin(1)
expect(retained().contains("switch"), "switch grace")
subject.trimViews(underPressure: true)
subject.current = subject.profiles.firstIndex { $0.name == "switch" }!
spin(1)
expect(retained().contains("switch"), "selected during pending check")
subject.current = 0
subject.trimViews(underPressure: true)
spin(1)
print("Retained under pressure:", retained())
expect(retained() == ["selected","draft","textarea","field","choice","frame"], "pressure or draft protection")
subject.hiddenSince = .distantPast
subject.trimViews()
subject.hiddenSince = nil
spin(1)
expect(retained().contains("selected"), "reopened during pending check")
subject.hiddenSince = .distantPast
subject.trimViews()
spin(1)
expect(!retained().contains("selected"), "hidden window did not expire")
print("PASS WebKit lifecycle")

// Inline HTML only. Give the fixture Gmail's origin without fetching a page.
let inbox = URL(string: "https://mail.google.com/")
let historyField = """
<input type=text id=hist_state name=hist_state style="display:none">
<script>document.querySelector('input').value='inbox'</script>
"""
addView("navigation", 1000, historyField, baseURL: inbox)
addView("compose", 1000, historyField + "<textarea>unsent</textarea>", baseURL: inbox)
addView("otherSite", 1000, historyField)
addView("visible", 1000, historyField.replacingOccurrences(of: "display:none", with: ""), baseURL: inbox)
addView("otherInput", 1000, historyField.replacingOccurrences(of: "hist_state", with: "subject"), baseURL: inbox)
addView("form", 1000, "<form>" + historyField + "</form>", baseURL: inbox)
addView("frameInput", 1000, "<iframe srcdoc='" + historyField.replacingOccurrences(of: "'", with: "&#39;") + "'></iframe>", baseURL: inbox)
ready()
subject.trimViews()
spin(1)
expect(!retained().contains("navigation"), "Gmail history state pinned an idle inbox")
for name in ["compose", "otherSite", "visible", "otherInput", "form", "frameInput"] {
    expect(retained().contains(name), "lost protected field in " + name)
}
print("PASS Gmail history and editor protection")

// A virtual clock makes the retry budget deterministic.
let start = Date(timeIntervalSince1970: 0)
var retry = FeedRetry()
var attempts = [Int]()
for minute in 0..<60 {
    let now = start.addingTimeInterval(Double(minute * 60))
    if retry.due <= now {
        attempts.append(minute)
        retry.failed(at: now)
    }
}
print("Outage attempt minutes:", attempts)
expect(attempts == [0,2,6,14,29,44,59], "retry schedule")
let id = subject.profiles[0].id
subject.sidebarPending = true
expect(subject.feedViews.isEmpty, "feed started for an unopened profile")
let timedOut = FeedView(frame: .zero, configuration: WKWebViewConfiguration())
timedOut.profileID = id
subject.feedViews[id] = timedOut
subject.failedFeed(timedOut)
subject.failedFeed(timedOut)
expect(subject.feedRetries[id]?.delay == 120 && subject.feedViews.isEmpty, "duplicate timeout")
subject.opened.insert(id.uuidString)
subject.checkFeed(subject.profiles[0])
expect(subject.feedViews.isEmpty, "retry started before due")
subject.opened.removeAll()
subject.unreadCounts[id] = 12
for status in [0,408,429,500,503] {
    subject.feedArrived(id, status: status, xml: "")
}
expect(subject.feedRetries[id]?.delay == 900 && subject.feedRetries.count == 1, "per-account retry cap")
expect(subject.unreadCounts[id] == 12 && subject.feedStrikes[id] == nil, "lost count on outage")
subject.feedArrived(id, status: 200, xml: "<fullcount>7</fullcount>")
expect(subject.unreadCounts[id] == 7 && subject.feedRetries.isEmpty, "recovery")

// A periodic check with the same total can contain a different set of entries.
// Refresh the feed baseline, but don't rebuild the whole sidebar.
subject.sidebarPending = false
subject.feedSeen[id] = ["no-longer-unread"]
subject.feedArrived(id, status: 200, xml: "<fullcount>7</fullcount>")
expect(!subject.sidebarPending, "unchanged Gmail count redrew the sidebar")
expect(subject.feedSeen[id]?.isEmpty == true, "unchanged count skipped the feed entries")
subject.feedArrived(id, status: 200, xml: "<fullcount>8</fullcount>")
expect(subject.sidebarPending && subject.unreadCounts[id] == 8, "changed count did not refresh")
for _ in 0..<3 { subject.feedArrived(id, status: 415, xml: "") }
expect(subject.feedUnsupported.contains(id), "unsupported feed fallback")
subject.feedArrived(id, status: 401, xml: "")
expect(subject.signedOut.contains(id) && subject.unreadCounts[id] == 0, "auth expiry")
print("PASS feed recovery")

// Run the shipped script against WebKit's DOM with a virtual timer and bridge.
let config = WKWebViewConfiguration()
config.websiteDataStore = .nonPersistent()
let gmail = WKWebView(frame: .zero, configuration: config)
gmail.loadHTMLString("<body><div class=aim><a href='#inbox' aria-label='Inbox 3 unread'></a></div>", baseURL: nil)
let deadline = Date().addingTimeInterval(15)
while gmail.isLoading && Date() < deadline { spin(0.05) }
var output: String?
gmail.evaluateJavaScript("""
(() => {
  const location = {host:'mail.google.com'}, counts = [];
  const window = {webkit:{messageHandlers:{mailcal:{postMessage(m){ counts.push(m.count); }}}}};
  window.top = window;
  let tick, scans = 0;
  const setInterval = (callback, ms) => { if (ms === 2000) tick = callback; };
  const setTimeout = () => {};
  const query = document.querySelectorAll.bind(document);
  document.querySelectorAll = selector => { scans++; return query(selector); };
  \(pageScript)
  for (let i=0; i<30; ++i) tick();
  const stable = scans;
  document.querySelector('a').setAttribute('aria-label','Inbox 1,234 unread');
  tick();
  document.querySelector('.aim').innerHTML = '<a href="#inbox" aria-label="Inbox"></a><span class=bsU>6</span>';
  tick();
  document.querySelector('.bsU').remove();
  tick();
  return stable + ':' + counts.join(',');
})()
""") { value, error in output = value as? String ?? String(describing: error) }
while output == nil && Date() < deadline { spin(0.05) }
print("Gmail scans per stable minute and unread transitions:", output ?? "timeout")
expect(output == "1:3,1234,6,0", "Gmail discovery or count transitions")

// Cold, warm, failed and background pages share one placeholder. Use unconnected
// views here so a fast local navigation can't race the transitions under test.
let loading = AppDelegate()
loading.window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
loading.profiles = [Profile(id: UUID(), name: "Personal"), Profile(id: UUID(), name: "Work")]
func blankView(_ index: Int) -> Tab {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let view = Tab(frame: .zero, configuration: config)
    let profile = loading.profiles[index]
    view.profileID = profile.id
    loading.tabs[loading.key(profile, .mail)] = view
    return view
}
let personal = blankView(0), work = blankView(1)
func markIsMoving() -> Bool {
    loading.loadingMark.layer?.sublayers?.contains { $0.animation(forKey: "turn") != nil } == true
}
let initial = loading.avatarImage(loading.profiles[0], index: 0)
loading.loadingMark.show(initial, service: .mail, reduceMotion: false)
expect(markIsMoving(), "loading arc did not start")
loading.loadingMark.show(initial, service: .calendar, reduceMotion: true)
expect(!markIsMoving() && !loading.loadingMark.isHidden, "Reduce Motion should show a still mark")
loading.updatePlaceholder()
expect(!loading.placeholder.isHidden && loading.statusLabel.stringValue == "Personal", "cold load lacks profile identity")
loading.progressBar.isHidden = false
loading.updateProgress()
expect(loading.progressBar.isHidden, "two simultaneous progress indicators")
loading.current = 1
loading.updatePlaceholder()
loading.reveal(personal)
expect(!loading.placeholder.isHidden && loading.statusLabel.stringValue == "Work", "late background load replaced selection")
loading.loadFailed(work, URLError(.notConnectedToInternet))
expect(!loading.placeholder.isHidden && !loading.retryButton.isHidden, "retry missing")
expect(!markIsMoving() && loading.loadingMark.isHidden, "animation continued after failure")
work.failure = nil
loading.updatePlaceholder()
expect(loading.retryButton.isHidden && loading.statusLabel.stringValue == "Work", "retry state")
loading.reveal(work)
expect(loading.placeholder.isHidden && !markIsMoving(), "loader running after reveal")
loading.current = 0
loading.updatePlaceholder()
expect(loading.placeholder.isHidden, "warm switch flashed a loader")
print("PASS loading transitions")

// The last picture of a view stands in for it until its list is on screen.
let shelf = FileManager.default.temporaryDirectory.appendingPathComponent("mailcal-frames-" + UUID().uuidString)
let framed = AppDelegate()
framed.frames = Frames(folder: shelf)
framed.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [], backing: .buffered, defer: true)
framed.container.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
framed.container.wantsLayer = true
framed.container.addSubview(framed.progressBar)
framed.sidebarPending = true
framed.profiles = [Profile(id: UUID(), name: "One"), Profile(id: UUID(), name: "Two")]
func canvas(_ width: Int, _ height: Int, flat: Bool) -> CGImage {
    let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for i in 0..<20 where !flat || i == 0 {
        c.setFillColor(red: flat ? 1 : CGFloat(i) / 20, green: 0.5, blue: 0.2, alpha: 1)
        c.fill(CGRect(x: flat ? 0 : i * width / 20, y: 0, width: flat ? width : width / 20, height: height))
    }
    return c.makeImage()!
}
func shelved() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: shelf.path)) ?? []).sorted() }
let one = framed.key(framed.profiles[0], .mail), two = framed.key(framed.profiles[1], .mail)
let wide = Int(200 * framed.window.backingScaleFactor), tall = Int(100 * framed.window.backingScaleFactor)
let dim = framed.isDark
framed.frames.save(canvas(wide, tall, flat: true), for: one, dark: dim)
framed.frames.forget("nothing")  // waits for the write
expect(shelved().isEmpty, "a blank picture was kept")
framed.frames.save(canvas(wide, tall, flat: false), for: one, dark: dim)
framed.frames.save(canvas(wide + 40, tall, flat: false), for: two, dark: dim)
framed.frames.forget("nothing")
expect(shelved().count == 2, "pictures not saved")
let kept = shelf.appendingPathComponent(shelved()[0]).path
expect((try! FileManager.default.attributesOfItem(atPath: kept)[.posixPermissions] as! NSNumber).intValue == 0o600, "picture readable by others")
func framedView(_ index: Int) -> Tab {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let view = Tab(frame: framed.container.bounds, configuration: config)
    view.profileID = framed.profiles[index].id
    framed.container.addSubview(view)
    framed.tabs[framed.key(framed.profiles[index], .mail)] = view
    return view
}
let first = framedView(0), second = framedView(1)
expect(framed.showFrame(for: first), "picture not shown")
framed.updatePlaceholder()
expect(framed.placeholder.isHidden && !markIsMoving(), "loader shown over the picture")
framed.reveal(first)
expect(framed.frameView != nil, "uncovered before the list was ready")
framed.becameReady(first)
expect(framed.frameView == nil && first.ready, "picture left over a ready page")
expect(!framed.showFrame(for: first), "a ready page was covered")
expect(!framed.showFrame(for: second), "a picture of another size was stretched")
framed.watch(second)
spin(0.5)
expect(!second.ready, "an empty page counted as ready")
framed.current = 1
second.loadHTMLString("<!doctype html><body>Sign in", baseURL: URL(string: "https://accounts.google.com/"))
framed.watch(second)
let waited = Date().addingTimeInterval(10)
while !second.ready, Date() < waited { spin(0.05) }
expect(second.ready && shelved().count == 1, "a sign-in page kept its old picture")
framed.current = 0
let slow = framedView(0)
framed.showFrame(for: slow)
framed.loadFailed(slow, URLError(.notConnectedToInternet))
expect(framed.frameView == nil && !framed.placeholder.isHidden, "a picture hid the failure")
framed.frames.forget(framed.profiles[0].id.uuidString)
expect(shelved().isEmpty, "picture outlived its profile")
try? FileManager.default.removeItem(at: shelf)
let plainEdge = framed.topEdge(of: canvas(wide, tall, flat: true))
expect(plainEdge.map { $0.redComponent > 0.95 && abs($0.greenComponent - 0.5) < 0.05 } == true, "page edge colour")
expect(framed.topEdge(of: canvas(wide, tall, flat: false)) == nil, "took one colour from a many-coloured edge")

// What a page says about itself, on its own address.
func readiness(_ html: String, _ address: String) -> String {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: config)
    page.loadHTMLString("<!doctype html><body>" + html, baseURL: URL(string: address)!)
    while page.isLoading { spin(0.02) }
    var answer: String?
    page.evaluateJavaScript(readinessScript) { r, e in answer = r as? String ?? "\(String(describing: e))" }
    while answer == nil { spin(0.02) }
    return answer!
}
let rows = "<div role=main><table><tr class=zA><td>one</table></div>"
let gmailHome = "https://mail.google.com/mail/u/0/", oneMail = gmailHome + "#all/19a2b3c4d5e6f708"
let pages: [[String]] = [
    ["", gmailHome, "wait"], [rows, gmailHome, "home"], [rows + "<div id=loading>Loading</div>", gmailHome, "wait"],
    [rows + "<div role=dialog>New message</div>", gmailHome, "ready"], [rows, oneMail, "wait"],
    ["<div role=main><h2 class=hP>Subject</h2></div>", oneMail, "ready"],
    ["<mat-dialog-container style='display:block'>Use here?</mat-dialog-container>", "https://messages.google.com/web/conversations", "ready"],
    ["Sign in", "https://accounts.google.com/", "other"], ["<input type=password>", "https://www.messenger.com/", "other"]]
for page in pages {
    let got = readiness(page[0], page[1])
    expect(got == page[2], "readiness of \(page[1]): \(got), not \(page[2])")
}

// The message preview: a reply address is hidden only when it is really the sender's.
let sheet = WKWebViewConfiguration()
sheet.websiteDataStore = .nonPersistent()
sheet.defaultWebpagePreferences.allowsContentJavaScript = false
sheet.userContentController.addUserScript(WKUserScript(source: MessagePreview.style, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
let letter = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), configuration: sheet)
func mail(_ from: String, _ reply: String, _ body: String) -> String {
    "<table class=message><tr><td><font>\(from)</font><div class=replyto>Reply-To: \(reply)</div><table><tr><td>\(body)</td></tr></table></td></tr></table>"
}
letter.loadHTMLString(mail("Ana &lt;ana@a.test&gt;", "Ana &lt;ana@a.test&gt;", "hi") + mail("Ana &lt;xana@a.test&gt;", "ana@a.test", "<b style='color:red'>hi</b>")
    + mail("ana@a.test &lt;evil@b.test&gt;", "ana@a.test", "<img>") + "<script>document.title='ran'</script>", baseURL: URL(string: "https://mail.google.com/")!)
while letter.isLoading { spin(0.05) }
var sheetState: String?
letter.evaluateJavaScript("[].map.call(document.querySelectorAll('table.message'), function (m) { return (m.classList.contains('plain') ? 'plain' : 'styled') + (m.querySelector('.replyto').style.display ? '' : '+reply') }).join() + document.title") { r, _ in sheetState = r as? String ?? "?" }
while sheetState == nil { spin(0.05) }
expect(sheetState == "plain,styled+reply,styled+reply", "message preview: " + sheetState!)

// Resting the pointer on a button loads that view once; it is dropped if never opened.
framed.store = { _ in .nonPersistent() }
for (k, t) in framed.tabs { framed.close(t, key: k) }
let eager = framed.profiles[1]
framed.headStart(eager, .calendar)
expect(framed.tabs.isEmpty, "loaded a profile that was never opened")
framed.opened.insert(eager.id.uuidString)
framed.shortOfMemory = true
framed.headStart(eager, .calendar)
expect(framed.tabs.isEmpty, "loaded ahead while memory was short")
framed.shortOfMemory = false
framed.headStart(eager, .calendar)
framed.headStart(eager, .mail)
framed.tabs.values.forEach { $0.stopLoading() }
expect(framed.tabs.count == 1, "more than one view loading ahead")
let hovered = Date().addingTimeInterval(framed.headStartLimit + 1)
while Date() < hovered { spin(0.2) }
expect(framed.tabs.isEmpty && framed.early.isEmpty, "a view nobody opened was kept")
// A count read while loading ahead is held back, so nothing is missed or invented.
let chatKey = framed.key(eager, .messenger)
framed.textCounts[chatKey] = 2
framed.early.insert(chatKey)
let peek = framedView(1)
peek.service = .messenger
framed.setCount(0, for: peek)
expect(framed.textCounts[chatKey] == 2, "a half-loaded chat changed the badge")
framed.early.removeAll()
for (k, t) in framed.tabs { framed.close(t, key: k) }

// A failed load out of sight is dropped; one in front recovers if it is sent elsewhere.
framed.current = 0
let hiddenFailure = framedView(1), frontFailure = framedView(0)
framed.loadFailed(hiddenFailure, URLError(.notConnectedToInternet))
expect(framed.tabs[framed.key(eager, .mail)] == nil, "a failed background view silenced its profile")
framed.loadFailed(frontFailure, URLError(.notConnectedToInternet))
expect(frontFailure.failure != nil && framed.tabs.count == 1, "failure in front")
frontFailure.loadHTMLString("<!doctype html><body>Hello", baseURL: URL(string: "https://example.test/"))
framed.reveal(frontFailure)
let recovering = Date().addingTimeInterval(10)
while !frontFailure.ready, Date() < recovering { spin(0.05) }
expect(frontFailure.ready, "a recovered view would be covered for good")
expect(MemoryMode(rawValue: 2) == nil, "a retired setting must fall back to the default")

print("PASS pictures and head start")

// Low-memory modes. Everything below is synthetic: no account, cookie or network is used.
let lean = AppDelegate()
lean.memory = .low
lean.window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
lean.service = .calendar
func leanView(_ name: String, _ age: Double, _ html: String, _ service: Service = .calendar, baseURL: URL? = nil) {
    let profile = Profile(id: UUID(), name: name)
    lean.profiles.append(profile)
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    let view = Tab(frame: .zero, configuration: config)
    view.profileID = profile.id
    view.service = service
    view.lastActive = Date().addingTimeInterval(-age)
    lean.tabs[lean.key(profile, service)] = view
    view.loadHTMLString("<!doctype html><body>" + html, baseURL: baseURL)
}
func leanLeft() -> [String] {
    lean.profiles.filter { p in lean.tabs.keys.contains { $0.hasPrefix(p.id.uuidString) } }.map(\.name)
}
func leanReady() {
    let limit = Date().addingTimeInterval(20)
    while lean.tabs.values.contains(where: { $0.isLoading }), Date() < limit { spin(0.05) }
}
leanView("open", 5, "clean")
leanView("justLeft", 31, "clean")
leanView("older", 90, "clean")
leanView("writing", 90, "<div contenteditable=true>unsent</div>")
leanReady()
lean.window.setFrame(NSRect(x: 0, y: 0, width: 200, height: 100), display: false)
lean.window.orderFrontRegardless()
lean.trimViews()
spin(1)
print("Low memory, window open:", leanLeft())
expect(leanLeft() == ["open", "justLeft", "writing"], "low memory should keep only the selection, recent switches and drafts")
lean.window.orderOut(nil)
lean.hiddenSince = Date().addingTimeInterval(-10)
lean.trimViews()
spin(1)
expect(leanLeft().contains("open") && !lean.mayShrink, "shrank before the grace period")
lean.hiddenSince = Date().addingTimeInterval(-31)
lean.trimViews()
spin(1)
print("Low memory, window closed:", leanLeft())
expect(leanLeft() == ["writing"] && !lean.mayShrink, "a draft must keep MailCal whole")
for (k, t) in lean.tabs { lean.close(t, key: k) }
expect(lean.mayShrink, "an empty closed window should shrink")
lean.window.orderFrontRegardless()
expect(!lean.mayShrink, "an open window must never shrink")
lean.window.orderOut(nil)
lean.memory = .standard
expect(!lean.mayShrink, "Standard mode must never shrink")
lean.memory = .none
expect(lean.mayShrink, "an empty closed window should quit")

// Keeping every page ready: age never closes a page, only memory pressure does.
lean.memory = .ready
for name in ["r1", "r2", "r3", "r4", "r5"] { leanView(name, 7200, "clean") }
leanReady()
lean.trimViews()
spin(1)
expect(leanLeft().count == 5 && !lean.mayShrink, "a ready page was closed for its age")
lean.trimViews(underPressure: true)
spin(1)
expect(leanLeft() == [], "ready pages outlived memory pressure with the window closed")

// Chats are opened less often when nobody is there, and never behind a locked screen.
expect(pageCheckInterval(idle: 10, locked: false) == 300 && pageCheckInterval(idle: 301, locked: false) == 900
       && pageCheckInterval(idle: 10, locked: true) == nil, "chat check pace")
expect((1...100).contains(freeMemory()), "free memory reading")

// Every mode shows the normal desktop Gmail, and that page keeps its own count.
lean.memory = .low
let mailProfile = Profile(id: UUID(), name: "mail")
lean.profiles.append(mailProfile)
lean.store = { _ in .nonPersistent() }
lean.container.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
for mode in MemoryMode.allCases {
    lean.memory = mode
    let view = lean.tab(mailProfile, .mail)
    view.stopLoading()
    expect((view.customUserAgent ?? "").isEmpty && view.frame.width == 900, "Gmail must be the full page in every mode")
    expect(lean.pageReportsMail(mailProfile), "full Gmail reports its own count")
    lean.close(view, key: lean.key(mailProfile, .mail))
}
expect(!lean.pageReportsMail(mailProfile), "a closed page reports nothing")
lean.memory = .low
lean.lastBurst.removeAll()  // closing that view rightly put off its next check
lean.sidebarPending = true
lean.feedArrived(mailProfile.id, status: 200, xml: "<fullcount>4</fullcount>")
expect(lean.unreadCounts[mailProfile.id] == 4, "feed ignored with Gmail closed")

// The Dock menu lists unread mail and chats; each entry opens exactly that message.
expect(messageNumber("tag:gmail.google.com,2004:1311768467463790320") == "123456789abcdef0", "message number")
for bad in ["", "255", "tag:gmail.google.com,2004:", "tag:evil.test,2004:255", "tag:gmail.google.com,2004:1/../x"] {
    expect(messageNumber(bad) == nil, "accepted a message id of " + bad)
}
var listed = Handoff()
let dockA = Handoff.Account(id: UUID(), google: true, name: "Home", hidden: false, opened: true, chats: [3])
let dockB = Handoff.Account(id: UUID(), google: true, name: "Quiet", hidden: true, opened: true, chats: [])
listed.accounts = [dockA, dockB]
listed.counts = ["\(dockA.id.uuidString)/0": 7, "\(dockA.id.uuidString)/3": 2, "\(dockB.id.uuidString)/0": 1]
let many = (1...7).map { FeedEntry(id: "tag:gmail.google.com,2004:\($0)", from: "Sender \($0)", subject: String(repeating: "long\n ", count: 40)) }
UnreadList.set(many, for: dockA.id.uuidString)
UnreadList.set(many, for: dockB.id.uuidString)
let dock = unreadMenu(listed, target: lean, action: #selector(AppDelegate.openFromDock(_:)))
let lines = dock.items.filter { $0.action != nil }
expect(lines.count == 6 && lines[0].representedObject as? String == "\(dockA.id.uuidString)|0|feed.\(many[0].id)", "Dock entries")
expect(lines.allSatisfy { $0.title.count <= 64 && !$0.title.contains("\n") } && lines[5].title == "Messenger — 2 unread", "Dock titles")
expect(!dock.items.contains { $0.title == "Quiet" }, "a hidden profile's mail was listed")
expect((try! FileManager.default.attributesOfItem(atPath: UnreadList.file.path)[.posixPermissions] as! NSNumber).intValue == 0o600, "unread list readable by others")
_ = listed.feedArrived(dockA.id.uuidString, status: 302, xml: "", at: start)
expect(UnreadList.load()[dockA.id.uuidString] == nil, "signing out left subjects behind")

// State passed between the two programs.
lean.opened.insert(mailProfile.id.uuidString)
lean.textCounts[lean.key(mailProfile, .messenger)] = 2
let packed = try! JSONEncoder().encode(lean.handoff())
var state = try! JSONDecoder().decode(Handoff.self, from: packed)
let account = mailProfile.id.uuidString
expect(state.badge == 4, "badge must skip chats that are switched off")
func entry(_ id: String) -> String { "<entry><title>T &amp; U</title><id>\(id)</id><author><name>N</name></author></entry>" }
expect(state.feedArrived(account, status: 200, xml: "<fullcount>1</fullcount>" + entry("a"), at: start).isEmpty == false
       || state.seen[account] == ["a"], "feed baseline")
let news = state.feedArrived(account, status: 200, xml: "<fullcount>2</fullcount>" + entry("a") + entry("b"), at: start)
expect(news.map(\.id) == ["b"] && news[0].subject == "T & U" && news[0].from == "N", "new mail not announced exactly once")
expect(state.feedArrived(account, status: 200, xml: "<fullcount>2</fullcount>" + entry("a") + entry("b"), at: start).isEmpty, "mail announced twice")
for status in [0, 408, 429, 500, 503] { _ = state.feedArrived(account, status: status, xml: "", at: start) }
expect(state.badge == 2 && state.retries[account]?.delay == 900, "an outage erased a count")
for _ in 0..<3 { _ = state.feedArrived(account, status: 200, xml: "<html>", at: start) }
expect(state.unsupported == [account] && state.badge == 2, "unreadable feed fallback")
expect(state.dueBurst(at: start, every: 300) == account + "/0", "fallback check not scheduled")
state.lastBurst[account + "/0"] = start
expect(state.dueBurst(at: start.addingTimeInterval(299), every: 300) == nil, "checked too often")
_ = state.feedArrived(account, status: 302, xml: "", at: start)
expect(state.signedOut == [account] && state.badge == 0, "sign-out")

// WebKit's cookie file: a synthetic one, then every truncation and a sweep of damaged bytes.
func little(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(n >> (8 * $0) & 255) } }
let texts = [".google.com", "SID", "/", "v=1"].map { Array($0.utf8) + [0] }
var record = [UInt8](), offsets = [Int](), at = 56
for text in texts { offsets.append(at); at += text.count }
record += little(at) + little(0) + little(5) + little(0) + offsets.flatMap(little) + little(0) + little(0)
record += withUnsafeBytes(of: 4_000_000_000.0) { Array($0) } + withUnsafeBytes(of: 0.0) { Array($0) } + texts.flatMap { $0 }
let pageBytes = [0, 0, 1, 0] + little(1) + little(16) + little(0) + record
let jar = Array("cook".utf8) + [0, 0, 0, 1] + little(pageBytes.count).reversed() + pageBytes
let read = parseCookieFile(Data(jar))
expect(read.count == 1 && read[0].domain == ".google.com" && read[0].name == "SID" && read[0].value == "v=1" && read[0].isSecure, "cookie file")
let gmail1 = gmailFeedURL(whole: false)
expect(cookies(read, for: gmail1).count == 1 && gmail1.host == "mail.google.com", "cookie not sent to Gmail")
for other in ["http://mail.google.com/", "https://google.com.evil.test/", "https://evilgoogle.com/"] {
    expect(cookies(read, for: URL(string: other)!).isEmpty, "cookie offered to " + other)
}
for n in 0..<jar.count { _ = parseCookieFile(Data(jar.prefix(n))) }
for n in 0..<jar.count { for value in [UInt8(0), 127, 255] { var bad = jar; bad[n] = value; _ = parseCookieFile(Data(bad)) } }
// Messages is asked for its count directly: its own timer may not run while unseen.
func item(_ unread: Bool) -> String { "<mws-conversation-list-item><a data-e2e-is-unread=\"\(unread)\"></a></mws-conversation-list-item>" }
leanView("texts", 5, item(true) + item(false) + item(true), .messages, baseURL: URL(string: "https://messages.google.com/web/conversations"))
let texter = lean.profiles.last!, textsTab = lean.tabs[lean.key(texter, .messages)]!
while textsTab.isLoading { spin(0.05) }
lean.askCount(textsTab)
spin(0.5)
expect(lean.textCounts[lean.key(texter, .messages)] == 2, "Messages count not read from an unseen page")
print("PASS low-memory modes")
try? FileManager.default.removeItem(at: UnreadList.file)
exit(0)
