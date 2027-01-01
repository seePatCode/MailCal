import AppKit
import WebKit
import ServiceManagement
import UserNotifications

// MailCal: a minimal shell around Gmail and Google Calendar.
// One isolated login per profile; anything outside mail/calendar opens in Chrome.

struct Profile: Codable {
    var id: UUID
    var name: String
    var chromeDir: String?  // Chrome profile directory, e.g. "Default" or "Profile 1"
    var messages: Bool?  // show Google Messages (texts) for this profile
    var messenger: Bool?  // show Facebook Messenger, kept in this profile's storage
    var provider: Provider?  // nil means Google, so profiles saved before this existed still load
    var hideUnread: Bool?  // leave this profile's unread mail out of the sidebar, menu and Dock counts
    var muted: [Int]?  // the views (Service raw values) that post no notifications
    var kind: Provider { provider ?? .google }
    /// Messages is Google's, opt-in per profile, and gets its own entry in the sidebar.
    var hasTexts: Bool { kind == .google && messages == true }
    /// The chat services this profile hosts; each is drawn as its own sidebar entry.
    var chats: [Service] { (hasTexts ? [.messages] : []) + (messenger == true ? [.messenger] : []) }
}

/// Which webmail a profile uses.
enum Provider: String, Codable, CaseIterable {
    case google, hostinger

    var label: String { self == .google ? "Gmail" : "Hostinger" }

    /// Hosts that stay inside the app; links to anything else open in Chrome.
    var hosts: Set<String> {
        self == .google ? ["mail.google.com", "calendar.google.com", "messages.google.com", "accounts.google.com"]
                        : ["mail.hostinger.com", "calendar.hostinger.com", "auth.hostinger.com"]
    }

    func host(_ s: Service) -> String {
        if self == .google || s == .messenger { return s.host }
        return s == .calendar ? "calendar.hostinger.com" : "mail.hostinger.com"
    }

    func home(_ s: Service) -> URL {
        URL(string: "https://\(host(s))/\(self == .google && s == .messages ? "web/conversations" : "")")!
    }

    /// The view a URL belongs to, so a calendar link clicked in mail switches views.
    func service(for url: URL) -> Service? {
        if url.host == host(.mail) { return .mail }
        if url.host == host(.calendar) { return .calendar }
        return self == .google && url.host == Service.messages.host ? .messages : nil
    }
}

enum Service: Int {
    case mail, calendar, messages, messenger
    var host: String { ["mail.google.com", "calendar.google.com", "messages.google.com", "www.messenger.com"][rawValue] }
    var label: String { ["Mail", "Calendar", "Messages", "Messenger"][rawValue] }
    var symbol: String { ["envelope.fill", "calendar", "message.fill", "bolt.horizontal.circle.fill"][rawValue] }
    /// Chat services sit in the sidebar as entries of their own, not under a profile.
    var standalone: Bool { self == .messages || self == .messenger }
}

final class Tab: WKWebView {
    var profileID = UUID()
    var service = Service.mail
    var provider = Provider.google
    var lastActive = Date()  // when it was last on screen; idle views get closed
    var checkingIdle = false
    var revealed = false  // has painted something worth showing
    var failure: String?  // why the last load failed, if it did
    var failureCode = 0
    var loadedAt = Date()  // when this page was last loaded or reloaded
    var ready = false  // its main list has been on screen
    var counted: Int?  // the last count this page itself gave
    var labelled = false  // its own unread counter has been read, so its title is no longer needed
    var stale = false  // it may be behind its badge or cut off by sleep, so it is loaded again
    /// Hosts that stay inside this view; links to anything else open in Chrome.
    var hosts: Set<String> { service == .messenger ? [Service.messenger.host] : provider.hosts }
    /// Whether a link stays in this view. Messenger also keeps Facebook's own sign-in and
    /// identity-check pages, which only work in the session that is signing in; any
    /// other Facebook link (a shared post, say) still opens in Chrome.
    func keeps(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        if hosts.contains(host) { return true }
        guard service == .messenger, url.scheme == "https", ["www.facebook.com", "m.facebook.com", "facebook.com"].contains(host) else { return false }
        return ["/checkpoint", "/login", "/two_step_verification", "/two_factor", "/recover", "/auth_platform"]
            .contains { url.path == $0 || url.path.hasPrefix($0 + "/") || url.path.hasPrefix($0 + ".") }
    }
}

/// A hidden, short-lived web view that loads one profile's Gmail unread feed.
final class FeedView: WKWebView {
    var profileID = UUID()
}

/// One loading indicator shared by all profiles. Only the arc moves.
final class LoadingMark: NSView {
    private let portrait = NSImageView(frame: NSRect(x: 11, y: 11, width: 54, height: 54))
    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let badge = NSView(frame: NSRect(x: 48, y: 1, width: 28, height: 28))
    private let glyph = NSImageView(frame: NSRect(x: 7, y: 7, width: 14, height: 14))

    override var intrinsicContentSize: NSSize { NSSize(width: 76, height: 76) }
    override var wantsUpdateLayer: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 76, height: 76))
        wantsLayer = true
        for ring in [track, arc] {
            ring.frame = bounds
            ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 6, dy: 6), transform: nil)
            ring.fillColor = nil
            ring.lineWidth = 2
            ring.lineCap = .round
            layer?.addSublayer(ring)
        }
        arc.strokeEnd = 0.3
        addSubview(portrait)
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 14
        badge.layer?.borderWidth = 2
        glyph.contentTintColor = .white
        glyph.imageScaling = .scaleProportionallyUpOrDown
        badge.addSubview(glyph)
        addSubview(badge)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    override func updateLayer() {
        let accent = NSColor.controlAccentColor
        track.strokeColor = accent.withAlphaComponent(0.15).cgColor
        arc.strokeColor = accent.cgColor
        badge.layer?.backgroundColor = accent.cgColor
        badge.layer?.borderColor = NSColor.windowBackgroundColor.cgColor
    }

    func show(_ image: NSImage, service: Service, reduceMotion: Bool) {
        portrait.image = image
        glyph.image = NSImage(systemSymbolName: service.symbol, accessibilityDescription: nil)
        isHidden = false
        arc.removeAnimation(forKey: "turn")
        guard !reduceMotion else { return }
        let turn = CABasicAnimation(keyPath: "transform.rotation.z")
        turn.byValue = -2 * Double.pi
        turn.duration = 1.4
        turn.repeatCount = .infinity
        arc.add(turn, forKey: "turn")
    }

    func stop() {
        arc.removeAnimation(forKey: "turn")
        portrait.image = nil
        isHidden = true
    }
}

/// A borderless icon button that shows a soft highlight under the pointer.
final class HoverButton: NSButton {
    var isOn = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }

    override func mouseDown(with event: NSEvent) {  // dim while pressed
        alphaValue = 0.55
        super.mouseDown(with: event)
        alphaValue = 1
    }

    override func mouseEntered(with event: NSEvent) { hover(true) }
    override func mouseExited(with event: NSEvent) { hover(false) }

    private func hover(_ on: Bool) {
        guard !isOn else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.1).cgColor : nil
        }
    }
}

extension NSToolbarItem.Identifier {
    static let navigation = NSToolbarItem.Identifier("navigation")
    static let heading = NSToolbarItem.Identifier("heading")
    static let reload = NSToolbarItem.Identifier("reload")
}

func chromeProfiles() -> [(dir: String, name: String)] {
    let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Google/Chrome/Local State")
    guard let data = try? Data(contentsOf: url),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let profile = json["profile"] as? [String: Any],
          let cache = profile["info_cache"] as? [String: Any] else { return [] }
    return cache.compactMap { key, value in
        ((value as? [String: Any])?["name"] as? String).map { (dir: key, name: $0) }
    }.sorted { $0.dir < $1.dir }
}

/// Reads the unread count from wherever each page itself keeps it, or -1 when it can't be told
/// yet. Titles are no substitute: Messenger's leaves chats out, and Hostinger's follows the
/// folder you are in. Used both inside the page and from the app, because the timers of a
/// page nobody can see hardly run.
let countScript = """
function mailcalCount() {
  var all = function (s) { return document.querySelectorAll(s); }, m;
  if (location.host === 'messages.google.com') {
    if (/^.web.(welcome|authentication)/.test(location.pathname)) return 0;
    return all('mws-conversation-list-item').length ? all('mws-conversation-list-item a[data-e2e-is-unread="true"]').length : -1;
  }
  if (location.host === 'www.messenger.com') {
    var links = all('a[aria-label^="Chats"]');
    for (var i = 0; i < links.length; i++) {
      m = /^Chats(?:[^0-9a-z]+([0-9,]+)[+]? unread.*)?$/i.exec(links[i].getAttribute('aria-label').trim());
      // Without a number it means none, but only once the chats themselves are there.
      if (m && (m[1] || all('[role=row]').length)) return m[1] ? parseInt(m[1].replace(/,/g, ''), 10) : 0;
    }
    return document.querySelector('form input[name="pass"]') ? 0 : -1;
  }
  if (location.host === 'mail.hostinger.com') {
    var box = document.querySelector('[data-qa="inbox-unread-count"]'), text = box ? box.textContent.replace(/[,+\\s]/g, '') : '';
    return /^[0-9]+$/.test(text) ? parseInt(text, 10) : -1;
  }
  return -1;
}
"""

/// True when closing or reloading a page would lose nothing: no draft, edited field or playing media.
let cleanScript = """
(() => {
  function clean(doc) {
    if (!doc || !doc.body) return false;
    for (const el of doc.querySelectorAll('textarea, input, [contenteditable]')) {
      if (el.isContentEditable && (el.textContent.trim() || el.querySelector('img,video'))) return false;
      if (el.tagName === 'TEXTAREA' && el.value) return false;
      if (el.tagName !== 'INPUT' || el.type === 'hidden') continue;
      // Gmail writes navigation state to a hidden text input on clean inboxes.
      if (doc === document && location.origin === 'https://mail.google.com' &&
          el.type === 'text' && el.id === 'hist_state' && el.name === 'hist_state' &&
          !el.form && getComputedStyle(el).display === 'none') continue;
      if (['checkbox','radio'].includes(el.type) ? el.checked !== el.defaultChecked :
          el.value !== el.defaultValue || (el.type === 'password' && el.value)) return false;
    }
    for (const select of doc.querySelectorAll('select')) {
      const options = Array.from(select.options);
      const defaults = options.filter(o => o.defaultSelected);
      if (!defaults.length && !select.multiple && select.size <= 1) {
        if (select.selectedIndex > 0) return false;
      } else if (options.some(o => o.selected !== o.defaultSelected)) return false;
    }
    for (const frame of doc.querySelectorAll('iframe')) {
      if (frame.contentDocument && !clean(frame.contentDocument)) return false;
    }
    return Array.from(doc.querySelectorAll('video,audio')).every(v => v.paused);
  }
  return clean(document);
})()
"""

// Runs in every frame before the page's own scripts.
let pageScript = """
(function () {
\(countScript)
  var host = location.host;

  // Passkeys can't work in an embedded web view, so report them as unavailable and
  // Google's sign-in falls back to password + 2-step verification.
  if (host === 'accounts.google.com') {
    try { Object.defineProperty(window, 'PublicKeyCredential', { value: undefined, configurable: true }); } catch (e) {}
    return;
  }

  // Dismiss Google's "Choose Chrome" advert by pressing its own "Don't switch" button.
  // To be sure nothing sent to you can get itself clicked, the button must not be a
  // link, must sit outside any message or event content, and must belong to a small
  // panel that mentions Chrome.
  if (host === 'mail.google.com' || host === 'calendar.google.com' || host === 'ogs.google.com') {
    var tries = 0;
    var timer = setInterval(function () {
      if (++tries > 90) { clearInterval(timer); return; }
      var buttons = document.querySelectorAll('button, [role=button]');
      for (var i = 0; i < buttons.length; i++) {
        var b = buttons[i];
        if (!/^Don.t switch$/.test((b.textContent || '').trim())) continue;
        if (b.closest('a, [role="main"], [role="article"], [role="listitem"], [contenteditable], .a3s')) continue;
        var panel = b.parentElement, promo = false;
        for (var up = 0; panel && up < 6 && !promo; up++, panel = panel.parentElement) {
          var text = panel.textContent || '';
          promo = text.length < 400 && /Chrome/.test(text);
        }
        if (!promo) continue;
        b.click();
        clearInterval(timer);
        return;
      }
    }, 1000);
  }

  // Web notifications don't exist in an embedded web view; forward them to the app.
  var isGoogle = host === 'mail.google.com' || host === 'calendar.google.com';
  var isTexts = host === 'messages.google.com', isChat = isTexts || host === 'www.messenger.com';
  if (!isGoogle && !isChat && host !== 'mail.hostinger.com' && host !== 'calendar.hostinger.com') return;
  var post = function (m) { try { window.webkit.messageHandlers.mailcal.postMessage(m); } catch (e) {} };
  // Report the signed-in account's photo so the app can show it in the sidebar.
  // Google draws it as a plain <img>, an SVG <image> (accounts with a coloured ring),
  // or a CSS background, depending on the account.
  function accountPhoto() {
    if (!isGoogle) {
      // Hostinger shows the mailbox's Gravatar in its toolbar; use it once it has loaded
      // (it stays broken, and is skipped, for an address with no Gravatar).
      // Only the small picture in the page's top toolbar counts, never an image
      // inside a message someone sent.
      var pics = document.querySelectorAll('img[src*="gravatar.com/avatar/"]');
      for (var g = 0; g < pics.length; g++) {
        var r = pics[g].getBoundingClientRect();
        if (pics[g].naturalWidth > 0 && r.top >= 0 && r.top < 90 && r.width <= 48 && r.left > innerWidth / 2) return pics[g].src;
      }
      return '';
    }
    // Some accounts also carry a decorative ring image from gstatic.com in the same
    // link, so only accept images from the hosts Google serves account photos from.
    var isPhoto = function (u) {
      try {
        var h = new URL(u).hostname;
        return u.indexOf('https://') === 0 && (h === 'lh3.google.com' || /(^|[.])googleusercontent[.]com$/.test(h));
      } catch (e) { return false; }
    };
    var candidates = [];
    var link = document.querySelector('a[href*="SignOutOptions"], a[aria-label^="Google Account"]');
    if (link) {
      link.querySelectorAll('img[src], image').forEach(function (el) {
        candidates.push(el.getAttribute('src') || el.getAttribute('href') || el.getAttribute('xlink:href') || '');
      });
      [link].concat(Array.prototype.slice.call(link.querySelectorAll('*'))).forEach(function (el) {
        var m = /url\\(["']?([^"')]+)/.exec(getComputedStyle(el).backgroundImage || '');
        if (m) candidates.push(m[1]);
      });
    }
    var legacy = document.querySelector('img.gbii');
    if (legacy) candidates.push(legacy.getAttribute('src') || '');
    for (var i = 0; i < candidates.length; i++) {
      try {
        var full = new URL(candidates[i], location.href).href;
        if (isPhoto(full)) return full;
      } catch (e) {}
    }
    return '';
  }
  if (window.top === window && isChat) {
    // Count conversations the page marks unread, and tell the app when that changes.
    var lastTexts = -1, iconSent = false;
    var reportIcon = function () {
      var links = document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"]'), best = '', size = 0;
      for (var i = 0; i < links.length; i++) {
        var px = parseInt(links[i].getAttribute('sizes') || '16', 10) || 16;
        if (links[i].href && px > size) { size = px; best = links[i].href; }
      }
      if (best) { iconSent = true; post({ type: 'icon', id: 'icon', url: best }); }
    };
    setInterval(function () {
      if (!iconSent) reportIcon();
      var n = mailcalCount();
      if (n >= 0 && n !== lastTexts) { lastTexts = n; post({ type: 'texts', id: 'texts', count: n }); }
    }, 3000);
  }
  if (window.top === window && host === 'mail.hostinger.com') {
    var lastBox = -1;
    setInterval(function () {
      var n = mailcalCount();
      if (n >= 0 && n !== lastBox) { lastBox = n; post({ type: 'unread', id: 'unread', count: n }); }
    }, 2000);
  }
  if (window.top === window && host === 'mail.google.com') {
    // The page title only carries the unread count on the inbox list. The Inbox link in
    // the side menu is labelled "Inbox 3 unread" on every view, so read it there too and
    // the count follows along while a message is open.
    var lastInbox = -1, inboxLink = null;
    setInterval(function () {
      // Reuse the live element until Gmail replaces or repurposes its sidebar.
      var selector = 'a[href$="#inbox"][aria-label]';
      var links = inboxLink && inboxLink.isConnected && inboxLink.matches(selector) &&
        /^Inbox(?: [0-9,]+ unread)?$/.test(inboxLink.getAttribute('aria-label').trim())
        ? [inboxLink] : document.querySelectorAll(selector);
      inboxLink = null;
      for (var i = 0; i < links.length; i++) {
        var m = /^Inbox(?: ([0-9,]+) unread)?$/.exec(links[i].getAttribute('aria-label').trim());
        if (!m) continue;
        inboxLink = links[i];
        var n = m[1] ? parseInt(m[1].replace(/,/g, ''), 10) : 0;
        if (!m[1]) {
          // Some layouts keep the number out of the label, in a counter beside the link.
          var row = links[i].closest('.aim') || links[i].parentElement, badge = row && row.querySelector('.bsU');
          var shown = badge ? (badge.textContent || '').replace(/,/g, '').trim() : '';
          if (/^[0-9]+$/.test(shown)) n = parseInt(shown, 10);
        }
        if (n !== lastInbox) { lastInbox = n; post({ type: 'unread', id: 'unread', count: n }); }
        return;
      }
    }, 2000);
  }
  if (window.top === window && !isChat) {
    var looks = 0;
    var lookForPhoto = function () {
      var url = '';
      try { url = accountPhoto(); } catch (e) {}
      if (url) { post({ type: 'avatar', id: 'avatar', url: url }); return; }
      // Check often at first, then keep checking slowly in case you sign in later.
      setTimeout(lookForPhoto, ++looks < 60 ? 2000 : 30000);
    };
    setTimeout(lookForPhoto, 2000);
  }

  var seq = 0, live = {}, order = [];
  function N(title, o) {
    if (!(this instanceof N)) throw new TypeError("Failed to construct 'Notification'");
    o = o || {};
    this.title = String(title);
    this.body = o.body ? String(o.body) : '';
    this.tag = o.tag || '';
    this.data = o.data;
    this.icon = o.icon || '';
    this.onclick = this.onclose = this.onshow = this.onerror = null;
    this._l = {};
    this._id = 'n' + (++seq) + '.' + Date.now();
    live[this._id] = this;
    order.push(this._id);
    if (order.length > 50) delete live[order.shift()];  // don't hold on to old ones forever
    post({ type: 'notify', id: this._id, title: this.title, body: this.body });
    var self = this;
    setTimeout(function () { self._fire('show'); }, 0);
  }
  N.prototype._fire = function (type) {
    var e = new Event(type), self = this;
    try { Object.defineProperty(e, 'target', { value: this }); } catch (_) {}
    var h = this['on' + type];
    if (typeof h === 'function') { try { h.call(this, e); } catch (_) {} }
    (this._l[type] || []).slice().forEach(function (f) { try { f.call(self, e); } catch (_) {} });
  };
  N.prototype.addEventListener = function (t, f) { (this._l[t] = this._l[t] || []).push(f); };
  N.prototype.removeEventListener = function (t, f) {
    this._l[t] = (this._l[t] || []).filter(function (g) { return g !== f; });
  };
  N.prototype.close = function () {
    if (!live[this._id]) return;
    delete live[this._id];
    post({ type: 'close', id: this._id });
    this._fire('close');
  };
  N.permission = 'granted';
  N.requestPermission = function (cb) {
    if (typeof cb === 'function') cb('granted');
    return Promise.resolve('granted');
  };
  try { Object.defineProperty(window, 'Notification', { value: N, writable: true, configurable: true }); }
  catch (e) { window.Notification = N; }
  window.__mailcalClick = function (id) { var n = live[id]; if (n) { n._fire('click'); delete live[id]; } };
  try {
    var query = navigator.permissions && navigator.permissions.query;
    if (query) {
      navigator.permissions.query = function (d) {
        if (d && d.name === 'notifications') {
          return Promise.resolve({ state: 'granted', onchange: null,
            addEventListener: function () {}, removeEventListener: function () {} });
        }
        return query.call(navigator.permissions, d);
      };
    }
  } catch (e) {}
})();
"""

