// Live badge audit, linked with production code by badges.sh. For every signed-in view it
// sets what the page itself shows beside what each of MailCal's readers makes of it.
// Prints numbers only: letters in titles are masked, and nothing is clicked or saved.
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let subject = AppDelegate()
subject.loadState()
subject.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820), styleMask: [], backing: .buffered, defer: true)
subject.window.contentView = subject.container
subject.answered = { _ in }  // a check: no pictures, no notifications, no saved state
let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Badge audit")

func masked(_ s: String) -> String {
    let known: Set<String> = ["Inbox", "Gmail", "Messenger", "Messages", "Google", "for", "web", "Chats", "Facebook", "Mail", "Hostinger", "unread", "Unread",
        "Primary", "Promotions", "Social", "Updates", "Forums", "new", "messages", "message", "notifications", "Notifications", "Marketplace", "Requests", "Archive", "Conversations", "conversations", "Welcome", "true", "false"]
    return s.replacing(#/[\p{L}_@]+/#) { known.contains(String($0.output)) || $0.output.hasPrefix("mw") ? String($0.output) : "x" }
}
let probe = """
(() => {
  const all = s => Array.from(document.querySelectorAll(s)), out = {};
  out.title = document.title; out.host = location.host; out.path = location.pathname.replace(/[0-9]{3,}/g, '#');
  if (location.host === 'mail.google.com') {
    out.links = all('a[href$="#inbox"]').map(a => {
      const row = a.closest('.aim') || a.parentElement, c = row && row.querySelector('.bsU');
      return '[' + a.getAttribute('aria-label') + '] shows (' + (c ? c.textContent : '') + ')';
    }).join(' + ');
    out.rows = all('tr.zA').length; out.unreadRows = all('tr.zA.zE').length;
    out.tabs = all('[role=tab][aria-label]').length;
  } else if (location.host === 'messages.google.com') {
    const rows = all('mws-conversation-list-item');
    out.rows = rows.length; out.unreadRows = all('mws-conversation-list-item a[data-e2e-is-unread="true"]').length;
    out.boldRows = rows.filter(r => Array.from(r.querySelectorAll('h2,h3,span,mws-conversation-snippet')).some(e => e.childElementCount === 0 && e.textContent.trim() && +getComputedStyle(e).fontWeight >= 600)).length;
    out.dialogs = all('mat-dialog-container, [role=dialog]').length; out.shape = Array.from(new Set(all('*').map(e => e.localName).filter(n => n.startsWith('mw-') || n.startsWith('mws-')))).slice(0, 14).join(' ').replace(/-/g, '_');
    out.dots = all('mws-conversation-list-item .unread-dot, mws-conversation-list-item [class*=unread]').length;
  } else if (location.host === 'www.messenger.com') {
    out.rows = all('[role=navigation] [role=row], [role=grid] [role=row], [aria-label="Chats"] [role=row]').length;
    out.unreadRows = all('[role=row]').filter(r => /unread message/i.test(r.textContent)).length;
    out.markAsRead = all('[aria-label="Mark as read"]').length;
    out.labels = all('[aria-label]').map(e => e.getAttribute('aria-label')).filter(l => /unread|[0-9]+ (new|notif)/i.test(l)).slice(0, 8).join(' + ');
    out.titles = window.__titles;
    out.dialogs = all('[role=dialog]').length;
  } else {
    out.leaves = all('nav *, aside *, [class*=folder] *, [class*=sidebar] *').filter(e => !e.childElementCount && /^[0-9,]+$/.test(e.textContent.trim())).map(e => e.textContent.trim()).slice(0, 8).join(' ');
    out.unreadRows = all('[class*=unread], [class*=unseen]').length;
  }
  return JSON.stringify(out);
})()
"""
let names: [Service: String] = [.mail: "mail", .messages: "Messages", .messenger: "Messenger"]
var views: [(String, Profile, Tab)] = []
for (i, p) in subject.profiles.enumerated() where subject.opened.contains(p.id.uuidString) {
    for s in [Service.mail] + p.chats { views.append(("profile \(i + 1) \(p.kind == .google ? "" : "Hostinger ")\(names[s]!)", p, subject.tab(p, s))) }
}
let seconds = CommandLine.arguments.count > 1 ? Double(CommandLine.arguments[1]) ?? 40 : 40
RunLoop.main.run(until: Date().addingTimeInterval(seconds))
for (name, p, view) in views {
    var answer: [String: Any]?
    view.evaluateJavaScript(probe) { value, _ in
        answer = (value as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
    }
    for _ in 0..<100 where answer == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    let k = subject.key(p, view.service), badge = view.service == .mail ? subject.unreadCounts[p.id] : subject.textCounts[k]
    print("\n\(name): MailCal says \(badge.map(String.init) ?? "nothing yet")")
    for (field, value) in (answer ?? [:]).sorted(by: { $0.key < $1.key }) { print("    \(field): \(masked("\(value)"))") }
    guard view.service == .mail, p.kind == .google else { continue }
    for whole in [false, true] {
        var done = false
        fetchGmailFeed(p.id, whole: whole) { status, xml in
            let feed = parseFeed(xml)
            print("    \(whole ? "whole-inbox" : "primary") feed: \(feed.map { "\($0.count), listing \($0.entries.count)" } ?? "status \(status)")\(whole == subject.wholeInboxFeed.contains(p.id.uuidString) ? "  <- in use" : "")")
            done = true
        }
        for _ in 0..<250 where !done { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
    }
}
exit(0)
