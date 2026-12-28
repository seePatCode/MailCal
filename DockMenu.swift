import AppKit

/// The Dock icon's menu, the same in both programs: unread mail by profile, then chats. Each
/// entry carries the id of the notification it would have come from. No page is loaded for it.
func unreadMenu(_ state: Handoff, target: AnyObject, action: Selector) -> NSMenu {
    let menu = NSMenu()
    let mail = UnreadList.load()
    func add(_ title: String, _ nid: String) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = target
        entry.representedObject = nid
        menu.addItem(entry)
    }
    let busy = state.accounts.filter { !$0.hidden && (state.counts["\($0.id.uuidString)/0"] ?? 0) > 0 && mail[$0.id.uuidString]?.isEmpty == false }
    for a in busy {
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        if state.accounts.count > 1 {
            let heading = NSMenuItem(title: a.name ?? "Mail", action: nil, keyEquivalent: "")
            heading.isEnabled = false
            menu.addItem(heading)
        }
        for m in mail[a.id.uuidString]!.prefix(busy.count > 2 ? 3 : 5) {
            let line = (m.from + " — " + (m.subject.isEmpty ? "(no subject)" : m.subject)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            add(line.count > 64 ? line.prefix(63) + "…" : line, "\(a.id.uuidString)|0|feed.\(m.id)")
        }
    }
    var first = true
    for a in state.accounts {
        for s in a.chats {
            guard let n = state.counts["\(a.id.uuidString)/\(s)"], n > 0 else { continue }
            if first, menu.numberOfItems > 0 { menu.addItem(.separator()) }
            first = false
            add("\(s == 2 ? "Messages" : "Messenger") — \(n) unread", "\(a.id.uuidString)|\(s)|dock")
        }
    }
    return menu
}