/// A download's suggested name, made safe to show and save: no folders, no leading
/// dots, and none of the invisible characters that can disguise a file's real extension.
func safeFilename(_ suggested: String) -> String {
    var scalars = String.UnicodeScalarView()
    for scalar in (suggested as NSString).lastPathComponent.unicodeScalars {
        let category = scalar.properties.generalCategory
        if category != .control && category != .format { scalars.append(scalar) }
    }
    var name = String(scalars).trimmingCharacters(in: .whitespaces)
    while name.hasPrefix(".") { name.removeFirst() }
    return name.isEmpty ? "download" : name
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
    /// Supplies the right-click menu for a point in this view, if there is one.
    var menuAt: ((NSPoint) -> NSMenu?)?
    override func menu(for event: NSEvent) -> NSMenu? {
        menuAt?(convert(event.locationInWindow, from: nil)) ?? super.menu(for: event)
    }
    /// Takes over presses in this view, when set.
    var pressed: ((NSEvent) -> Void)?
    /// The first press works while another app is in front, as it does on the buttons here.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { pressed != nil }
    override func mouseDown(with event: NSEvent) {
        if let pressed { pressed(event) } else { super.mouseDown(with: event) }
    }
    /// Follows the pointer over this view; nil once it leaves.
    var pointer: ((NSPoint?) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseMoved(with event: NSEvent) { pointer?(convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { pointer?(nil) }
}

/// A highlight behind a sidebar entry. It never takes a press: while it slides it lies over
/// the entry just left, which must open again at once.
final class CardView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// A profile's picture in the sidebar. The sidebar follows its presses itself, so it can
/// be dragged as well as clicked.
final class AvatarButton: NSButton {
    override func mouseDown(with event: NSEvent) {
        withExtendedLifetime(self) { superview?.mouseDown(with: event) }  // a drag rebuilds the sidebar
    }
}

/// Crops whatever `draw` paints into a circle.
func circled(_ draw: @escaping (NSRect) -> Void) -> NSImage {
    NSImage(size: NSSize(width: 80, height: 80), flipped: false) { rect in
        NSBezierPath(ovalIn: rect).addClip()
        draw(rect)
        return true
    }
}

let avatarFolder: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MailCal/avatars")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}()

final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate,
                         WKScriptMessageHandler, UNUserNotificationCenterDelegate, NSSearchFieldDelegate,
                         NSToolbarDelegate {
    var window: NSWindow!
    let container = NSView()
    var store = { (id: UUID) in WKWebsiteDataStore(forIdentifier: id) }  // tests swap in an empty one
    var reloadPage: (Tab) -> Void = { $0.reload() }  // tests only count these
    var posted: ((String) -> Void)?  // tests collect the ids of notifications here instead of posting them
    /// The badge each view's last picture was taken with.
    var framedCounts = UserDefaults.standard.dictionary(forKey: "framedCounts") as? [String: Int] ?? [:]
    let sidebar = NSVisualEffectView()
    let rail = FlippedView()
    let sidebarWidth: CGFloat = 78
    let placeholder = NSStackView()
    let loadingMark = LoadingMark()
    let statusLabel = NSTextField(labelWithString: "")
    let retryButton = NSButton(title: "Try Again", target: nil, action: nil)
    let progressBar = LoadingLine()
    let statusIcon = NSImageView()
    let titleLabel = NSTextField(labelWithString: "")
    let statusDetail = NSTextField(wrappingLabelWithString: "")
    let divider = NSView()
    let railTint = NSView()       // a deeper shade of the same over the sidebar
    var navigation: NSToolbarItemGroup?
    let headerTint = NSView()     // sits behind the toolbar, coloured to match the page
    let selectionCard = CardView()  // slides between profiles in the sidebar
    let findBar = NSView()
    let findGlass = NSVisualEffectView()
    let hoverCard = CardView()      // lights the entry under the pointer
    var hoverPoint: NSPoint?
    var railRows: [(frame: NSRect, selected: Bool, icons: [HoverButton], chat: (Int, Service)?)] = []
    var shownBadges: [String: Int] = [:]  // counts last drawn, by view key
    var shownSelection = ""
    let railScroll = RailScroll()  // lets the sidebar scroll when there are many profiles

    var unreadCounts: [UUID: Int] = [:]
    var textCounts: [String: Int] = [:]       // unread conversations per chat view, by view key
    var chatIcons: [Service: NSImage] = {
        var found: [Service: NSImage] = [:]
        for s in [Service.messages, .messenger] {
            found[s] = NSImage(contentsOf: avatarFolder.appendingPathComponent("\(s.label.lowercased())-icon"))
        }
        return found
    }()
    var chatIconsAsked: Set<Service> = []
    /// Gmail's title counts only the Primary tab when an inbox has category tabs, and so
    /// does the feed check by default. Profiles whose inbox has no tabs, and so counts everything,
    /// are listed here.
    var wholeInboxFeed = Set(UserDefaults.standard.stringArray(forKey: "wholeInboxFeed") ?? [])
    var feedBeside: [UUID: Int] = [:]         // the feed's last total while its inbox is open
    /// Profiles whose feed and inbox page have been seen to agree (saved).
    var trustedFeeds: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "trustedFeeds") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "trustedFeeds") }
    }
    var feedSeen: [UUID: Set<String>] = [:]   // Gmail feed entries already known, per profile
    var feedUnsupported: Set<UUID> = []       // profiles whose Gmail offers no unread feed
    var signedOut: Set<UUID> = []             // profiles the feed found signed out; left alone until opened
    var opened: Set<String> = []              // profiles you have opened at least once (saved)
    var feedViews: [UUID: FeedView] = [:]     // feed checks in flight
    var feedsAsked: Set<UUID> = []            // the same, asked without WebKit
    let idleLimit: TimeInterval = 15 * 60     // a view unseen for this long is closed
    /// Pages with no cheap feed (chats, Hostinger mail) are not kept loaded. Each is
    /// opened out of sight for a short burst every few minutes to read its count.
    let burstLength: TimeInterval = 45
    var lastBurst: [String: Date] = [:]       // by view key
    var bursting: Set<String> = []            // views open only for a check
    var burstSeen: [String: Int] = [:]        // the latest count a burst has read
    var missed: Set<String> = []              // views whose last check read nothing; tried once more soon
    var housekeeping: Timer?
    var pressure: DispatchSourceMemoryPressure?
    var lastInput = Date.distantPast          // your last click or keypress in the page area
    var lastOutside = Date.distantPast        // when a page was last allowed to reach outside the app
    let maxUnread = 99_999                    // counts read from pages are capped, so sums can't overflow
    var hiddenSince: Date?                    // when the window was last found closed or minimised
    var feedRetries: [UUID: FeedRetry] = [:]
    var feedStrikes: [UUID: Int] = [:]        // consecutive unreadable feed answers, per profile
    var inputMonitor: Any?
    var pendingDownloads: [ObjectIdentifier: (temp: URL, final: URL, replacing: Bool)] = [:]
    weak var lastShown: Tab?
    var appearanceObserver: NSKeyValueObservation?
    var sidebarPending = false
    var profileRows: [NSRect] = []  // where each profile is drawn in the sidebar, for right-clicks
    var avatars: [UUID: NSImage] = [:]
    var avatarURLs: [String: String] = [:]
    let profilesMenu = NSMenu(title: "Profiles")
    let findField = NSSearchField()

    var profiles: [Profile] = []
    var current = 0
    var service = Service.mail
    var zoom: CGFloat = 1
    var tabs: [String: Tab] = [:]
    var observers: [String: NSKeyValueObservation] = [:]
    var notificationFrames: [String: WKFrameInfo] = [:]
    var pendingMailto: URL?
    var pendingNotification: String?
    var memory = MemoryMode.saved
    let checkAgent = SMAppService.agent(plistName: "local.mailcal.check.plist")
    var frames = Frames()
    var frameView: FrameView?                 // the last picture of a view, over it while it loads
    var messagePreview: MessagePreview?       // one message, over Gmail while it loads
    var edges: [String: NSColor] = [:]        // the colour along the top of each view's page
    var aimedAt: String?                      // the view whose sidebar button the pointer is on
    var early: Set<String> = []               // views loading only because the pointer rested there
    let headStartLimit: TimeInterval = 8
    var shortOfMemory = false                 // macOS has asked for memory back lately
    let idleGrace: TimeInterval = 30          // how long a closed window waits before MailCal shrinks
    var answered: ((String) -> Void)?         // set when this process exists only to run one check
    var countOnly: WKContentRuleList?         // leaves out pictures and fonts when only a count is wanted

    var backgroundCheck: Bool {
        get { UserDefaults.standard.object(forKey: "background") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "background") }
    }

    /// Whether a notification plays the alert sound. Off, the banners still appear.
    var notificationSound: Bool {
        get { UserDefaults.standard.object(forKey: "sound") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sound") }
    }

    // MARK: Launch

    func applicationDidFinishLaunching(_ note: Notification) {
        UNUserNotificationCenter.current().delegate = self
        loadState()
        restoreHandoff()
        if memory == .none, backgroundCheck, checkAgent.status != .enabled { try? checkAgent.register() }
        buildWindow()
        applyAppearance()
        openWindow()
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyAppearance() }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) {
            [weak self] _ in self?.scheduleSidebar()
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) {
            [weak self] _ in
            // Its view may have been closed while the window was minimised or closed.
            self?.hiddenSince = nil
            if let self, self.currentTab == nil { self.show() }
            if let self, let tab = self.currentTab { self.refreshIfStale(tab) }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) {
            [weak self] _ in
            guard let self else { return }
            if let tab = self.currentTab { self.picture(tab) }
            guard self.memory.small else { return }
            self.hiddenSince = Date()
            // The idle program announces mail too, so ask before it needs to.
            if self.backgroundCheck { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in } }
            // Close what can be closed, then give the page checks a moment to answer.
            DispatchQueue.main.asyncAfter(deadline: .now() + self.idleGrace + 1) { self.trimViews() }
            DispatchQueue.main.asyncAfter(deadline: .now() + self.idleGrace + 4) { self.shrinkIfIdle() }
        }
        // A page's connection doesn't survive sleep, and the page doesn't always notice.
        // Once the network is likely back, have the open views loaded again.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self?.afterWake() }
        }
        // Remember when you last clicked or typed, so pages can only open things in
        // Chrome or start an email as a result of something you just did.
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyDown]) {
            [weak self] event in
            // Count only input aimed at the page itself, not the sidebar or toolbar.
            if let self, event.window === self.window,
               event.type == .keyDown || self.container.frame.contains(event.locationInWindow) {
                self.lastInput = Date()
            }
            return event
        }
        // Finish deleting the stored sign-in of any profile removed earlier.
        for pending in UserDefaults.standard.stringArray(forKey: "pendingStoreDeletions") ?? [] {
            if let id = UUID(uuidString: pending), !profiles.contains(where: { $0.id == id }) { deleteStore(id) }
        }
        housekeeping = Timer.scheduledTimer(timeInterval: 60, target: self, selector: #selector(housekeep),
                                            userInfo: nil, repeats: true)
        housekeeping?.tolerance = 5
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            self?.shortOfMemory = true
            self?.trimViews(underPressure: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 300) { self?.shortOfMemory = false }
        }
        pressure = source
        source.resume()
        buildMenu()
        refreshProfileUI()
        refreshUnread()  // the Dock badge, when counts were handed over
        show()
        NSApp.activate(ignoringOtherApps: true)
        if let url = pendingMailto {
            pendingMailto = nil
            compose(url)
        }
        if let id = pendingNotification {
            pendingNotification = nil
            openNotification(id)
        }
        housekeep()
    }

    /// However MailCal quits, the checks macOS runs afterwards start from the current state.
    func applicationWillTerminate(_ note: Notification) {
        if memory == .none, answered == nil { handoff().save() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        if currentTab == nil { show() }  // its view was closed while the window was away
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "mailto" { compose(url) }
    }

    // MARK: State

    func loadState() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "profiles"), let saved = try? JSONDecoder().decode([Profile].self, from: data), !saved.isEmpty {
            profiles = saved
        } else {
            // First run: mirror the Chrome profiles so links land in the matching one.
            profiles = chromeProfiles().map { Profile(id: UUID(), name: $0.name, chromeDir: $0.dir) }
            if profiles.isEmpty { profiles = [Profile(id: UUID(), name: "Personal", chromeDir: nil)] }
        }
        current = min(max(d.integer(forKey: "current"), 0), profiles.count - 1)
        service = Service(rawValue: d.integer(forKey: "service")) ?? .mail
        let z = d.double(forKey: "zoom")
        zoom = z > 0 ? z : 1
        loadAvatars()
        if let saved = d.stringArray(forKey: "opened") {
            opened = Set(saved)
        } else {
            // Upgrading from a version that didn't track this: a cached account photo
            // means the profile has been opened and signed in before.
            opened = Set(profiles.filter { avatars[$0.id] != nil }.map(\.id.uuidString))
            d.set(Array(opened), forKey: "opened")
        }
    }

    func saveState() {
        let d = UserDefaults.standard
        d.set(try? JSONEncoder().encode(profiles), forKey: "profiles")
        d.set(current, forKey: "current")
        d.set(service.rawValue, forKey: "service")
        d.set(Double(zoom), forKey: "zoom")
    }

    // MARK: Window and menus

    func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.center()
        window.setFrameAutosaveName("MailCalMain")
        window.minSize = NSSize(width: 720, height: 460)

        // A compact unified toolbar, with the sidebar running the full height beneath it.
        let toolbar = NSToolbar(identifier: "MailCalToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unifiedCompact
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden  // drawn in the toolbar instead
        for change in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(forName: change, object: window, queue: .main) { [weak self] _ in self?.updateTitle() }
        }
        window.titlebarSeparatorStyle = .none

        let root = NSView()
        window.contentView = root
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        divider.wantsLayer = true  // a plain view: a separator NSBox would dictate the window's height
        headerTint.wantsLayer = true
        for view in [sidebar, divider, headerTint, container] {
            view.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(view)
        }
        railScroll.drawsBackground = false
        railScroll.hasVerticalScroller = false
        railScroll.automaticallyAdjustsContentInsets = false
        railScroll.documentView = rail
        rail.menuAt = { [unowned self] point in self.profileMenu(at: point) }
        rail.pressed = { [unowned self] event in self.pressRail(event) }
        rail.pointer = { [unowned self] point in self.pointer(at: point) }
        railScroll.translatesAutoresizingMaskIntoConstraints = false
        railTint.wantsLayer = true
        railTint.frame = sidebar.bounds
        railTint.autoresizingMask = [.width, .height]
        sidebar.addSubview(railTint)
        sidebar.addSubview(railScroll)
        container.wantsLayer = true

        // Shown behind a page until it has something to display, or if it fails to load.
        statusLabel.alignment = .center
        statusLabel.lineBreakMode = .byTruncatingTail
        retryButton.bezelStyle = .rounded
        retryButton.target = self
        retryButton.action = #selector(retry)
        placeholder.orientation = .vertical
        placeholder.alignment = .centerX
        placeholder.spacing = 12
        retryButton.controlSize = .large
        retryButton.bezelColor = .controlAccentColor
        statusIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 34, weight: .light)
        statusIcon.contentTintColor = .tertiaryLabelColor
        statusDetail.alignment = .center
        statusDetail.isSelectable = false
        statusDetail.font = .systemFont(ofSize: 13)
        statusDetail.textColor = .secondaryLabelColor
        statusDetail.preferredMaxLayoutWidth = 320
        [statusIcon, loadingMark, statusLabel, statusDetail, retryButton].forEach(placeholder.addArrangedSubview)
        placeholder.setCustomSpacing(14, after: statusIcon)
        placeholder.setCustomSpacing(5, after: statusLabel)
        placeholder.setCustomSpacing(18, after: statusDetail)
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(placeholder)

        progressBar.wantsLayer = true
        progressBar.isHidden = true
        progressBar.autoresizingMask = [.minYMargin]
        container.addSubview(progressBar)

        var constraints = [
            sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            sidebar.topAnchor.constraint(equalTo: root.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: sidebarWidth),
            railScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            railScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            railScroll.topAnchor.constraint(equalTo: sidebar.topAnchor),
            railScroll.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.topAnchor.constraint(equalTo: root.topAnchor),
            divider.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            container.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            headerTint.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            headerTint.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            headerTint.topAnchor.constraint(equalTo: root.topAnchor),
            headerTint.bottomAnchor.constraint(equalTo: container.topAnchor),
            placeholder.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            placeholder.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
        ]
        // Web content starts below the toolbar; only the sidebar runs under it.
        if let guide = window.contentLayoutGuide as? NSLayoutGuide {
            constraints.append(container.topAnchor.constraint(equalTo: guide.topAnchor))
        } else {
            constraints.append(container.topAnchor.constraint(equalTo: root.topAnchor, constant: 38))
        }
        NSLayoutConstraint.activate(constraints)
        root.layoutSubtreeIfNeeded()

        findField.placeholderString = "Find on page"
        findField.sendsWholeSearchString = true
        findField.target = self
        findField.action = #selector(findNext)
        findField.delegate = self

        // Find on page: a rounded, translucent bar that floats over the page's top-right corner.
        let barSize = NSSize(width: 332, height: 40)
        findGlass.frame = NSRect(origin: .zero, size: barSize)
        findGlass.material = .popover
        findGlass.blendingMode = .withinWindow
        findGlass.state = .active
        findGlass.wantsLayer = true
        findGlass.layer?.cornerRadius = 10
        findGlass.layer?.cornerCurve = .continuous
        findGlass.layer?.masksToBounds = true
        findGlass.layer?.borderWidth = 0.5
        findField.frame = NSRect(x: 8, y: 7, width: 204, height: 26)
        findGlass.addSubview(findField)
        for (index, spec) in [("chevron.up", #selector(findPrevious), "Previous match"),
                              ("chevron.down", #selector(findNext), "Next match")].enumerated() {
            guard let image = NSImage(systemSymbolName: spec.0, accessibilityDescription: spec.2) else { continue }
            let step = HoverButton(image: image, target: self, action: spec.1)
            step.isBordered = false
            step.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            step.contentTintColor = .secondaryLabelColor
            step.frame = NSRect(x: 218 + CGFloat(index) * 30, y: 8, width: 26, height: 24)
            step.toolTip = spec.2
            step.wantsLayer = true
            step.layer?.cornerRadius = 6
            findGlass.addSubview(step)
        }
        let done = NSButton(title: "Done", target: self, action: #selector(closeFind))
        done.isBordered = false
        done.font = .systemFont(ofSize: 12, weight: .medium)
        done.contentTintColor = .controlAccentColor
        done.frame = NSRect(x: 280, y: 8, width: 46, height: 24)
        findGlass.addSubview(done)

        let shadow = NSShadow()
        shadow.shadowBlurRadius = 14
        shadow.shadowOffset = NSSize(width: 0, height: -4)
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        findBar.frame = NSRect(origin: .zero, size: barSize)
        findBar.wantsLayer = true
        findBar.shadow = shadow
        findBar.addSubview(findGlass)
        findBar.isHidden = true
        findBar.autoresizingMask = [.minXMargin, .minYMargin]

        for card in [selectionCard, hoverCard] {
            card.wantsLayer = true
            card.layer?.cornerRadius = 12
            card.layer?.cornerCurve = .continuous
        }
        hoverCard.alphaValue = 0
    }

    func item(_ title: String, _ action: Selector?, _ key: String = "",
              mods: NSEvent.ModifierFlags = .command, mine: Bool = true, tag: Int = 0) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.tag = tag
        if mine { i.target = self }
        return i
    }

    func buildMenu() {
        let main = NSMenu()
        func add(_ menu: NSMenu) {
            let holder = NSMenuItem()
            holder.submenu = menu
            main.addItem(holder)
        }

        let app = NSMenu()
        app.addItem(item("Make MailCal the Default Mail App", #selector(makeDefaultMailApp)))
        app.addItem(item("Send Test Notification", #selector(testNotification)))
        let sound = item("Play Notification Sound", #selector(toggleSound(_:)))
        sound.state = notificationSound ? .on : .off
        app.addItem(sound)
        let memoryItem = NSMenuItem(title: "Memory Use", action: nil, keyEquivalent: "")
        let modes = NSMenu()
        for mode in MemoryMode.allCases {
            let entry = item(mode.label, #selector(setMemory(_:)), tag: mode.rawValue)
            entry.state = mode == memory ? .on : .off
            entry.toolTip = mode.help
            modes.addItem(entry)
        }
        memoryItem.submenu = modes
        app.addItem(memoryItem)
        let pictures = item("Show Last View While Loading", #selector(togglePictures(_:)))
        pictures.state = frames.on ? .on : .off
        app.addItem(pictures)
        app.addItem(.separator())
        app.addItem(item("Hide MailCal", #selector(NSApplication.hide(_:)), "h", mine: false))
        app.addItem(item("Quit MailCal", #selector(NSApplication.terminate(_:)), "q", mine: false))
        add(app)

        let edit = NSMenu(title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z", mine: false))
        edit.addItem(item("Redo", Selector(("redo:")), "z", mods: [.command, .shift], mine: false))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x", mine: false))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c", mine: false))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v", mine: false))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a", mine: false))
        edit.addItem(.separator())
        edit.addItem(item("Find…", #selector(showFind), "f"))
        edit.addItem(item("Find Next", #selector(findNext), "g"))
        edit.addItem(item("Find Previous", #selector(findPrevious), "g", mods: [.command, .shift]))
        add(edit)

        let view = NSMenu(title: "View")
        view.addItem(item("Mail", #selector(pickService(_:)), "1", tag: 0))
        view.addItem(item("Calendar", #selector(pickService(_:)), "2", tag: 1))
        view.addItem(item("Messages", #selector(pickService(_:)), "3", tag: 2))
        view.addItem(item("Messenger", #selector(pickService(_:)), "4", tag: 3))
        view.addItem(.separator())
        view.addItem(item("Reload", #selector(reload), "r"))
        view.addItem(item("Back", #selector(back), "["))
        view.addItem(item("Forward", #selector(forward), "]"))
        view.addItem(.separator())
        view.addItem(item("Actual Size", #selector(zoomReset), "0"))
        view.addItem(item("Zoom In", #selector(zoomIn), "="))
        let plus = item("Zoom In", #selector(zoomIn), "+")
        plus.isHidden = true
        plus.allowsKeyEquivalentWhenHidden = true
        view.addItem(plus)
        view.addItem(item("Zoom Out", #selector(zoomOut), "-"))
        add(view)

        add(profilesMenu)

        let win = NSMenu(title: "Window")
        win.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", mine: false))
        win.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w", mine: false))
        add(win)

        NSApp.mainMenu = main
        NSApp.windowsMenu = win
    }

    func unread(_ p: Profile) -> Int { p.hideUnread == true ? 0 : unreadCounts[p.id] ?? 0 }

    func profileLabel(_ p: Profile) -> String {
        let n = unread(p)
        return n > 0 ? "\(p.name) (\(n))" : p.name
    }

    // MARK: Sidebar

    func scheduleSidebar() {
        guard !sidebarPending else { return }
        sidebarPending = true
        DispatchQueue.main.async {
            self.sidebarPending = false
            self.rebuildSidebar()
        }
    }

    func avatarImage(_ p: Profile, index: Int) -> NSImage {
        if let photo = avatars[p.id] { return photo }
        let colors: [NSColor] = [.systemBlue, .systemPurple, .systemTeal, .systemOrange, .systemPink, .systemGreen]
        let color = colors[index % colors.count]
        let letter = String(p.name.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
        return circled { rect in
            let light = color.blended(withFraction: 0.28, of: .white) ?? color, deep = color.blended(withFraction: 0.14, of: .black) ?? color
            NSGradient(starting: deep, ending: light)?.draw(in: rect, angle: 90)
            let plain = NSFont.systemFont(ofSize: 38, weight: .semibold)
            let text = NSAttributedString(string: letter, attributes: [
                .font: plain.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 38) } ?? plain,
                .foregroundColor: NSColor.white])
            let size = text.size()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
        }
    }

    func rebuildSidebar() {
        rail.subviews.filter { $0 !== selectionCard && $0 !== hoverCard }.forEach { $0.removeFromSuperview() }
        for card in [hoverCard, selectionCard] where card.superview == nil { rail.addSubview(card) }
        railRows = []
        // The picture you have just picked settles into place.
        let picked = key(profiles[current], service.standalone ? service : .mail)
        let justPicked = !shownSelection.isEmpty && shownSelection != picked && window.isVisible
        shownSelection = picked
        let w = sidebarWidth
        // Start below the traffic lights, which sit over the top of the sidebar.
        let chrome = (window.contentView?.bounds.height ?? 0) - window.contentLayoutRect.height
        var y = max(chrome, 28) + 8
        profileRows = profiles.indices.map { NSRect(x: 0, y: y + CGFloat($0) * 106, width: w, height: 106) }
        sidebar.effectiveAppearance.performAsCurrentDrawingAppearance {
            for (i, p) in profiles.enumerated() {
                let selected = i == current && !service.standalone
                let place = NSRect(x: 6, y: y, width: w - 12, height: 100)
                if selected { glideSelection(to: place) }

                let avatar = AvatarButton(image: avatarImage(p, index: i), target: self, action: #selector(pickProfileButton(_:)))
                avatar.tag = i
                avatar.isBordered = false
                avatar.imageScaling = .scaleProportionallyUpOrDown
                avatar.frame = NSRect(x: (w - 36) / 2, y: y + 10, width: 36, height: 36)
                avatar.toolTip = p.name
                avatar.wantsLayer = true
                avatar.layer?.cornerRadius = 18
                avatar.layer?.masksToBounds = true
                avatar.layer?.borderWidth = 0.5
                avatar.layer?.borderColor = NSColor.separatorColor.cgColor
                rail.addSubview(avatar)

                if selected, justPicked { spring(avatar, from: 0.88) }

                let name = nameLabel(p.name, selected: selected, frame: NSRect(x: 3, y: y + 50, width: w - 6, height: 14))
                name.toolTip = p.name
                rail.addSubview(name)
                addBadge(unread(p), over: avatar, key: key(p, .mail))

                var icons: [HoverButton] = []
                let bw: CGFloat = 28, gap: CGFloat = 4, left = (w - 60) / 2
                for (n, s) in [Service.mail, .calendar].enumerated() {
                    guard let image = NSImage(systemSymbolName: s.symbol, accessibilityDescription: s.label) else { continue }
                    let on = selected && s == service
                    let button = HoverButton(image: image, target: self, action: #selector(pickTab(_:)))
                    button.tag = i * 4 + s.rawValue
                    button.sendAction(on: .leftMouseDown)  // switch on the press, not the release
                    button.isBordered = false
                    button.isOn = on
                    button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
                    button.contentTintColor = .labelColor  // the rest are quietened below
                    button.frame = NSRect(x: left + CGFloat(n) * (bw + gap), y: y + 69, width: bw, height: 24)
                    button.toolTip = "\(p.name) — \(s.label)"
                    button.wantsLayer = true
                    button.layer?.cornerRadius = 7
                    button.layer?.cornerCurve = .continuous
                    button.layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.14).cgColor : nil
                    rail.addSubview(button)
                    icons.append(button)
                }
                railRows.append((place, selected, icons, nil))
                y += 106
            }
            // Text messages get an entry of their own, with their own count.
            let chatting = profiles.enumerated().flatMap { entry in entry.element.chats.map { (entry.offset, entry.element, $0) } }
            if !chatting.isEmpty {
                let line = NSView(frame: NSRect(x: (w - 24) / 2, y: y + 4, width: 24, height: 1))
                line.wantsLayer = true
                line.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.13).cgColor
                rail.addSubview(line)
                y += 10
            }
            for (i, p, chat) in chatting {
                let selected = i == current && service == chat
                let shared = chatting.filter { $0.2 == chat }.count > 1
                let place = NSRect(x: 6, y: y, width: w - 12, height: 70)
                if selected { glideSelection(to: place) }
                railRows.append((place, selected, [], (i, chat)))
                let title = shared ? "\(p.name) — \(chat.label)" : chat.label
                if let image = chatIcons[chat] ?? NSImage(systemSymbolName: chat.symbol, accessibilityDescription: title) {
                    let bubble = NSButton(image: image, target: self, action: #selector(pickTab(_:)))
                    bubble.imageScaling = .scaleProportionallyUpOrDown
                    bubble.tag = i * 4 + chat.rawValue
                    bubble.sendAction(on: .leftMouseDown)
                    bubble.isBordered = false
                    bubble.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .medium)
                    bubble.contentTintColor = .white
                    bubble.frame = NSRect(x: (w - 36) / 2, y: y + 10, width: 36, height: 36)
                    bubble.toolTip = title
                    bubble.wantsLayer = true
                    bubble.layer?.cornerRadius = 18
                    bubble.layer?.backgroundColor = chatIcons[chat] != nil ? nil
                        : (chat == .messages ? NSColor.systemGreen : NSColor.systemBlue).cgColor
                    rail.addSubview(bubble)
                    addBadge(textCounts[key(p, chat)] ?? 0, over: bubble, key: key(p, chat))
                    if selected, justPicked { spring(bubble, from: 0.88) }
                }
                let name = nameLabel(shared ? p.name : chat.label, selected: selected, frame: NSRect(x: 3, y: y + 50, width: w - 6, height: 14))
                name.toolTip = title
                rail.addSubview(name)
                y += 76
            }
            if let plus = NSImage(systemSymbolName: "plus", accessibilityDescription: "Add Profile") {
                let add = HoverButton(image: plus, target: self, action: #selector(addProfile))
                add.isBordered = false
                add.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
                add.contentTintColor = .secondaryLabelColor
                add.frame = NSRect(x: (w - 30) / 2, y: y + 2, width: 30, height: 30)
                add.toolTip = "Add Profile"
                add.wantsLayer = true
                add.layer?.cornerRadius = 15
                rail.addSubview(add)
            }
        }
        // Tall enough to scroll when there are more profiles than fit in the window.
        rail.frame = NSRect(x: 0, y: 0, width: w, height: max(y + 44, railScroll.contentSize.height))
        railScroll.topRoom = max(chrome, 28)
        railScroll.updateFade()
        hoverRow(at: hoverPoint)
    }

    /// A tick for whether one view of one profile posts notifications.
    func alertItem(_ title: String, _ i: Int, _ s: Service) -> NSMenuItem {
        let entry = item(title, #selector(toggleAlerts(_:)))
        entry.representedObject = [i, s.rawValue]
        entry.state = profiles[i].muted?.contains(s.rawValue) == true ? .off : .on
        return entry
    }

    /// The right-click menu for the profile or chat drawn at a point in the sidebar.
    func profileMenu(at point: NSPoint) -> NSMenu? {
        let menu = NSMenu()
        if let (i, chat) = railRows.first(where: { $0.frame.contains(point) })?.chat {
            menu.addItem(alertItem("Show Notifications", i, chat))
            return menu
        }
        guard let i = profileRows.firstIndex(where: { $0.contains(point) }), profiles.indices.contains(i) else { return nil }
        let counting = item("Show Unread Count", #selector(toggleUnread(_:)))
        counting.state = profiles[i].hideUnread == true ? .off : .on
        let links = NSMenuItem(title: "Links Open In", action: nil, keyEquivalent: "")
        let choices = NSMenu()
        let chrome = chromeProfiles()
        let saved = profiles[i].chromeDir
        for (dir, title) in [(String?.none, "Last-Used Chrome Window")] + chrome.map({ (Optional($0.dir), $0.name) }) {
            let choice = item(title, #selector(setLinkProfile(_:)))
            choice.representedObject = [i, dir ?? ""] as [Any]
            choice.state = saved == dir ? .on : .off
            choices.addItem(choice)
        }
        if let saved, !chrome.isEmpty, !chrome.contains(where: { $0.dir == saved }) {
            let missing = item("\(saved) (no longer in Chrome)", nil)
            missing.state = .on
            missing.isEnabled = false
            choices.addItem(missing)
        }
        links.submenu = choices
        for entry in [counting, links, .separator(), item("Rename…", #selector(renameProfile(_:))), item("Remove…", #selector(removeProfile(_:)))] {
            if entry !== links { entry.representedObject = i }
            menu.addItem(entry)
        }
        menu.insertItem(alertItem("Show Mail Notifications", i, .mail), at: 1)
        menu.insertItem(alertItem("Show Calendar Notifications", i, .calendar), at: 2)
        return menu
    }

    /// Every press in the sidebar that isn't on a button of its own. The whole of an entry
    /// opens it: its picture, count, name and the space between, all of which light up together.
    func pressRail(_ event: NSEvent) {
        let point = rail.convert(event.locationInWindow, from: nil)
        if profileRows.contains(where: { $0.contains(point) }) { return trackProfile(event) }
        if let chat = railRows.first(where: { $0.frame.contains(point) })?.chat { open(chat.0, chat.1) }
    }

    /// Follows a press on a profile in the sidebar. A click selects the profile; a drag
    /// reorders it, moving it each time the pointer crosses into a neighbour's place.
    func trackProfile(_ event: NSEvent) {
        let start = rail.convert(event.locationInWindow, from: nil)
        guard var at = profileRows.firstIndex(where: { $0.contains(start) }), profiles.indices.contains(at) else { return }
        var dragged = false, moved = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), next.type != .leftMouseUp {
            let y = rail.convert(next.locationInWindow, from: nil).y
            if !dragged {
                guard abs(y - start.y) > 4 else { continue }
                dragged = true
                NSCursor.closedHand.push()
            }
            let to = profileRows.firstIndex { y < $0.maxY } ?? profiles.count - 1
            guard to != at else { continue }
            let selected = profiles[current].id
            profiles.insert(profiles.remove(at: at), at: to)
            current = profiles.firstIndex { $0.id == selected } ?? current
            at = to
            moved = true
            rebuildSidebar()
        }
        if dragged { NSCursor.pop() }
        guard moved else { return pick(at) }  // a slightly unsteady click is still a click
        refreshProfileUI()
        saveState()
    }

    // MARK: Account photos

    /// A chat entry wears its page's own icon, fetched once from that service and cached
    /// (so the artwork is never part of this project). No cookies are sent.
    func fetchChatIcon(_ string: String, for chat: Service) {
        guard chatIcons[chat] == nil, !chatIconsAsked.contains(chat), let url = URL(string: string), url.scheme == "https",
              let host = url.host?.lowercased() else { return }
        let trusted = chat == .messages ? ["gstatic.com"] : ["messenger.com", "fbcdn.net", "facebook.com"]
        guard host == chat.host || trusted.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return }
        chatIconsAsked.insert(chat)
        quietSession.dataTask(with: URLRequest(url: url)) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data, data.count <= 2_000_000,
                  let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                try? data.write(to: avatarFolder.appendingPathComponent("\(chat.label.lowercased())-icon"))
                self.chatIcons[chat] = image
                self.scheduleSidebar()
            }
        }.resume()
    }

    func loadAvatars() {
        avatarURLs = UserDefaults.standard.dictionary(forKey: "avatarURLs") as? [String: String] ?? [:]
        for p in profiles {
            let file = avatarFolder.appendingPathComponent(p.id.uuidString)
            if let photo = NSImage(contentsOf: file) {
                avatars[p.id] = circled { photo.draw(in: $0) }
            } else {
                avatarURLs[p.id.uuidString] = nil  // fetch again
            }
        }
    }

    /// The page reports the signed-in account's photo; download and cache it for the sidebar.
    /// Only the provider's own photo hosts are accepted, whatever address the page reports.
    func updateAvatar(for id: UUID, from string: String, provider: Provider, store: WKWebsiteDataStore) {
        guard avatarURLs[id.uuidString] != string, let page = URL(string: string), page.scheme == "https",
              let host = page.host?.lowercased() else { return }
        var request: URLRequest
        var sendCookies = false
        switch provider {
        case .google:
            guard host == "lh3.google.com" || host.hasSuffix(".googleusercontent.com") else { return }
            // Ask for a larger version than the 32px one in the toolbar.
            let bigger = string.replacingOccurrences(of: #"=s\d+"#, with: "=s160", options: .regularExpression)
            request = URLRequest(url: URL(string: bigger) ?? page)
            sendCookies = true  // Google serves some photos only to the signed-in session
        case .hostinger:
            // Rebuild the Gravatar address from its hash alone, dropping every other parameter.
            guard host == "gravatar.com" || host.hasSuffix(".gravatar.com"), let hash = page.pathComponents.last,
                  hash.range(of: #"^[0-9a-fA-F]{32,64}$"#, options: .regularExpression) != nil,
                  let clean = URL(string: "https://gravatar.com/avatar/\(hash)?s=160&d=404") else { return }
            request = URLRequest(url: clean)
        }
        avatarURLs[id.uuidString] = string

        let fetch = { (request: URLRequest) in
            quietSession.dataTask(with: request) { data, response, _ in
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                DispatchQueue.main.async {
                    // The profile may have been removed or switched while this was in flight.
                    guard self.profiles.contains(where: { $0.id == id && $0.kind == provider }),
                          self.avatarURLs[id.uuidString] == string else { return }
                    guard status == 200, let data, data.count <= 2_000_000, let photo = NSImage(data: data) else {
                        self.avatarURLs[id.uuidString] = nil
                        return
                    }
                    try? data.write(to: avatarFolder.appendingPathComponent(id.uuidString))
                    self.avatars[id] = circled { photo.draw(in: $0) }
                    UserDefaults.standard.set(self.avatarURLs, forKey: "avatarURLs")
                    self.scheduleSidebar()
                }
            }.resume()
        }
        guard sendCookies, let url = request.url else { return fetch(request) }
        store.httpCookieStore.getAllCookies { all in
            for (field, value) in HTTPCookie.requestHeaderFields(with: cookies(all, for: url)) {
                request.setValue(value, forHTTPHeaderField: field)
            }
            fetch(request)
        }
    }

    func refreshProfileUI() {
        scheduleSidebar()
        profilesMenu.removeAllItems()
        for (i, p) in profiles.enumerated() {
            let key = i < 9 ? "\(i + 1)" : ""
            let entry = item(profileLabel(p), #selector(pickProfile(_:)), key, mods: [.command, .option], tag: i)
            entry.state = i == current ? .on : .off
            profilesMenu.addItem(entry)
        }
        profilesMenu.addItem(.separator())
        let background = item("Check All Profiles in Background", #selector(toggleBackground))
        background.state = backgroundCheck ? .on : .off
        profilesMenu.addItem(background)
        let alertsItem = NSMenuItem(title: "Show Notifications From", action: nil, keyEquivalent: "")
        let alerts = NSMenu()
        for (i, p) in profiles.enumerated() {
            alerts.addItem(.sectionHeader(title: p.name))
            for s in [Service.mail, .calendar] + p.chats { alerts.addItem(alertItem(s.label, i, s)) }
        }
        alertsItem.submenu = alerts
        profilesMenu.addItem(alertsItem)
        let serviceItem = NSMenuItem(title: "Mail Service for \(profiles[current].name)", action: nil, keyEquivalent: "")
        let services = NSMenu()
        for (i, kind) in Provider.allCases.enumerated() {
            let entry = item(kind.label, #selector(setProvider(_:)), tag: i)
            entry.state = profiles[current].kind == kind ? .on : .off
            services.addItem(entry)
        }
        serviceItem.submenu = services
        profilesMenu.addItem(serviceItem)
        let counting = item("Show Unread Count for \(profiles[current].name)", #selector(toggleUnread(_:)))
        counting.state = profiles[current].hideUnread == true ? .off : .on
        profilesMenu.addItem(counting)
        for chat in [Service.messages, .messenger] where chat == .messenger || profiles[current].kind == .google {
            let entry = item("Show \(chat.label) for \(profiles[current].name)", #selector(toggleChat(_:)), tag: chat.rawValue)
            entry.state = profiles[current].chats.contains(chat) ? .on : .off
            profilesMenu.addItem(entry)
        }
        profilesMenu.addItem(.separator())
        profilesMenu.addItem(item("Add Profile…", #selector(addProfile)))
        profilesMenu.addItem(item("Rename Current Profile…", #selector(renameProfile(_:))))
        profilesMenu.addItem(item("Remove Current Profile…", #selector(removeProfile(_:))))
    }

    /// Updates unread counts in place (no menu rebuild, so open menus aren't disturbed).
    func refreshUnread() {
        var total = 0
        for (i, p) in profiles.enumerated() {
            total += unread(p) + p.chats.reduce(0) { $0 + (textCounts[key(p, $1)] ?? 0) }
            _ = i
        }
        scheduleSidebar()
        for entry in profilesMenu.items where entry.action == #selector(pickProfile(_:)) && entry.tag < profiles.count {
            entry.title = profileLabel(profiles[entry.tag])
        }
        NSApp.dockTile.badgeLabel = total > 0 ? "\(total)" : nil
    }

    // MARK: Tabs

    func key(_ p: Profile, _ s: Service) -> String { "\(p.id.uuidString)/\(s.rawValue)" }

    var currentTab: Tab? { tabs[key(profiles[current], service)] }

    func tab(_ p: Profile, _ s: Service, at address: URL? = nil) -> Tab {
        let k = key(p, s)
        if let existing = tabs[k] { return existing }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = store(p.id)
        cfg.applicationNameForUserAgent = "Version/18.5 Safari/605.1.15"
        if let countOnly { cfg.userContentController.add(countOnly) }
        cfg.userContentController.addUserScript(
            WKUserScript(source: pageScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        cfg.userContentController.add(self, name: "mailcal")
        let t = Tab(frame: container.bounds, configuration: cfg)
        t.profileID = p.id
        t.service = s
        t.provider = p.kind
        t.autoresizingMask = [.width, .height]
        t.pageZoom = zoom
        t.navigationDelegate = self
        t.uiDelegate = self
        t.allowsBackForwardNavigationGestures = true
        t.isHidden = true
        // Stay invisible until there's a page to show, so a new view never flashes white.
        t.alphaValue = 0
        observers[k + "/url"] = t.observe(\.url) { [weak self] tab, _ in
            DispatchQueue.main.async { if tab === self?.currentTab { self?.updateTitle() } }
        }
        for (suffix, path) in [("/theme", \Tab.themeColor), ("/under", \Tab.underPageBackgroundColor)] {
            observers[k + suffix] = t.observe(path) { [weak self] tab, _ in
                DispatchQueue.main.async { if tab === self?.currentTab { self?.updateTint() } }
            }
        }
        container.addSubview(t, positioned: .above, relativeTo: placeholder)
        observers[k] = t.observe(\.title) { [weak self] tab, _ in
            DispatchQueue.main.async { self?.titleChanged(tab) }
        }
        for (suffix, path) in [("/back", \Tab.canGoBack), ("/forward", \Tab.canGoForward)] {
            observers[k + suffix] = t.observe(path) { [weak self] tab, _ in
                DispatchQueue.main.async { if tab === self?.currentTab { self?.updateNavigation() } }
            }
        }
        observers[k + "/progress"] = t.observe(\.estimatedProgress) { [weak self] tab, _ in
            DispatchQueue.main.async { self?.progressChanged(tab) }
        }
        observers[k + "/loading"] = t.observe(\.isLoading) { [weak self] tab, _ in
            DispatchQueue.main.async { self?.progressChanged(tab) }
        }
        revealEventually(t)
        if s == .mail {
            feedSeen[p.id] = nil  // the page announces its own mail while it's open
            feedRetries[p.id] = nil
            signedOut.remove(p.id)
        }
        tabs[k] = t
        if answered == nil { watch(t) }
        if s == .mail { signedOut.remove(p.id) }
        t.load(URLRequest(url: address ?? p.kind.home(s)))
        return t
    }

    /// `covered` puts the view's last picture over it while it loads. Not for a page opened at
    /// a particular place, which the picture wouldn't match.
    func show(covered: Bool = true) {
        let p = profiles[current]
        if service.standalone, !p.chats.contains(service) { service = .mail }
        if let last = lastShown, last !== tabs[key(p, service)] { picture(last, leaving: true) }
        let active = tab(p, service)
        if early.remove(key(p, service)) != nil, let n = burstSeen.removeValue(forKey: key(p, service)) { setCount(n, for: active) }
        bursting.remove(key(p, service))  // a view you open is yours, not a check's
        for t in tabs.values { t.isHidden = t !== active }
        lastShown?.lastActive = Date()  // the view being left starts counting as idle from now
        if opened.insert(p.id.uuidString).inserted { UserDefaults.standard.set(Array(opened), forKey: "opened") }
        active.lastActive = Date()
        refreshIfStale(active)
        if lastShown !== active, active.revealed, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            active.alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                active.animator().alphaValue = 1
            }
        }
        lastShown = active
        dropPreview()
        if covered { showFrame(for: active) } else { dropFrame(animated: false) }
        if findBar.isHidden { window.makeFirstResponder(active) }
        updateTitle()
        updateNavigation()
        refreshProfileUI()
        updateTint()
        updatePlaceholder()
        updateProgress()
        saveState()
    }

    /// The window title names the profile and view. If the page has gone somewhere
    /// other than the mail service (a company sign-in page, for instance), the title
    /// also shows the site it is really on, so it can't pass itself off as your mailbox.
    func updateTitle() {
        guard profiles.indices.contains(current) else { return }
        let p = profiles[current]
        var view = service.label
        if let host = currentTab?.url?.host?.lowercased(), currentTab?.hosts.contains(host) == false { view += " — on \(host)" }
        window.title = "\(p.name) — \(view)"  // for the Window menu and Mission Control
        drawTitle(p.name, view)
    }

    // MARK: Loading state

    func reveal(_ tab: Tab) {
        guard !tab.revealed else { return }
        tab.revealed = true
        if tab.failure != nil {  // it failed once and has since been sent somewhere that works
            tab.failure = nil
            watch(tab)
        }
        if tab === currentTab, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                tab.animator().alphaValue = 1
            }
        } else {
            tab.alphaValue = 1
        }
        if tab === currentTab {
            updatePlaceholder()
            updateTint()
        }
    }

    /// Colours the strip behind the toolbar to match the page beneath it, the way Safari does.
    func updateTint() {
        guard window != nil else { return }
        var pageColor: NSColor?
        if let tab = currentTab, tab.revealed || frameView != nil, tab.failure == nil {
            pageColor = edges[key(profiles[current], service)] ?? (tab.revealed ? tab.themeColor ?? tab.underPageBackgroundColor : nil)?.usingColorSpace(.sRGB)
        } else if let frameView {
            pageColor = edges[frameView.key]
        }
        // The app's own chrome always follows the system's light/dark setting. Only borrow
        // the page's colour when it suits that setting: a light page never turns the
        // toolbar light in dark mode (and a dark page never darkens it in light mode).
        let systemIsDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if let c = pageColor, c.alphaComponent > 0.5 {
            let brightness = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
            if (brightness <= 0.55) != systemIsDark { pageColor = nil }
        } else {
            pageColor = nil
        }
        refreshLayerColors()
        let fade = CABasicAnimation(keyPath: "backgroundColor")
        fade.duration = 0.25
        headerTint.layer?.add(fade, forKey: "tint")
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            headerTint.layer?.backgroundColor = (pageColor ?? NSColor.windowBackgroundColor).cgColor
        }
        railTint.layer?.add(fade, forKey: "tint")
        railTint.layer?.backgroundColor = pageColor?.blended(withFraction: systemIsDark ? 0.38 : 0.05, of: .black)?.cgColor
    }

    func refreshLayerColors() {
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            container.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            progressBar.colour(.controlAccentColor)
            findGlass.layer?.borderColor = NSColor.separatorColor.cgColor
        }
        sidebar.effectiveAppearance.performAsCurrentDrawingAppearance {
            divider.layer?.backgroundColor = NSColor.separatorColor.cgColor
        }
    }

    func progressChanged(_ tab: Tab) {
        if !tab.revealed, tab.failure == nil, tab.estimatedProgress >= 0.75 { reveal(tab) }
        if tab === currentTab { updateProgress() }
    }

    func updatePlaceholder() {
        guard let tab = currentTab, !tab.revealed, frameView == nil && messagePreview?.alphaValue != 1 || tab.failure != nil else {
            loadingMark.stop()
            placeholder.isHidden = true
            return
        }
        let profile = profiles[current]
        placeholder.isHidden = false
        for view in [retryButton, statusIcon, statusDetail] { view.isHidden = tab.failure == nil }
        if let failure = tab.failure {
            loadingMark.stop()
            statusLabel.font = .systemFont(ofSize: 17, weight: .semibold)
            describeFailure(failure, code: tab.failureCode)
            statusLabel.setAccessibilityLabel(nil)
        } else {
            loadingMark.show(avatarImage(profile, index: current), service: service,
                             reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            statusLabel.font = .systemFont(ofSize: 14, weight: .medium)
            statusLabel.stringValue = profile.name
            statusLabel.setAccessibilityLabel("Opening \(service.label) for \(profile.name)")
        }
    }

    /// A thin accent-coloured bar along the top of the page while it loads.
    func updateProgress() {
        guard let tab = currentTab, tab.revealed || frameView != nil || messagePreview?.alphaValue == 1 else {
            progressBar.isHidden = true
            return
        }
        let size = container.bounds.size
        let top = size.height - 2
        if tab.isLoading, tab.estimatedProgress < 1, tab.failure == nil {
            let width = size.width * max(0.06, tab.estimatedProgress)
            if progressBar.isHidden || progressBar.frame.width > width {
                progressBar.frame = NSRect(x: 0, y: top, width: 0, height: 2)
            }
            progressBar.isHidden = false
            progressBar.alphaValue = 1
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                progressBar.animator().frame = NSRect(x: 0, y: top, width: width, height: 2)
            }
        } else if !progressBar.isHidden, progressBar.alphaValue == 1 {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                self.progressBar.animator().frame = NSRect(x: 0, y: top, width: size.width, height: 2)
                self.progressBar.animator().alphaValue = 0
            }, completionHandler: {
                if self.currentTab?.isLoading != true { self.progressBar.isHidden = true }
            })
        }
    }

    @objc func retry() {
        guard let tab = currentTab else { return }
        tab.failure = nil
        watch(tab)
        if tab.url == nil, let p = profiles.first(where: { $0.id == tab.profileID }) {
            tab.load(URLRequest(url: p.kind.home(tab.service)))
        } else {
            tab.reload()
        }
        revealEventually(tab)
        updatePlaceholder()
    }

    /// A safety net: a page that loads slowly or oddly is shown anyway after ten seconds,
    /// so a view can never stay hidden behind the loading mark for good.
    func revealEventually(_ tab: Tab) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak tab] in
            if let tab, !tab.revealed, tab.failure == nil { self?.reveal(tab) }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadFailed(webView, error)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let tab = webView as? Tab {
            tab.loadedAt = Date()
            reveal(tab)
            // Signed out: what was kept for quick opening is no longer theirs to see.
            checkSignIn(tab)
            if tab.url?.host == "accounts.google.com" {
                frames.forget("\(tab.profileID.uuidString)/\(tab.service.rawValue)")
                if tab.service == .mail { UnreadList.set([], for: tab.profileID.uuidString) }
            }
        }
        if let feed = webView as? FeedView { readFeed(feed) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadFailed(webView, error)
    }

    func loadFailed(_ webView: WKWebView, _ error: Error) {
        if let feed = webView as? FeedView { return failedFeed(feed) }
        let e = error as NSError
        // Ignore loads we cancelled ourselves (links handed to Chrome, downloads). If a
        // page is already on screen it simply stays; only a blank view gets the message.
        guard let tab = webView as? Tab, e.domain == NSURLErrorDomain, e.code != NSURLErrorCancelled,
              !tab.revealed else { return }
        // Nobody is looking at it, and left open it would stop this profile's own checks.
        if tab !== currentTab, let k = tabs.first(where: { $0.value === tab })?.key, !bursting.contains(k) {
            early.remove(k)
            return close(tab, key: k)
        }
        tab.failure = e.localizedDescription
        tab.failureCode = e.code
        tab.alphaValue = 0
        if tab === currentTab {
            dropFrame(animated: false)
            dropPreview()
            updatePlaceholder()
            updateProgress()
            updateTint()
        }
    }

    /// Colours that are baked into layers need refreshing when light/dark mode changes.
    func applyAppearance() {
        updateTint()
        scheduleSidebar()
    }

    // MARK: Toolbar

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.navigation, .heading, .flexibleSpace, .reload]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.navigation, .heading, .flexibleSpace, .reload]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if identifier == .heading {
            let heading = NSToolbarItem(itemIdentifier: identifier)
            titleLabel.lineBreakMode = .byTruncatingTail
            heading.view = titleLabel
            heading.isBordered = false
            heading.visibilityPriority = .high  // it names the site when a page has left your mail
            return heading
        }
        if identifier == .navigation {
            let images = ["chevron.left", "chevron.right"].compactMap {
                NSImage(systemSymbolName: $0, accessibilityDescription: nil)
            }
            let group = NSToolbarItemGroup(itemIdentifier: identifier, images: images, selectionMode: .momentary,
                                           labels: ["Back", "Forward"], target: self, action: #selector(navigate(_:)))
            group.label = "Back/Forward"
            group.isNavigational = true
            group.autovalidates = false
            group.subitems.forEach { $0.autovalidates = false }
            navigation = group
            updateNavigation()
            return group
        }
        if identifier == .reload {
            let reloadItem = NSToolbarItem(itemIdentifier: identifier)
            reloadItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Reload")
            reloadItem.label = "Reload"
            reloadItem.toolTip = "Reload"
            reloadItem.isBordered = true
            reloadItem.target = self
            reloadItem.action = #selector(reload)
            return reloadItem
        }
        return nil
    }

    /// Back and Forward are lit only when the page in front has somewhere to go.
    func updateNavigation() {
        guard let navigation, navigation.subitems.count == 2, profiles.indices.contains(current) else { return }
        navigation.subitems[0].isEnabled = currentTab?.canGoBack ?? false
        navigation.subitems[1].isEnabled = currentTab?.canGoForward ?? false
    }

    @objc func navigate(_ sender: NSToolbarItemGroup) {
        if sender.selectedIndex == 0 { back() } else { forward() }
    }

    func titleChanged(_ tab: Tab) {
        // Gmail's inbox title looks like "Inbox (37) - you@example.com - Gmail". Other
        // views (a message, a search) carry no count, so keep the last known one.
        if tab.service.standalone {
            // Messenger leads its title with a count, as in "(2) Messenger", but leaves some
            // chats out of it, so it only fills in until the page's own counter is read.
            guard !tab.labelled, tab.url?.host?.lowercased() == tab.service.host, let title = tab.title,
                  let match = title.firstMatch(of: #/^\((\d+)\+?\)/#), let n = Int(match.1) else { return }
            return setCount(n, for: tab)
        }
        guard tab.service == .mail, let title = tab.title,
              tab.url?.host?.lowercased() == tab.provider.host(.mail) else { return }
        if tab.provider == .google {
            guard let match = title.firstMatch(of: #/^Inbox(?: \(([\d,]+)\))? - /#) else { return }
            setCount(match.1.flatMap { Int($0.filter(\.isNumber)) } ?? 0, for: tab)
        } else if !tab.labelled, let match = title.firstMatch(of: #/^\((\d+)\) Inbox - /#), let n = Int(match.1) {
            // Every Hostinger folder leads its title with its own count, so only the inbox's will do.
            setCount(n, for: tab)
        }
    }

    // MARK: Memory and background checking

    // Keep two recently used views beside the selection. Protect very recent
    // switches for a minute, except during system memory pressure.
    func trimViews(underPressure: Bool = false) {
        let now = Date()
        let hidden = !window.isVisible || window.isMiniaturized
        hiddenSince = hidden ? (hiddenSince ?? now) : nil
        let others = tabs.filter { $0.value !== currentTab && !bursting.contains($0.key) }
            .sorted { $0.value.lastActive > $1.value.lastActive }
        for (rank, entry) in others.enumerated() {
            let age = now.timeIntervalSince(entry.value.lastActive)
            if underPressure || memory != .ready && (age > idleLimit || (memory.small && hidden && age > idleGrace) || (rank >= (memory.small ? 0 : 2) && age >= 60)) {
                checkIdle(entry.value, key: entry.key)
            }
        }
        if underPressure || memory != .ready, let since = hiddenSince, now.timeIntervalSince(since) > (memory.small && !window.isMiniaturized && !NSApp.isHidden ? idleGrace : idleLimit), let tab = currentTab {
            checkIdle(tab, key: key(profiles[current], service))
        }
    }

    /// Once the window has been closed a while and no page is left, hands over to the tiny
    /// idle program. Views holding a draft or playing media refuse to close, which keeps
    /// MailCal whole until they are dealt with. A minimised or hidden window doesn't count.
    var mayShrink: Bool {
        guard memory.small, answered == nil, let window, !window.isVisible, !window.isMiniaturized, !NSApp.isHidden,
              let since = hiddenSince else { return false }
        return Date().timeIntervalSince(since) > idleGrace && tabs.isEmpty && pendingDownloads.isEmpty && NSApp.modalWindow == nil
    }

    func shrinkIfIdle() {
        guard mayShrink else { return }
        saveState()
        handoff().save()
        if memory == .none { return NSApp.terminate(nil) }  // macOS runs the checks from here
        become("MailCalIdle")
    }

    func handoff() -> Handoff {
        var h = Handoff()
        h.accounts = profiles.map {
            Handoff.Account(id: $0.id, google: $0.kind == .google, name: $0.name, hidden: $0.hideUnread == true,
                            opened: opened.contains($0.id.uuidString), chats: $0.chats.map(\.rawValue), muted: $0.muted)
        }
        h.background = backgroundCheck
        h.sound = notificationSound
        h.counts = textCounts
        for (id, n) in unreadCounts { h.counts["\(id.uuidString)/0"] = n }
        for (id, ids) in feedSeen { h.seen[id.uuidString] = ids }
        for (id, retry) in feedRetries { h.retries[id.uuidString] = retry }
        for (id, n) in feedStrikes { h.strikes[id.uuidString] = n }
        h.unsupported = Set(feedUnsupported.map(\.uuidString))
        h.signedOut = Set(signedOut.map(\.uuidString))
        h.lastBurst = lastBurst
        h.missed = missed
        return h
    }

    /// Picks up the counts and known mail the idle program kept while the window was closed.
    /// Used once: a normal launch long after must not announce or show old numbers.
    func restoreHandoff() {
        // Normally the idle program turns into this one. If macOS started a second copy
        // instead, retire the idle one, so there is only ever one icon and one checker.
        let idle = NSRunningApplication.runningApplications(withBundleIdentifier: "local.mailcal")
            .filter { $0.processIdentifier != getpid() && $0.executableURL?.lastPathComponent == "MailCalIdle" }
        idle.forEach { $0.terminate() }
        guard CommandLine.arguments.contains("--resumed") || !idle.isEmpty || memory == .none, let h = Handoff.load() else { return }
        for p in profiles {
            let id = p.id.uuidString
            unreadCounts[p.id] = h.counts["\(id)/0"]
            for chat in p.chats { textCounts[key(p, chat)] = h.counts[key(p, chat)] }
            feedSeen[p.id] = h.seen[id]
            feedRetries[p.id] = h.retries[id]
            feedStrikes[p.id] = h.strikes[id]
            if h.unsupported.contains(id) { feedUnsupported.insert(p.id) }
            if h.signedOut.contains(id) { signedOut.insert(p.id) }
        }
        lastBurst = h.lastBurst
        missed = h.missed ?? []
    }

    // Inspect in an isolated JS world and return only a boolean. A failed check
    // keeps the view. Recheck identity and visibility after the asynchronous hop.
    func checkIdle(_ tab: Tab, key k: String) {
        guard !tab.checkingIdle, !tab.isLoading else { return }
        tab.checkingIdle = true
        let last = tab.lastActive
        let url = tab.url
        let selected = tab === currentTab
        tab.evaluateJavaScript(cleanScript, in: nil, in: .defaultClient) { [weak self, weak tab] result in
            guard let self, let tab else { return }
            tab.checkingIdle = false
            guard case .success(let value) = result, value as? Bool == true,
                  self.tabs[k] === tab, !self.bursting.contains(k), !tab.isLoading,
                  tab.lastActive == last, tab.url == url, selected == (tab === self.currentTab) else { return }
            if selected && (self.window.isVisible && !self.window.isMiniaturized || self.hiddenSince == nil) { return }
            self.close(tab, key: k)
            // The synchronous sweep has already skipped this inbox. Establish
            // its feed baseline now so the next tick can announce new mail.
            if tab.service == .mail, let p = self.profiles.first(where: { $0.id == tab.profileID }) {
                self.checkFeed(p)
            }
        }
    }

    /// Runs once a minute. Closes views nobody has looked at for a while, and keeps an eye
    /// on mail for profiles that have no page open, without loading a whole inbox to do it.
    @objc func housekeep() {
        trimViews()
        shrinkIfIdle()
        for t in tabs.values where t.stale && !onScreen(t) { refreshIfStale(t) }  // a draft may be gone now
        warmNext()
        for t in tabs.values where !t.isLoading { askCount(t) }
        guard backgroundCheck else { return }
        burstIfDue()
        for p in profiles { checkFeed(p) }
    }

    func burstIfDue() {
        guard backgroundCheck, answered == nil else { return }
        let now = Date()
        // One burst at a time, the longest-waiting view first, so checks never pile up.
        let every = pageCheckInterval()
        var due: [(Profile, Service, Date)] = []
        for p in profiles where opened.contains(p.id.uuidString) {
            var wanted = p.chats
            if !signedOut.contains(p.id), p.kind != .google || feedUnsupported.contains(p.id) { wanted.append(.mail) }
            guard let every else { break }
            for s in wanted where tabs[key(p, s)] == nil {
                let last = lastBurst[key(p, s)] ?? .distantPast
                if now.timeIntervalSince(last) >= every { due.append((p, s, last)) }
            }
        }
        if bursting.isEmpty, let next = due.min(by: { $0.2 < $1.2 }) { burst(next.0, next.1) }
    }

    /// Loads a view out of sight just long enough to read its unread count, then closes it.
    func burst(_ p: Profile, _ s: Service) {
        let k = key(p, s)
        guard tabs[k] == nil else { return }
        bursting.insert(k)
        burstSeen[k] = nil
        lastBurst[k] = Date()
        let view = tab(p, s)
        if memory.small { settleBurst(view, key: k, last: nil, steady: 0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + burstLength) { [weak self, weak view] in
            if let self, let view { self.endBurst(view, key: k) }
        }
    }

    /// Ends a check early once its page has loaded and its count has held for ten seconds.
    func settleBurst(_ view: Tab, key k: String, last: Int?, steady: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak view] in
            guard let self, let view, self.bursting.contains(k), self.tabs[k] === view else { return }
            // Timers on a page nobody can see may hardly run, so its own report can
            // fail to arrive. Ask the page instead; the answer is read on the next round.
            self.askCount(view)
            let seen = self.burstSeen[k]
            let held = seen != nil && seen == last && !view.isLoading ? steady + 1 : 0
            if held >= 5 { self.endBurst(view, key: k) } else { self.settleBurst(view, key: k, last: seen, steady: held) }
        }
    }

    /// Asks a page for its count now. Gmail also says whether its inbox has category tabs,
    /// which decides the feed that counts the same mail.
    func askCount(_ view: Tab) {
        guard view.service == .mail || view.service.standalone,
              view.url?.host?.lowercased() == view.provider.host(view.service) else { return }
        if view.service == .mail, view.provider == .google {
            return view.evaluateJavaScript("""
            (function () {
              if (location.hash && !/^#inbox($|[?])/.test(location.hash)) return -1;
              if (document.querySelector('[role=tab][aria-label^="Primary"]')) return 1;
              return document.querySelector('tr.zA') ? 0 : -1;
            })()
            """) { [weak self, weak view] tabbed, _ in
                if let self, let view, let tabbed = tabbed as? Int, tabbed >= 0 { self.useFeed(whole: tabbed == 0, for: view.profileID) }
            }
        }
        view.evaluateJavaScript(countScript + "mailcalCount()") { [weak self, weak view] n, _ in
            guard let self, let view, let n = n as? Int, n >= 0, self.tabs.values.contains(where: { $0 === view }) else { return }
            view.labelled = true
            self.setCount(n, for: view)
        }
    }

    func useFeed(whole: Bool, for id: UUID) {
        guard wholeInboxFeed.contains(id.uuidString) != whole else { return }
        wholeInboxFeed.formSymmetricDifference([id.uuidString])
        UserDefaults.standard.set(Array(wholeInboxFeed), forKey: "wholeInboxFeed")
        feedSeen[id] = nil
        feedBeside[id] = nil
        trustedFeeds.remove(id.uuidString)
    }

    /// An open Gmail page can take many minutes to notice a change made elsewhere, so the
    /// feed is asked as well and whichever moved last is right. Only a feed once seen to agree
    /// with this inbox may do that: some inboxes are laid out in ways no feed follows.
    func compareFeed(_ id: UUID, _ total: Int, with tab: Tab) {
        guard let shown = tab.counted else { return }
        let total = min(total, maxUnread), last = feedBeside.updateValue(total, forKey: id)
        if total == shown, !trustedFeeds.contains(id.uuidString) { trustedFeeds.insert(id.uuidString) }
        guard trustedFeeds.contains(id.uuidString), last != total, unreadCounts[id] != total else { return }
        tab.stale = total > shown  // there is mail the page isn't showing
        unreadCounts[id] = total
        refreshUnread()
    }

    /// Clears a view's count once it has settled on a sign-in page. Passing through one on
    /// the way back in, as Google does, says nothing.
    func checkSignIn(_ tab: Tab) {
        let away: Set<String> = ["accounts.google.com", "auth.hostinger.com", "www.facebook.com", "m.facebook.com"]
        guard tab.service == .mail || tab.service.standalone, let host = tab.url?.host, away.contains(host) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak tab] in
            guard let self, let tab, tab.url?.host == host, !tab.isLoading, self.tabs.values.contains(where: { $0 === tab }) else { return }
            tab.counted = nil
            self.setCount(0, for: tab)
        }
    }

    func endBurst(_ view: Tab, key k: String) {
            guard bursting.remove(k) != nil, tabs[k] === view,
                  let p = profiles.first(where: { $0.id == view.profileID }) else { return }
            let s = view.service
            if let answered { return answered(burstSeen[k].map(String.init) ?? "") }
            self.close(view, key: k)
            defer { burstIfDue() }  // the rest needn't wait a minute each, as after a launch
            guard let seen = self.burstSeen.removeValue(forKey: k) else {
                // Nothing could be read: once, look again in a minute rather than a full wait.
                if missed.insert(k).inserted { lastBurst[k] = Date().addingTimeInterval(60 - (pageCheckInterval(locked: false) ?? 60)) }
                return
            }
            missed.remove(k)
            let before = s == .mail ? self.unreadCounts[p.id] : self.textCounts[k]
            if s == .mail { self.unreadCounts[p.id] = seen } else { self.textCounts[k] = seen }
            self.refreshUnread()
            // A page opened afresh doesn't announce what arrived while it was closed.
            if let before, seen > before, let owner = self.profiles.first(where: { $0.id == p.id }) {
                self.notify(id: "\(p.id.uuidString)|\(s.rawValue)|burst.\(Int(Date().timeIntervalSince1970))",
                            title: s == .mail ? "New mail" : "New in \(s.label)",
                            body: "\(seen) unread", subtitle: self.profiles.count > 1 ? owner.name : nil)
            }
    }

    /// Records a count a page reported. A view open only for a check holds its reading
    /// until the check ends, so a half-loaded page never flickers the badge.
    func setCount(_ n: Int, for tab: Tab) {
        let k = "\(tab.profileID.uuidString)/\(tab.service.rawValue)"
        let n = max(0, min(n, maxUnread))
        if bursting.contains(k) || early.contains(k) { burstSeen[k] = n; return }
        // An inbox repeating itself is not news; the feed may have moved the count on since.
        if tab.service == .mail, tab.provider == .google {
            if tab.counted == n { return }
            if n >= unreadCounts[tab.profileID] ?? 0 { tab.stale = false }  // it has caught up
            // Compared while both are fresh, rather than at the next minute.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak tab] in
                guard let self, let tab, tab.counted == n, let p = self.profiles.first(where: { $0.id == tab.profileID }),
                      self.tabs[self.key(p, .mail)] === tab else { return }
                self.askCount(tab)  // which feed first, in case the inbox's layout has changed
                self.checkFeed(p)
            }
        }
        tab.counted = n
        let before = tab.service == .mail ? unreadCounts[tab.profileID] : textCounts[k]
        if tab.service == .mail { unreadCounts[tab.profileID] = n } else { textCounts[k] = n }
        if before != n { refreshUnread() }
        // Messenger keeps its title count current while it is out of sight, but the page
        // behind it can stop updating, so a new message is counted yet missing until you
        // reload. A count that rises while you aren't looking reloads it for you. Counts
        // that settle just after a load are the load itself, not news.
        if tab.service == .messenger, let before, n > before, !tab.isLoading,
           Date().timeIntervalSince(tab.loadedAt) > 30, !onScreen(tab) {
            tab.stale = true
            refreshIfStale(tab)
        }
    }

    /// Marks every open inbox and chat out of date: one out of sight reloads now, the one
    /// you're looking at when you next click it or come back to the window.
    func afterWake() {
        for t in tabs.values where (t.service == .mail || t.service.standalone) && !bursting.contains("\(t.profileID.uuidString)/\(t.service.rawValue)") {
            t.stale = true
            if !onScreen(t) { refreshIfStale(t) }
        }
    }

    /// Whether a view is actually in front of you: selected, in a window that is showing.
    func onScreen(_ tab: Tab) -> Bool {
        tab === currentTab && window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    /// Loads a mail or chat view again when it may be out of date, but only when that loses
    /// nothing: it must be on its own site (not a sign-in or check page), Gmail on its inbox
    /// list, and nothing may be typed in it. Otherwise it stays marked and is tried again later.
    func refreshIfStale(_ tab: Tab) {
        guard tab.stale, tab.service == .mail || tab.service.standalone, !tab.isLoading, let url = tab.url,
              url.host?.lowercased() == tab.provider.host(tab.service) else { return }
        // Reloading a message being read would only lose your place in it.
        if tab.service == .mail, tab.provider == .google, let place = url.fragment, !place.isEmpty, place != "inbox" { return }
        // Chats keep a video or two playing, so only what you have typed counts there.
        let draftless = """
        (function () {
          var boxes = document.querySelectorAll('[contenteditable="true"], textarea');
          for (var i = 0; i < boxes.length; i++) {
            if (((boxes[i].value !== undefined ? boxes[i].value : boxes[i].innerText) || '').trim()) return false;
          }
          return true;
        })()
        """
        tab.evaluateJavaScript(tab.service == .mail ? cleanScript : draftless, in: nil, in: .defaultClient) { [weak self, weak tab] result in
            guard let self, let tab, tab.stale, case .success(let value) = result, value as? Bool == true,
                  self.tabs.values.contains(where: { $0 === tab }) else { return }
            tab.stale = false
            tab.loadedAt = Date()
            self.reloadPage(tab)
        }
    }

    /// Asks Gmail's small unread feed how many messages are waiting, by loading it in a
    /// hidden, script-less web view that is thrown away as soon as it has answered. That
    /// costs a brief blip, where keeping the inbox page open costs hundreds of megabytes.
    /// WebKit sends the profile's own cookies itself; the app never handles them here.
    func checkFeed(_ p: Profile) {
        guard backgroundCheck, p.kind == .google, opened.contains(p.id.uuidString),
              !signedOut.contains(p.id), !feedUnsupported.contains(p.id) else { return }
        // An open page counts for itself, but may lag behind; the Dock menu's list never may.
        guard !pageReportsMail(p) else {
            if answered == nil {
                let whole = wholeInboxFeed.contains(p.id.uuidString)
                fetchGmailFeed(p.id, whole: whole) { status, xml in
                    let feed = status == 200 ? parseFeed(xml) : nil
                    let entries = status == 200 ? feed?.entries : (300..<400).contains(status) || status == 401 ? [] : nil
                    DispatchQueue.main.async {
                        guard let entries, self.backgroundCheck,
                              self.profiles.contains(where: { $0.id == p.id && $0.kind == .google }) else { return }
                        UnreadList.set(entries, for: p.id.uuidString)
                        if let feed, whole == self.wholeInboxFeed.contains(p.id.uuidString), let tab = self.tabs[self.key(p, .mail)] {
                            self.compareFeed(p.id, feed.count, with: tab)
                        }
                    }
                }
            }
            return
        }
        if let retry = feedRetries[p.id], retry.due > Date() { return }
        guard feedViews[p.id] == nil, !feedsAsked.contains(p.id) else { return }
        let whole = wholeInboxFeed.contains(p.id.uuidString)
        guard memory.small, answered == nil else { return loadFeed(p, gmailFeedURL(whole: whole)) }
        feedsAsked.insert(p.id)
        fetchGmailFeed(p.id, whole: whole) { status, xml in
            DispatchQueue.main.async {
                self.feedsAsked.remove(p.id)
                // The profile may have been removed, or checking turned off, meanwhile.
                guard self.backgroundCheck, self.opened.contains(p.id.uuidString),
                      self.profiles.contains(where: { $0.id == p.id && $0.kind == .google }) else { return }
                // The cookie file can lag behind WebKit, so WebKit confirms any sign-out.
                if (300..<400).contains(status) || status == 401 || status == 403 {
                    guard self.feedViews[p.id] == nil, !self.pageReportsMail(p) else { return }
                    return self.loadFeed(p, gmailFeedURL(whole: whole))
                }
                self.feedArrived(p.id, status: status, xml: xml)
            }
        }
    }

    /// Whether an open page is keeping this profile's mail count itself.
    func pageReportsMail(_ p: Profile) -> Bool { tabs[key(p, .mail)] != nil }

    func loadFeed(_ p: Profile, _ url: URL) {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = store(p.id)
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = FeedView(frame: .zero, configuration: cfg)
        view.profileID = p.id
        view.navigationDelegate = self
        feedViews[p.id] = view
        view.load(URLRequest(url: url))
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self, weak view] in
            if let view { self?.failedFeed(view) }  // give up on a check that hasn't answered
        }
    }

    func failedFeed(_ view: FeedView) {
        guard feedViews[view.profileID] === view else { return }
        feedArrived(view.profileID, status: 0, xml: "")
        endFeed(view)
    }

    func endFeed(_ view: FeedView) {
        view.navigationDelegate = nil
        view.stopLoading()
        if feedViews[view.profileID] === view { feedViews[view.profileID] = nil }
    }

    func readFeed(_ view: FeedView) {
        view.evaluateJavaScript("new XMLSerializer().serializeToString(document)") { result, _ in
            // A check that timed out or couldn't be read says nothing either way.
            guard self.feedViews[view.profileID] === view else { return }
            guard let xml = result as? String else { return self.failedFeed(view) }
            self.feedArrived(view.profileID, status: 200, xml: xml)
            self.endFeed(view)
        }
    }

    func feedArrived(_ id: UUID, status: Int, xml: String) {
        guard backgroundCheck, let p = profiles.first(where: { $0.id == id }), p.kind == .google,
              !pageReportsMail(p) else { return }
        if let answered { return answered("\(status)\n\(xml)") }
        // Transport failures never erase a count or imply sign-out.
        if status == 0 || status == 408 || status == 429 || status >= 500 {
            feedRetries[id, default: FeedRetry()].failed(at: Date())
            return
        }
        feedRetries[id] = nil
        if (300..<400).contains(status) || status == 401 || status == 403 {  // signed out
            signedOut.insert(id)
            unreadCounts[id] = 0
            UnreadList.set([], for: id.uuidString)
            return refreshUnread()
        }
        guard status == 200, let (count, entries) = parseFeed(xml) else {
            // Not a feed we can read. Only after three such answers in a row is the
            // account treated as having no feed and checked in bursts instead.
            feedStrikes[id, default: 0] += 1
            if feedStrikes[id, default: 0] >= 3 { feedUnsupported.insert(id) }
            return
        }
        feedStrikes[id] = nil
        UnreadList.set(entries, for: id.uuidString)
        let displayed = min(count, maxUnread)
        if unreadCounts[id] != displayed {
            unreadCounts[id] = displayed
            refreshUnread()
        }

        // Notify about messages that weren't in the feed last time. The first look after
        // an inbox closes only takes note of what's there, so nothing is announced twice.
        let fresh = feedSeen[id].map { seen in entries.filter { !seen.contains($0.id) } } ?? []
        feedSeen[id] = Set(entries.map(\.id))
        for mail in fresh.prefix(3) {
            notify(id: "\(id.uuidString)|\(Service.mail.rawValue)|feed.\(mail.id)",
                   title: String(mail.from.prefix(200)), body: String(mail.subject.prefix(500)),
                   subtitle: profiles.count > 1 ? p.name : nil)
        }
    }

    // MARK: Actions

    /// Switches to one view of one profile. A chat belongs to a profile, so always compare
    /// both: the same profile can still mean a different view.
    func open(_ i: Int, _ s: Service) {
        guard profiles.indices.contains(i) else { return }
        current = i
        service = s
        show()
    }
    func pick(_ i: Int) { open(i, service.standalone ? .mail : service) }  // chats are their own entries, not a profile's view
    @objc func pickProfileButton(_ sender: NSButton) { pick(sender.tag) }

    @objc func pickTab(_ sender: NSButton) {
        open(sender.tag / 4, Service(rawValue: sender.tag % 4) ?? .mail)
    }
    @objc func pickService(_ sender: NSMenuItem) {
        guard let s = Service(rawValue: sender.tag), !s.standalone || profiles[current].chats.contains(s) else { return NSSound.beep() }
        service = s
        show()
    }
    @objc func toggleChat(_ sender: NSMenuItem) {
        guard let chat = Service(rawValue: sender.tag), chat.standalone else { return }
        let on = !profiles[current].chats.contains(chat)
        if chat == .messages { profiles[current].messages = on } else { profiles[current].messenger = on }
        if !on {
            let k = key(profiles[current], chat)
            if let t = tabs[k] { close(t, key: k) }
            textCounts[k] = nil
        } else {
            service = chat
        }
        show()
        refreshUnread()
    }
    @objc func pickProfile(_ sender: NSMenuItem) { pick(sender.tag) }
    /// Shows or hides the unread mail count of the profile a sidebar right-click named, or
    /// of the current one from the menu bar. Checking and notifications carry on either way.
    @objc func toggleUnread(_ sender: NSMenuItem) {
        let i = sender.representedObject as? Int ?? current
        guard profiles.indices.contains(i) else { return }
        profiles[i].hideUnread = profiles[i].hideUnread == true ? nil : true
        refreshProfileUI()
        refreshUnread()
        saveState()
    }
    /// Turns one view's notifications off or on. Its count and checking carry on either way.
    @objc func toggleAlerts(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Int], pair.count == 2, profiles.indices.contains(pair[0]) else { return }
        let muted = Set(profiles[pair[0]].muted ?? []).symmetricDifference([pair[1]])
        profiles[pair[0]].muted = muted.isEmpty ? nil : muted.sorted()
        refreshProfileUI()
        saveState()
    }
    /// Sets which Chrome profile a profile's links open in; empty means the last-used window.
    @objc func setLinkProfile(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [Any], let i = pair.first as? Int,
              let dir = pair.last as? String, profiles.indices.contains(i) else { return }
        profiles[i].chromeDir = dir.isEmpty ? nil : dir
        saveState()
    }
    @objc func reload() { currentTab?.reload() }
    @objc func back() { currentTab?.goBack() }
    @objc func forward() { currentTab?.goForward() }

    @objc func zoomIn() { setZoom(zoom + 0.1) }
    @objc func zoomOut() { setZoom(zoom - 0.1) }
    @objc func zoomReset() { setZoom(1) }

    func setZoom(_ value: CGFloat) {
        zoom = min(max(value, 0.5), 2.5)
        for t in tabs.values { t.pageZoom = zoom }
        frames.forget()  // they show the old size
        saveState()
    }

    @objc func toggleBackground() {
        backgroundCheck.toggle()
        if !backgroundCheck {  // stop checks in flight
            feedRetries.removeAll()
            for view in Array(feedViews.values) { endFeed(view) }
            for k in bursting { if let t = tabs[k] { close(t, key: k) } }
            for p in profiles {  // nothing would keep these current
                UnreadList.set([], for: p.id.uuidString)
                for s in [Service.mail] + p.chats where tabs[key(p, s)] == nil { forgetCount(p.id, s) }
            }
        }
        if memory == .none { if backgroundCheck { try? checkAgent.register() } else { try? checkAgent.unregister() } }
        refreshProfileUI()
        housekeep()
    }

    @objc func addProfile() {
        let chrome = chromeProfiles()
        let name = NSTextField(frame: NSRect(x: 0, y: 68, width: 280, height: 24))
        name.placeholderString = "Profile name"
        let serviceBox = NSPopUpButton(frame: NSRect(x: 0, y: 34, width: 280, height: 26))
        serviceBox.addItems(withTitles: Provider.allCases.map { "Mail service: \($0.label)" })
        let pick = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26))
        pick.addItem(withTitle: "Links open in: last-used Chrome profile")
        pick.addItems(withTitles: chrome.map { "Links open in: \($0.name)" })
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 94))
        box.addSubview(name)
        box.addSubview(serviceBox)
        box.addSubview(pick)

        let alert = NSAlert()
        alert.messageText = "Add Profile"
        alert.informativeText = "Each profile keeps its own separate sign-in."
        alert.accessoryView = box
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let i = pick.indexOfSelectedItem
        let dir = i > 0 ? chrome[i - 1].dir : nil
        let label = name.stringValue.trimmingCharacters(in: .whitespaces)
        profiles.append(Profile(id: UUID(), name: label.isEmpty ? "Profile \(profiles.count + 1)" : label, chromeDir: dir,
                                provider: Provider.allCases[max(serviceBox.indexOfSelectedItem, 0)]))
        current = profiles.count - 1
        refreshProfileUI()
        show()
    }

    /// Shuts one view down completely, so its page stops running and its memory is freed.
    func close(_ tab: Tab, key k: String) {
        for suffix in ["", "/progress", "/loading", "/theme", "/under", "/url", "/back", "/forward"] { observers.removeValue(forKey: k + suffix) }
        tab.stopLoading()
        tab.navigationDelegate = nil
        tab.uiDelegate = nil
        tab.configuration.userContentController.removeScriptMessageHandler(forName: "mailcal")
        tab.removeFromSuperview()
        tabs.removeValue(forKey: k)
        bursting.remove(k)
        lastBurst[k] = Date()  // the next check waits a full interval from now
        if tab.service == .mail { feedBeside[tab.profileID] = nil }
        if !backgroundCheck, answered == nil { forgetCount(tab.profileID, tab.service) }  // no one would keep it current
    }

    func forgetCount(_ id: UUID, _ s: Service) {
        if s == .mail { unreadCounts[id] = nil } else { textCounts["\(id.uuidString)/\(s.rawValue)"] = nil }
        refreshUnread()
    }

    /// Closes a profile's views (its sign-in stays stored).
    func dropTabs(_ p: Profile) {
        for s in [Service.mail, .calendar, .messages, .messenger] {
            let k = key(p, s)
            if let t = tabs[k] { close(t, key: k) }
        }
    }

    /// Forgets everything remembered about a profile's account, for when it is removed
    /// or pointed at a different mail service.
    func forgetAccount(_ p: Profile) {
        dropTabs(p)
        frames.forget(p.id.uuidString)
        UnreadList.set([], for: p.id.uuidString)
        avatars[p.id] = nil
        avatarURLs[p.id.uuidString] = nil
        UserDefaults.standard.set(avatarURLs, forKey: "avatarURLs")
        try? FileManager.default.removeItem(at: avatarFolder.appendingPathComponent(p.id.uuidString))
        unreadCounts[p.id] = nil
        for chat in [Service.messages, .messenger] { textCounts[key(p, chat)] = nil }
        useFeed(whole: false, for: p.id)
        trustedFeeds.remove(p.id.uuidString)
        for s in [Service.mail] + p.chats { missed.remove(key(p, s)) }
        feedSeen[p.id] = nil
        feedRetries[p.id] = nil
        feedUnsupported.remove(p.id)
        feedStrikes[p.id] = nil
        signedOut.remove(p.id)
        if let view = feedViews[p.id] { endFeed(view) }
        opened.remove(p.id.uuidString)
        UserDefaults.standard.set(Array(opened), forKey: "opened")
    }

    @objc func setProvider(_ sender: NSMenuItem) {
        guard Provider.allCases.indices.contains(sender.tag), profiles.indices.contains(current) else { return }
        let kind = Provider.allCases[sender.tag]
        let p = profiles[current]
        guard p.kind != kind else { return }
        forgetAccount(p)
        profiles[current].provider = kind
        show()
        refreshUnread()
    }

    /// Renames the profile a sidebar right-click named, or the current one from the menu bar.
    @objc func renameProfile(_ sender: NSMenuItem) {
        let i = sender.representedObject as? Int ?? current
        guard profiles.indices.contains(i) else { return }
        let name = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        name.stringValue = profiles[i].name
        let alert = NSAlert()
        alert.messageText = "Rename “\(profiles[i].name)”"
        alert.accessoryView = name
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = name
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let label = name.stringValue.trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty else { return }
        profiles[i].name = label
        show()
    }

    /// Removes the profile a sidebar right-click named, or the current one from the menu bar.
    @objc func removeProfile(_ sender: NSMenuItem) {
        let i = sender.representedObject as? Int ?? current
        guard profiles.count > 1, profiles.indices.contains(i) else { NSSound.beep(); return }
        let p = profiles[i]
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove “\(p.name)”?"
        alert.informativeText = "This signs the profile out and deletes its stored cookies and site data in MailCal. Your Google account and Chrome are not affected."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        forgetAccount(p)
        deleteStore(p.id)
        profiles.remove(at: i)
        current = min(i < current ? current - 1 : current, profiles.count - 1)
        refreshProfileUI()
        show()
        refreshUnread()
    }

    /// Deletes a removed profile's stored sign-in. The request is saved first and only
    /// cleared once WebKit confirms, so quitting early or a failure is retried at launch.
    func deleteStore(_ id: UUID) {
        let defaults = UserDefaults.standard
        var pending = Set(defaults.stringArray(forKey: "pendingStoreDeletions") ?? [])
        pending.insert(id.uuidString)
        defaults.set(Array(pending), forKey: "pendingStoreDeletions")
        // Give WebKit a moment to let go of the store after its views shut down.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            WKWebsiteDataStore.remove(forIdentifier: id) { error in
                DispatchQueue.main.async {
                    if let error {
                        NSLog("MailCal: couldn't delete a removed profile's site data yet (%@)", error.localizedDescription)
                        return
                    }
                    var left = Set(defaults.stringArray(forKey: "pendingStoreDeletions") ?? [])
                    left.remove(id.uuidString)
                    defaults.set(Array(left), forKey: "pendingStoreDeletions")
                }
            }
        }
    }

    // MARK: Find on page

    @objc func showFind() {
        let b = container.bounds
        let size = findBar.frame.size
        let target = NSRect(x: b.width - size.width - 14, y: b.height - size.height - 10, width: size.width, height: size.height)
        container.addSubview(findBar, positioned: .above, relativeTo: nil)
        if findBar.isHidden {  // drop in from just above
            findBar.frame = target.offsetBy(dx: 0, dy: 10)
            findBar.alphaValue = 0
            findBar.isHidden = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                findBar.animator().frame = target
                findBar.animator().alphaValue = 1
            }
        } else {
            findBar.frame = target
        }
        findField.textColor = .labelColor
        window.makeFirstResponder(findField)
    }

    func hideFind() {
        guard !findBar.isHidden else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            self.findBar.animator().alphaValue = 0
        }, completionHandler: { self.findBar.isHidden = true })
        if let t = currentTab { window.makeFirstResponder(t) }
    }

    @objc func closeFind() { hideFind() }

    @objc func findNext() { find(backwards: false) }
    @objc func findPrevious() { find(backwards: true) }

    func find(backwards: Bool) {
        guard !findBar.isHidden, !findField.stringValue.isEmpty, let t = currentTab else { return showFind() }
        let cfg = WKFindConfiguration()
        cfg.backwards = backwards
        cfg.wraps = true
        cfg.caseSensitive = false
        t.find(findField.stringValue, configuration: cfg) { result in
            self.findField.textColor = result.matchFound ? .labelColor : .systemRed  // red text: nothing found
            if !result.matchFound { NSSound.beep() }
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === findField, selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        hideFind()
        return true
    }

    // MARK: Compose from mailto links

    func compose(_ mailto: URL, in profile: Profile? = nil) {
        guard window != nil else { pendingMailto = mailto; return }
        let p = profile ?? profiles[current]
        current = profiles.firstIndex { $0.id == p.id } ?? current
        service = .mail
        if p.kind == .google {
            // Gmail's own handler for mailto links: opens the inbox with a compose window filled in.
            var safe = CharacterSet.alphanumerics
            safe.insert(charactersIn: "-._~")
            if let encoded = mailto.absoluteString.addingPercentEncoding(withAllowedCharacters: safe),
               let url = URL(string: "https://mail.google.com/mail/?extsrc=mailto&url=\(encoded)") {
                tab(p, .mail).load(URLRequest(url: url))
            }
        }
        // Hostinger has no address that starts a message, so its mail is just brought forward.
        show(covered: p.kind != .google)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func makeDefaultMailApp() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") { error in
            DispatchQueue.main.async {
                let alert = NSAlert()
                if let error {
                    alert.alertStyle = .warning
                    alert.messageText = "Couldn't set the default mail app"
                    alert.informativeText = error.localizedDescription
                } else {
                    alert.messageText = "MailCal is now the default mail app"
                    alert.informativeText = "Email links open a new message in whichever profile is selected. To change it back, open Mail → Settings → General → Default email reader."
                }
                alert.runModal()
            }
        }
    }

    // MARK: Notifications

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let tab = message.webView as? Tab, let body = message.body as? [String: Any],
              let type = body["type"] as? String, let id = body["id"] as? String else { return }
        // Only the mail and calendar pages themselves may talk to the app: not sign-in
        // pages, embedded third-party frames, or wherever a redirect happens to land.
        let origin = message.frameInfo.securityOrigin
        let allowed = tab.service.standalone ? [tab.service.host] : [Service.mail, .calendar].map { tab.provider.host($0) }
        guard origin.protocol == "https", origin.port == 0 || origin.port == 443, allowed.contains(origin.host),
              let page = tab.url?.host?.lowercased(), allowed.contains(page) else { return }
        if type == "icon" {
            if message.frameInfo.isMainFrame, tab.service.standalone,
               let url = body["url"] as? String { fetchChatIcon(url, for: tab.service) }
            return
        }
        if type == "texts" {
            if message.frameInfo.isMainFrame, tab.service.standalone, origin.host == tab.service.host,
               let count = body["count"] as? Int {
                tab.labelled = true
                setCount(count, for: tab)
            }
            return
        }
        if type == "unread" {
            if message.frameInfo.isMainFrame, tab.service == .mail,
               origin.host == tab.provider.host(.mail), let count = body["count"] as? Int {
                tab.labelled = true
                setCount(count, for: tab)
            }
            return
        }
        if type == "avatar" {
            if message.frameInfo.isMainFrame, let url = body["url"] as? String {
                updateAvatar(for: tab.profileID, from: url, provider: tab.provider, store: tab.configuration.websiteDataStore)
            }
            return
        }
        let nid = "\(tab.profileID.uuidString)|\(tab.service.rawValue)|\(id)"
        if type == "notify" {
            if notificationFrames.count > 200 { notificationFrames.removeAll() }
            notificationFrames[nid] = message.frameInfo
            let name = profiles.count > 1 ? profiles.first { $0.id == tab.profileID }?.name : nil
            notify(id: nid, title: String((body["title"] as? String ?? tab.service.label).prefix(200)),
                   body: String((body["body"] as? String ?? "").prefix(500)), subtitle: name)
        } else if type == "close" {
            notificationFrames[nid] = nil
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [nid])
        }
    }

    func notify(id: String, title: String, body: String, subtitle: String?, onDenied: (() -> Void)? = nil) {
        guard !handoff().silenced(id) else { return }  // the same rule as when the window is closed
        if let posted { return posted(id) }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            guard granted else {
                NSLog("MailCal: notifications not allowed (%@)", error?.localizedDescription ?? "denied")
                if let onDenied { DispatchQueue.main.async(execute: onDenied) }
                return
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            if let subtitle { content.subtitle = subtitle }
            if self.notificationSound { content.sound = .default }
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil)) { error in
                if let error { NSLog("MailCal: couldn't post notification (%@)", error.localizedDescription) }
            }
        }
    }

    @objc func setMemory(_ sender: NSMenuItem) {
        guard let mode = MemoryMode(rawValue: sender.tag), mode != memory else { return }
        do {
            // Only the last choice needs macOS to start anything, so only it is registered.
            if mode == .none, backgroundCheck { try checkAgent.register() } else if memory == .none { try checkAgent.unregister() }
        } catch {
            guard mode != .none else {
                let alert = NSAlert()
                alert.messageText = "macOS didn't allow the background check"
                alert.informativeText = error.localizedDescription + "\nYou can allow it in System Settings → General → Login Items & Extensions."
                alert.runModal()
                return
            }
            NSLog("MailCal: couldn't remove the background check (%@)", error.localizedDescription)
        }
        memory = mode
        UserDefaults.standard.set(mode.rawValue, forKey: "memory")
        sender.menu?.items.forEach { $0.state = $0 === sender ? .on : .off }
        housekeep()
    }

    /// Off also deletes the pictures already kept.
    @objc func togglePictures(_ sender: NSMenuItem) {
        frames.on.toggle()
        sender.state = frames.on ? .on : .off
    }

    @objc func toggleSound(_ sender: NSMenuItem) {
        notificationSound.toggle()
        sender.state = notificationSound ? .on : .off
    }

    @objc func testNotification() {
        notify(id: "test", title: "MailCal", body: "Notifications are working.", subtitle: nil) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Notifications are turned off for MailCal"
            alert.informativeText = "Allow them in System Settings → Notifications → MailCal."
            alert.runModal()
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let nid = response.notification.request.identifier
        DispatchQueue.main.async {
            self.openNotification(nid)
            completionHandler()
        }
    }

    func openNotification(_ nid: String) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let parts = nid.split(separator: "|").map(String.init)
        guard parts.count == 3, let pid = UUID(uuidString: parts[0]),
              let index = profiles.firstIndex(where: { $0.id == pid }),
              let raw = Int(parts[1]), let target = Service(rawValue: raw) else { return }
        // A message the feed announced: open that one. A page's own notification is handled below.
        if target == .mail, notificationFrames[nid] == nil, parts[2].hasPrefix("feed."), profiles[index].kind == .google,
           let number = messageNumber(String(parts[2].dropFirst(5))) { return openMail(profiles[index], number) }
        current = index
        service = target
        show()
        // Let the page run its own click handler (Gmail opens the message).
        if let frame = notificationFrames.removeValue(forKey: nid), let jsID = parts[2].data(using: .utf8),
           let quoted = try? JSONEncoder().encode(String(decoding: jsID, as: UTF8.self)) {
            let js = "window.__mailcalClick && window.__mailcalClick(\(String(decoding: quoted, as: UTF8.self)))"
            currentTab?.evaluateJavaScript(js, in: frame, in: .page) { _ in }
        }
    }

    // MARK: Link routing

    /// Whether a page may reach outside the app right now: open something in Chrome,
    /// start an email, or hand a link to the system. Only the view you are looking at
    /// may, and only off the back of your own click or keypress in it. That input is
    /// used up by one action, so a script can't ride on it to open things in a loop,
    /// and a view in the background can never open anything.
    func mayActOutside(_ tab: Tab, clicked: Bool) -> Bool {
        guard tab === currentTab, window.isKeyWindow else { return false }
        let now = Date()
        if now.timeIntervalSince(lastInput) < 3 {
            lastInput = .distantPast
            lastOutside = now
            return true
        }
        // A link activated without a mouse or key event (assistive tools do this) is
        // still allowed, but at most once a second.
        guard clicked, now.timeIntervalSince(lastOutside) > 1 else { return false }
        lastOutside = now
        return true
    }

    func openInChrome(_ url: URL, from tab: Tab) {
        // Web addresses only. This also guarantees the argument handed to Chrome below
        // starts with "http", so it can never be read as a command-line switch.
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        guard let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
            NSWorkspace.shared.open(url)  // no Chrome: fall back to the default browser
            return
        }
        // Chrome makes a brand-new, signed-out profile for a directory it doesn't have,
        // so a profile that was deleted or renamed in Chrome falls back to the last-used
        // window. If Chrome's list can't be read, trust the saved choice.
        let known = chromeProfiles().map(\.dir)
        if let dir = profiles.first(where: { $0.id == tab.profileID })?.chromeDir,
           !dir.isEmpty, !dir.contains("/"), !dir.contains(".."), !dir.hasPrefix("-"),
           known.isEmpty || known.contains(dir) {
            let p = Process()
            p.executableURL = chrome.appendingPathComponent("Contents/MacOS/Google Chrome")
            p.arguments = ["--profile-directory=\(dir)", url.absoluteString]
            if (try? p.run()) != nil { return }
        }
        NSWorkspace.shared.open([url], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration())
    }

    func route(_ url: URL, from tab: Tab) {
        guard tab.keeps(url) else { return openInChrome(url, from: tab) }
        let target = tab.provider.service(for: url)
        if let target, target != tab.service, let p = profiles.first(where: { $0.id == tab.profileID }) {
            current = profiles.firstIndex { $0.id == p.id } ?? current
            service = target
            self.tab(p, target).load(URLRequest(url: url))
            show(covered: false)
        } else {
            tab.load(URLRequest(url: url))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let feed = webView as? FeedView {
            // A feed check may only ever load Gmail's feed. Being sent anywhere else
            // (the sign-in page) means the profile is signed out.
            if let url = action.request.url, url.scheme == "https", url.host == "mail.google.com",
               url.path.hasSuffix("/feed/atom") || url.path.hasSuffix("/feed/atom/^sq_ig_i_personal") {
                return decisionHandler(.allow)
            }
            feedArrived(feed.profileID, status: 302, xml: "")
            endFeed(feed)
            return decisionHandler(.cancel)
        }
        guard let tab = webView as? Tab, let url = action.request.url else { return decisionHandler(.cancel) }
        if action.shouldPerformDownload { return decisionHandler(.download) }
        let scheme = url.scheme?.lowercased() ?? ""
        let web = scheme == "http" || scheme == "https"
        let clicked = action.navigationType == .linkActivated

        if scheme == "mailto" {
            if mayActOutside(tab, clicked: clicked) { compose(url, in: profiles.first { $0.id == tab.profileID }) }
            return decisionHandler(.cancel)
        }
        if action.targetFrame == nil {  // link or script asked for a new window
            if web {
                // Staying inside the app needs no permission; leaving it does.
                let staysInside = tab.keeps(url)
                if staysInside || mayActOutside(tab, clicked: clicked) { route(url, from: tab) }
            }
            return decisionHandler(.cancel)
        }
        guard action.targetFrame?.isMainFrame == true else { return decisionHandler(.allow) }
        if !web {
            if ["about", "blob", "data", "javascript"].contains(scheme) { return decisionHandler(.allow) }
            // A few harmless schemes go to the system, and only from a link you clicked.
            // Everything else (files, network shares, other apps' URL schemes) is refused.
            if clicked, ["tel", "sms", "facetime", "facetime-audio"].contains(scheme),
               mayActOutside(tab, clicked: true) { NSWorkspace.shared.open(url) }
            return decisionHandler(.cancel)
        }
        // Only clicked links leave the app; redirects (e.g. company single sign-on) stay inside.
        if clicked {
            if !tab.keeps(url) {
                if mayActOutside(tab, clicked: true) { openInChrome(url, from: tab) }
                return decisionHandler(.cancel)
            }
            // A calendar link clicked in mail (or the reverse) switches views, so the
            // wrong site never ends up loaded in this one.
            if let target = tab.provider.service(for: url), target != tab.service {
                route(url, from: tab)
                return decisionHandler(.cancel)
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let feed = webView as? FeedView {
            let status = (response.response as? HTTPURLResponse)?.statusCode ?? 0
            let isXML = (response.response.mimeType ?? "").lowercased().contains("xml")
            if status == 200, isXML, response.canShowMIMEType { return decisionHandler(.allow) }
            feedArrived(feed.profileID, status: status == 200 ? 415 : status, xml: "")  // 415: not a feed we can read
            endFeed(feed)
            return decisionHandler(.cancel)
        }
        // Gmail's download button fetches the file with "Content-Disposition: attachment",
        // often in a hidden frame. WebKit can show a PDF, so without this it would quietly
        // render it there and nothing would be saved.
        let disposition = (response.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        if disposition.hasPrefix("attachment") { return decisionHandler(.download) }
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }

    // MARK: Attachments

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        // Only the view you're looking at may ask to attach files.
        guard webView === currentTab, window.isVisible else { return completionHandler(nil) }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.beginSheetModal(for: window) { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        // Only the view you're looking at may offer a download.
        guard (download.webView as? Tab) === currentTab, window.isVisible else { return completionHandler(nil) }
        // Always ask: a page must never be able to drop a file onto disk unprompted.
        let panel = NSSavePanel()
        panel.nameFieldStringValue = safeFilename(suggestedFilename)
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        panel.canCreateDirectories = true
        // Say where it's coming from, since a view you aren't looking at can start one.
        var source = response.url?.host ?? download.originalRequest?.url?.host ?? "this page"
        if let tab = download.webView as? Tab, let p = profiles.first(where: { $0.id == tab.profileID }) {
            source += " (\(p.name))"
        }
        panel.message = "Save a file from \(source)"
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return completionHandler(nil) }
            // Download under a temporary name beside the destination and swap it in only
            // once complete, so a failed download never destroys a file it was replacing.
            let temp = url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mailcal-download")
            // If a file is already there, the panel has just asked you about replacing it.
            let replacing = FileManager.default.fileExists(atPath: url.path)
            self.pendingDownloads[ObjectIdentifier(download)] = (temp, url, replacing)
            completionHandler(temp)
        }
        panel.beginSheetModal(for: window, completionHandler: finish)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let job = pendingDownloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        let files = FileManager.default
        do {
            if job.replacing, files.fileExists(atPath: job.final.path) {
                _ = try files.replaceItemAt(job.final, withItemAt: job.temp)
            } else {
                // You didn't agree to replace anything, so if a file has appeared at that
                // name while downloading, save beside it under a numbered name instead.
                var destination = job.final
                let base = job.final.deletingPathExtension().lastPathComponent, ext = job.final.pathExtension
                var n = 1
                while files.fileExists(atPath: destination.path) {
                    n += 1
                    destination = job.final.deletingLastPathComponent()
                        .appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
                }
                try files.moveItem(at: job.temp, to: destination)
            }
            NSApp.requestUserAttention(.informationalRequest)
        } catch {
            try? files.removeItem(at: job.temp)
            NSLog("MailCal: couldn't save a download (%@)", error.localizedDescription)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        if let job = pendingDownloads.removeValue(forKey: ObjectIdentifier(download)) {
            try? FileManager.default.removeItem(at: job.temp)
        }
    }

    // MARK: Page dialogs

    /// Shows a page's alert, confirm or prompt as a sheet. A page in a view you aren't
    /// looking at doesn't get to interrupt: its dialog is answered as if dismissed.
    func present(_ alert: NSAlert, for webView: WKWebView, from frame: WKFrameInfo, message: String,
                 then: @escaping (Bool) -> Void) {
        guard webView === currentTab, window.isVisible else { return then(false) }
        alert.messageText = frame.securityOrigin.host.isEmpty ? "This page says" : frame.securityOrigin.host
        alert.informativeText = String(message.prefix(2000))
        alert.beginSheetModal(for: window) { then($0 == .alertFirstButtonReturn) }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.addButton(withTitle: "OK")
        present(alert, for: webView, from: frame, message: message) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        present(alert, for: webView, from: frame, message: message, then: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = NSAlert()
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        present(alert, for: webView, from: frame, message: prompt) { completionHandler($0 ? field.stringValue : nil) }
    }
}

var checkActivity: NSObjectProtocol?

/// Runs one check in a process of its own for the idle program: no window, no Dock icon.
/// Prints the answer and exits.
func runCheck(_ kind: String, _ target: String, with delegate: AppDelegate) {
    delegate.loadState()
    delegate.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760), styleMask: [], backing: .buffered, defer: true)
    delegate.window.contentView = delegate.container
    delegate.answered = { answer in
        FileHandle.standardOutput.write(Data(answer.utf8))
        exit(answer.isEmpty ? 1 : 0)
    }
    let parts = target.split(separator: "/").map(String.init)
    guard let p = delegate.profiles.first(where: { $0.id.uuidString == parts.first }) else { exit(1) }
    checkActivity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Checking for messages")
    // Ends with the program that asked, so it never outlives a reopened window.
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in if getppid() == 1 { exit(1) } }
    if kind == "--feed" {
        delegate.checkFeed(p)
    } else if parts.count == 2, let s = Int(parts[1]).flatMap(Service.init(rawValue:)) {
        let rules = #"[{"trigger":{"url-filter":".","resource-type":["image","font","media"]},"action":{"type":"block"}}]"#
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "count-only", encodedContentRuleList: rules) { list, _ in
            delegate.countOnly = list
            delegate.burst(p, s)
        }
    } else {
        exit(1)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
let arguments = CommandLine.arguments
if arguments.count == 3, ["--count", "--feed"].contains(arguments[1]) {
    app.setActivationPolicy(.prohibited)
    runCheck(arguments[1], arguments[2], with: delegate)
    app.run()
}
if arguments.count >= 3, arguments[1] == "--open" { delegate.pendingMailto = URL(string: arguments[2]) }
if arguments.count >= 3, arguments[1] == "--notification" { delegate.pendingNotification = arguments[2] }
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
