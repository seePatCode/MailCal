import CoreGraphics
import Foundation

// Used by both programs in the bundle: MailCal (the window, with WebKit) and MailCalIdle
// (what runs while the window is closed). Nothing here may import AppKit or WebKit.

/// What happens to pages that aren't on screen. The raw values are saved, so they stay put;
/// 2 once meant a mode that is gone, and falls back to the default.
enum MemoryMode: Int, CaseIterable {
    case ready = 3, standard = 0, low = 1, none = 4

    var label: String {
        switch self {
        case .ready: return "Keep Every Page Ready"
        case .standard: return "Keep Recent Pages Ready"
        case .low: return "Shrink When the Window Closes"
        case .none: return "Quit When the Window Closes, Still Check Mail"
        }
    }
    var help: String {
        switch self {
        case .ready: return "Fastest. Loads your views ahead and keeps them until macOS runs short of memory."
        case .standard: return "Keeps the view you're in and two recent ones for 15 minutes."
        case .low: return "Uses about 14 MB while closed, with the Dock icon and badge still there."
        case .none: return "Uses nothing while closed. macOS starts a brief check each minute. No Dock badge."
        }
    }
    static var saved: MemoryMode {
        MemoryMode(rawValue: UserDefaults.standard.object(forKey: "memory") as? Int ?? MemoryMode.low.rawValue) ?? .low
    }
    /// Whether everything WebKit holds is let go once the window has been closed a while.
    var small: Bool { self == .low || self == .none }
}

/// How often pages with no cheap feed (chats, Hostinger mail) are opened to be counted: often
/// while you are at the Mac, seldom once you leave, and not at all behind a locked screen.
/// Nil means not now. The first check after you return is due at once.
func pageCheckInterval(idle: TimeInterval = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!),
                       locked: Bool = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false) -> TimeInterval? {
    if locked { return nil }
    return idle < 300 ? 300 : 900
}

/// How much memory macOS says is still free, 0 to 100.
func freeMemory() -> Int {
    var level: Int32 = 0, size = MemoryLayout<Int32>.size
    return sysctlbyname("kern.memorystatus_level", &level, &size, nil, 0) == 0 ? Int(level) : 0
}

/// Refuses every redirect, so a request that carries a profile's cookies can never be
/// bounced to a different address than the one it was checked against.
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The one session the app itself makes requests with (account photos and, outside
/// Standard memory mode, Gmail's unread feed). It keeps no cookies or cache of its own.
let quietSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCache = nil
    return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
}()

/// The cookies a browser would send to `url`: matching host, path and expiry.
func cookies(_ all: [HTTPCookie], for url: URL) -> [HTTPCookie] {
    guard url.scheme == "https", let host = url.host?.lowercased() else { return [] }
    let path = url.path.isEmpty ? "/" : url.path
    return all.filter { cookie in
        let domain = cookie.domain.lowercased()
        let hostMatches = domain.hasPrefix(".")
            ? (host == String(domain.dropFirst()) || host.hasSuffix(domain))
            : host == domain  // a host-only cookie goes to exactly that host
        let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
        let pathMatches = path == cookiePath || path.hasPrefix(cookiePath.hasSuffix("/") ? cookiePath : cookiePath + "/")
        let alive = cookie.expiresDate.map { $0 > Date() } ?? true
        return hostMatches && pathMatches && alive
    }
}

/// Reads the cookie file WebKit keeps for a profile, so the feed can be asked without
/// starting WebKit. Read only: nothing is copied elsewhere. Anything malformed yields
/// fewer cookies, never a crash; the caller then falls back to WebKit.
func parseCookieFile(_ data: Data) -> [HTTPCookie] {
    let b = [UInt8](data)
    func int(_ at: Int, big: Bool = false) -> Int? {
        guard at >= 0, at <= b.count - 4 else { return nil }
        let v = (0..<4).reduce(UInt32(0)) { $0 | UInt32(b[at + $1]) << UInt32(8 * (big ? 3 - $1 : $1)) }
        return Int(v)
    }
    func text(_ at: Int, limit: Int) -> String? {
        guard at >= 0, at < limit, limit <= b.count, let end = b[at..<limit].firstIndex(of: 0) else { return nil }
        return String(bytes: b[at..<end], encoding: .utf8)
    }
    guard b.starts(with: Array("cook".utf8)), let pages = int(4, big: true), pages <= b.count / 4 else { return [] }
    var found: [HTTPCookie] = []
    var page = 8 + 4 * pages
    for p in 0..<pages {
        guard let size = int(8 + 4 * p, big: true), page + size <= b.count, let count = int(page + 4),
              count <= size / 4 else { return found }
        for c in 0..<count {
            guard let offset = int(page + 8 + 4 * c) else { continue }
            let at = page + offset
            guard let length = int(at), length >= 56, at + length <= page + size, let flags = int(at + 8),
                  let domainAt = int(at + 16), let nameAt = int(at + 20), let pathAt = int(at + 24), let valueAt = int(at + 28),
                  let domain = text(at + domainAt, limit: at + length), let name = text(at + nameAt, limit: at + length),
                  let path = text(at + pathAt, limit: at + length), let value = text(at + valueAt, limit: at + length) else { continue }
            let bits = (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[at + 40 + $1]) << UInt64(8 * $1) }
            let expiry = Double(bitPattern: bits)
            var fields: [HTTPCookiePropertyKey: Any] = [.domain: domain, .name: name, .path: path, .value: value]
            if expiry.isFinite, expiry > 0 { fields[.expires] = Date(timeIntervalSinceReferenceDate: expiry) }
            if flags & 1 != 0 { fields[.secure] = "TRUE" }
            if let cookie = HTTPCookie(properties: fields) { found.append(cookie) }
        }
        page += size
    }
    return found
}

