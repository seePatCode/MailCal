// Linked with production code in a separate process. No sign-in, account loads or network.
let app = NSApplication.shared
let subject = AppDelegate()
subject.window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)
subject.service = .calendar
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