func gmailFeedURL(whole: Bool) -> URL {
    URL(string: "https://mail.google.com/mail/u/0/feed/atom" + (whole ? "" : "/%5Esq_ig_i_personal"))!
}

/// Asks Gmail's unread feed directly. Reports 0 when nothing could be asked or answered.
func fetchGmailFeed(_ id: UUID, whole: Bool, done: @escaping (Int, String) -> Void) {
    let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/WebKit/local.mailcal/WebsiteDataStore/\(id.uuidString.lowercased())/Cookies/Cookies.binarycookies")
    let url = gmailFeedURL(whole: whole)
    let sent = cookies((try? Data(contentsOf: file)).map(parseCookieFile) ?? [], for: url)
    guard !sent.isEmpty else { return done(302, "") }  // nothing to sign in with; WebKit has the last word
    var request = URLRequest(url: url, timeoutInterval: 20)
    for (field, value) in HTTPCookie.requestHeaderFields(with: sent) { request.setValue(value, forHTTPHeaderField: field) }
    quietSession.dataTask(with: request) { data, response, _ in
        let http = response as? HTTPURLResponse
        guard let http, let data, data.count <= 5_000_000 else { return done(0, "") }
        let isXML = (http.mimeType ?? "").lowercased().contains("xml")
        done(http.statusCode == 200 && !isXML ? 415 : http.statusCode, String(decoding: data, as: UTF8.self))
    }.resume()
}

/// The text inside the first `<tag>…</tag>` in a piece of XML, with entities decoded.
func xmlText(_ tag: String, in xml: String) -> String? {
    guard let open = xml.range(of: "<\(tag)>"),
          let close = xml.range(of: "</\(tag)>", range: open.upperBound..<xml.endIndex) else { return nil }
    var text = String(xml[open.upperBound..<close.lowerBound])
    for (entity, character) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&amp;", "&")] {
        text = text.replacingOccurrences(of: entity, with: character)
    }
    return text
}

struct FeedEntry: Codable, Equatable { var id: String, from: String, subject: String }

/// The unread total and entries in a Gmail feed, or nil if this isn't one.
func parseFeed(_ xml: String) -> (count: Int, entries: [FeedEntry])? {
    guard let count = xmlText("fullcount", in: xml).flatMap({ Int($0) }), count >= 0 else { return nil }
    return (count, xml.components(separatedBy: "<entry>").dropFirst().compactMap { entry in
        xmlText("id", in: entry).map {
            FeedEntry(id: $0, from: xmlText("name", in: entry) ?? "New mail", subject: xmlText("title", in: entry) ?? "")
        }
    })
}

/// The unread mail the Dock menu lists: senders and subjects from the last feed, per profile.
/// Kept in a file only this user can read, and removed with the profile or its sign-in.
enum UnreadList {
    static var file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MailCal/unread.json")

    static func load() -> [String: [FeedEntry]] {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [FeedEntry]].self, from: $0) } ?? [:]
    }

    static func set(_ entries: [FeedEntry], for id: String) {
        var all = load()
        let kept = entries.prefix(6).map { FeedEntry(id: $0.id, from: String($0.from.prefix(80)), subject: String($0.subject.prefix(160))) }
        guard all[id] ?? [] != kept else { return }
        all[id] = kept.isEmpty ? nil : kept
        guard let data = try? JSONEncoder().encode(all) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let draft = file.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: draft)
        guard FileManager.default.createFile(atPath: draft.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        rename(draft.path, file.path)
    }
}

// Each account backs off independently. Healthy feeds still run on every tick.
struct FeedRetry: Codable {
    private(set) var delay: TimeInterval = 60
    private(set) var due = Date.distantPast

    mutating func failed(at now: Date) {
        delay = min(delay * 2, 900)
        due = now.addingTimeInterval(delay)
    }
}

/// What the two programs hand each other, so counts and already-announced mail survive
/// the window closing and opening. Holds no addresses, subjects or cookies.
struct Handoff: Codable {
    struct Account: Codable {
        var id: UUID
        var google: Bool
        var name: String?      // shown in notifications when there are several profiles
        var hidden: Bool       // leave its mail out of the badge
        var opened: Bool
        var chats: [Int]       // services checked by opening their page briefly
        var muted: [Int]?      // services that post no notifications
    }
    var accounts: [Account] = []
    var background = true
    var sound = true
    var counts: [String: Int] = [:]          // by view key, "<profile>/<service>"
    var seen: [String: Set<String>] = [:]    // feed entries already known, per profile
    var retries: [String: FeedRetry] = [:]
    var strikes: [String: Int] = [:]
    var unsupported: Set<String> = []
    var signedOut: Set<String> = []
    var lastBurst: [String: Date] = [:]
    var missed: Set<String>?                 // views whose last check read nothing

    var badge: Int {
        accounts.reduce(0) { sum, a in
            sum + (a.hidden ? 0 : counts["\(a.id.uuidString)/0"] ?? 0)
                + a.chats.reduce(0) { $0 + (counts["\(a.id.uuidString)/\($1)"] ?? 0) }
        }
    }

    /// Whether the view a notification comes from has its notifications turned off. Ids start
    /// "<profile>|<service>|"; anything else, such as the test notification, always shows.
    func silenced(_ nid: String) -> Bool {
        let parts = nid.split(separator: "|")
        guard parts.count >= 3, let s = Int(parts[1]) else { return false }
        return accounts.first { $0.id.uuidString == parts[0] }?.muted?.contains(s) == true
    }

    static func load() -> Handoff? {
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
        return UserDefaults.standard.data(forKey: "handoff").flatMap { try? JSONDecoder().decode(Handoff.self, from: $0) }
    }
    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "handoff")
        CFPreferencesAppSynchronize(kCFPreferencesCurrentApplication)
    }

    /// Views with no cheap feed that are due a brief look, longest-waiting first.
    func dueBurst(at now: Date, every: TimeInterval) -> String? {
        var due: [(String, Date)] = []
        for a in accounts where a.opened {
            let id = a.id.uuidString
            var wanted = a.chats
            if !signedOut.contains(id), !a.google || unsupported.contains(id) { wanted.append(0) }
            for s in wanted {
                let last = lastBurst["\(id)/\(s)"] ?? .distantPast
                if now.timeIntervalSince(last) >= every { due.append(("\(id)/\(s)", last)) }
            }
        }
        return due.min { $0.1 < $1.1 }?.0
    }

    /// Takes in one feed answer and returns the mail to announce.
    mutating func feedArrived(_ id: String, status: Int, xml: String, at now: Date) -> [FeedEntry] {
        if status == 0 || status == 408 || status == 429 || status >= 500 {
            retries[id, default: FeedRetry()].failed(at: now)
            return []
        }
        retries[id] = nil
        if (300..<400).contains(status) || status == 401 || status == 403 {
            signedOut.insert(id)
            counts["\(id)/0"] = 0
            UnreadList.set([], for: id)
            return []
        }
        guard status == 200, let feed = parseFeed(xml) else {
            strikes[id, default: 0] += 1
            if strikes[id, default: 0] >= 3 { unsupported.insert(id) }
            return []
        }
        strikes[id] = nil
        counts["\(id)/0"] = min(feed.count, 99_999)
        UnreadList.set(feed.entries, for: id)
        let known = seen[id]
        seen[id] = Set(feed.entries.map(\.id))
        return known.map { known in feed.entries.filter { !known.contains($0.id) } } ?? []
    }
}

/// Replaces this program with the other one in the bundle, keeping the same process, so
/// the Dock icon stays put and every byte the old one held is returned to the system.
func become(_ program: String, _ arguments: [String] = []) {
    let path = Bundle.main.bundlePath + "/Contents/MacOS/" + program
    guard FileManager.default.isExecutableFile(atPath: path) else { return }
    for fd in 3..<getdtablesize() where fcntl(fd, F_GETFD) >= 0 { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
    var argv: [UnsafeMutablePointer<CChar>?] = ([path] + arguments).map { strdup($0) } + [nil]
    execv(path, &argv)
    NSLog("MailCal: couldn't switch to %@ (%d)", program, errno)
    argv.forEach { free($0) }
}
