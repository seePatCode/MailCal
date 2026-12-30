import AppKit
import ImageIO
import UniformTypeIdentifiers
import WebKit

// What makes opening a view feel immediate: a picture of how it last looked, shown until
// the real page is usable, and a head start on loading when the pointer rests on its button.

/// Asks a page whether its main list is on screen yet. "other" means it is not showing the
/// view at all (a sign-in page, say), so nothing should cover it.
let readinessScript = """
(function () {
  if (location.protocol === 'about:') return 'wait';  // nothing has arrived yet
  function seen(q) {
    return Array.prototype.some.call(document.querySelectorAll(q), function (e) { return e.offsetHeight > 8 && e.getClientRects().length > 0; });
  }
  var home = true, ready;
  switch (location.hostname) {
  case 'mail.google.com':
    if (!/^\\/mail\\//.test(location.pathname)) return 'other';
    home = /^(#inbox)?$/.test(location.hash);
    ready = !seen('#loading') && (home ? seen('[role="main"] tr.zA, [role="main"] td.TC')
      : /\\/[0-9a-zA-Z]{12,}$/.test(location.hash) ? seen('[role="main"] h2.hP') : seen('[role="main"]'));
    break;
  case 'calendar.google.com':
    if (!/^\\/calendar\\//.test(location.pathname)) return 'other';
    ready = seen('[role="main"] [role="gridcell"], [role="main"] [data-datekey]');
    break;
  case 'messages.google.com':
    if (!/^\\/web\\/conversations/.test(location.pathname)) return document.readyState === 'complete' ? 'other' : 'wait';
    ready = seen('mws-conversation-list-item');
    break;
  case 'www.messenger.com':
    if (document.querySelector('input[type="password"]')) return 'other';
    ready = seen('a[href*="/t/"]');
    break;
  case 'mail.hostinger.com': case 'calendar.hostinger.com':
    if (document.querySelector('input[type="password"]')) return 'other';
    ready = document.readyState === 'complete';
    break;
  default: return 'other';
  }
  // A question that needs answering, or a message being written: show it, don't picture it.
  if (seen('[role="dialog"], mat-dialog-container')) return 'ready';
  return ready ? (home ? 'home' : 'ready') : 'wait';
})()
"""

/// Pictures of views as they last looked. They show whatever was on screen, mail included,
/// so they are readable only by this user, left out of backups and deleted with the profile.
final class Frames {
    let folder: URL
    static let shelfLife: TimeInterval = 3 * 24 * 3600
    /// Writes and deletions happen in the order they were asked for.
    private let disk = DispatchQueue(label: "local.mailcal.frames", qos: .userInitiated)

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MailCal/frames")) {
        self.folder = folder
    }

    var on: Bool {
        get { UserDefaults.standard.object(forKey: "frames") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "frames"); if !newValue { forget() } }
    }

    private func file(_ key: String, _ dark: Bool) -> URL {
        folder.appendingPathComponent(key.replacingOccurrences(of: "/", with: "-") + (dark ? "-dark" : "") + ".jpg")
    }

    func save(_ image: CGImage, for key: String, dark: Bool) { disk.async { self.write(image, key, dark) } }

    private func write(_ image: CGImage, _ key: String, _ dark: Bool) {
        guard on, Frames.worthKeeping(image) else { return }
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var place = folder, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { return }
        let target = file(key, dark), draft = folder.appendingPathComponent(UUID().uuidString)
        // Private from the first byte, then moved into place whole.
        guard files.createFile(atPath: draft.path, contents: data as Data, attributes: [.posixPermissions: 0o600]) else { return }
        if rename(draft.path, target.path) != 0 { try? files.removeItem(at: draft) }
    }

    /// The picture for a view, if it is recent and was taken at exactly this size.
    func load(_ key: String, dark: Bool, pixels: CGSize) -> CGImage? {
        let url = file(key, dark)
        guard on, let made = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
        guard Date().timeIntervalSince(made) < Frames.shelfLife else { try? FileManager.default.removeItem(at: url); return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              abs(CGFloat(image.width) - pixels.width) <= 2, abs(CGFloat(image.height) - pixels.height) <= 2 else { return nil }
        return image
    }

    /// Deletes the pictures of one view or profile, or all of them.
    func forget(_ prefix: String = "") {
        let match = prefix.replacingOccurrences(of: "/", with: "-")
        disk.sync { for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where match.isEmpty || url.lastPathComponent.hasPrefix(match) { try? FileManager.default.removeItem(at: url) } }
    }

    /// A view that was hidden or torn down mid-picture comes back as one flat colour.
    static func worthKeeping(_ image: CGImage) -> Bool {
        let side = 24
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let small = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        small.interpolationQuality = .medium
        small.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let bytes = small.data?.assumingMemoryBound(to: UInt32.self) else { return false }
        return Set((0..<side * side).map { bytes[$0] }).count > 12
    }
}

/// Covers a page with its last picture. It takes clicks so none reach a half-loaded page.
final class FrameView: NSView {
    let key: String
    init(_ image: CGImage, key: String, frame: NSRect) {
        self.key = key
        super.init(frame: frame)
        wantsLayer = true
        layer?.contents = image
        layer?.contentsGravity = .resize
        autoresizingMask = [.width, .height]
        setAccessibilityHidden(true)
    }
    required init?(coder: NSCoder) { nil }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func scrollWheel(with event: NSEvent) {}
}

extension AppDelegate {
    var isDark: Bool { NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    // MARK: Pictures

    /// Puts up the last picture of a view that is not usable yet. True if there was one.
    @discardableResult
    func showFrame(for tab: Tab) -> Bool {
        guard !tab.ready, tab.failure == nil, let k = tabs.first(where: { $0.value === tab })?.key else {
            dropFrame(animated: false)
            return false
        }
        return cover(k)
    }

    @discardableResult
    func cover(_ k: String) -> Bool {
        if outdated(k) {
            dropFrame(animated: false)
            return false
        }
        if frameView?.key == k { return true }
        dropFrame(animated: false)
        let scale = window.backingScaleFactor, size = container.bounds.size
        guard let image = frames.load(k, dark: isDark, pixels: CGSize(width: size.width * scale, height: size.height * scale)) else { return false }
        let view = FrameView(image, key: k, frame: container.bounds)
        container.addSubview(view, positioned: .below, relativeTo: progressBar)
        frameView = view
        edges[k] = edges[k] ?? topEdge(of: image)
        return true
    }

    /// The number on the sidebar entry or profile that a view's key stands for.
    private func badge(_ k: String) -> Int {
        let parts = k.split(separator: "/")
        guard parts.count == 2, let id = UUID(uuidString: String(parts[0])), let s = Int(parts[1]).flatMap(Service.init) else { return 0 }
        return s == .mail ? unreadCounts[id] ?? 0 : s.standalone ? textCounts[k] ?? 0 : 0
    }

    /// Whether something arrived after a view's picture was taken. Showing it would hide
    /// the very thing its badge announces.
    func outdated(_ k: String) -> Bool { badge(k) > framedCounts[k] ?? 0 }

    /// The first thing drawn when MailCal opens: the window as you left it. Making the page's
    /// own view takes longer than all of this, so it comes after.
    func openWindow() {
        if pendingMailto == nil, pendingNotification == nil, cover(key(profiles[current], service)) { updateTint() }
        updateTitle()
        rebuildSidebar()
        window.makeKeyAndOrderFront(nil)
        CATransaction.flush()
    }

    // MARK: Matching the page's edge

    /// The colour along the very top of a page, if it is one colour from side to side.
    func topEdge(of image: CGImage) -> NSColor? {
        let spots = 9
        guard let strip = image.cropping(to: CGRect(x: 0, y: 1, width: image.width, height: 1)),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: spots, height: 1, bitsPerComponent: 8, bytesPerRow: spots * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .none
        c.draw(strip, in: CGRect(x: 0, y: 0, width: spots, height: 1))
        guard let p = c.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        for i in 1..<spots { for n in 0..<3 where abs(Int(p[i * 4 + n]) - Int(p[n])) > 10 { return nil } }
        return NSColor(srgbRed: CGFloat(p[0]) / 255, green: CGFloat(p[1]) / 255, blue: CGFloat(p[2]) / 255, alpha: 1)
    }

    /// Reads that colour from the page now showing, so the strip above it can match.
    func readEdge(_ tab: Tab) {
        guard tab === currentTab, let k = tabs.first(where: { $0.value === tab })?.key else { return }
        let how = WKSnapshotConfiguration()
        how.rect = NSRect(x: 0, y: 0, width: tab.bounds.width, height: 4)
        how.afterScreenUpdates = false
        tab.takeSnapshot(with: how) { [weak self, weak tab] image, _ in
            guard let self, let tab, tab === self.currentTab, self.tabs[k] === tab,
                  let image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            let edge = self.topEdge(of: image)
            guard edge != self.edges[k] else { return }
            self.edges[k] = edge
            self.updateTint()
        }
    }

    func dropFrame(animated: Bool) {
        guard let view = frameView else { return }
        frameView = nil
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return view.removeFromSuperview() }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            view.animator().alphaValue = 0
        }, completionHandler: { view.removeFromSuperview() })
    }

    /// Watches a new page until its list is on screen, then uncovers it.
    func watch(_ tab: Tab, since start: Date = Date()) {
        guard !tab.ready, tab.failure == nil, tabs.values.contains(where: { $0 === tab }) else { return }
        guard Date().timeIntervalSince(start) < 8 else { return becameReady(tab) }
        tab.evaluateJavaScript(readinessScript) { [weak self, weak tab] result, _ in
            guard let self, let tab else { return }
            let state = result as? String ?? "wait"
            if state == "wait" || tab.url == nil {
                return DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.watch(tab, since: start) }
            }
            // Not the view itself, so a picture of the view would be misleading, now or later.
            if state == "other", let k = self.tabs.first(where: { $0.value === tab })?.key { self.frames.forget(k) }
            self.becameReady(tab)
            if state == "home" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self, weak tab] in tab.map { self?.picture($0) } }
            }
        }
    }

    func becameReady(_ tab: Tab) {
        guard !tab.ready else { return }
        tab.ready = true
        reveal(tab)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.warmNext() }
        if tab === currentTab {
            dropFrame(animated: true)
            dropPreview()
            readEdge(tab)
        }
    }

    /// Takes a new picture of a view that is on screen and showing its main list.
    func picture(_ tab: Tab, leaving: Bool = false) {
        guard frames.on, tab.ready, tab.failure == nil, tab === currentTab || leaving, findBar.isHidden,
              window.isVisible, !window.isMiniaturized, let k = tabs.first(where: { $0.value === tab })?.key else { return }
        let dark = isDark, count = badge(k)
        // Taken first, as the view may be about to be hidden, and kept only if it is worth it.
        let how = WKSnapshotConfiguration()
        how.afterScreenUpdates = false
        tab.takeSnapshot(with: how) { [weak self, weak tab] image, _ in
            guard let tab, let image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            tab.evaluateJavaScript(readinessScript) { state, _ in
                guard let self, state as? String == "home", self.tabs[k] === tab else { return }
                self.frames.save(image, for: k, dark: dark)
                self.framedCounts[k] = count
                UserDefaults.standard.set(self.framedCounts, forKey: "framedCounts")
            }
        }
    }

    // MARK: Head start

    /// The view a sidebar button would open.
    func target(at point: NSPoint) -> (Int, Service)? {
        guard let button = rail.subviews.last(where: { $0 is NSButton && $0.frame.contains(point) }) as? NSButton else { return nil }
        switch button.action {
        case #selector(pickTab(_:)):
            guard profiles.indices.contains(button.tag / 4), let s = Service(rawValue: button.tag % 4) else { return nil }
            return (button.tag / 4, s)
        case #selector(pickProfileButton(_:)):
            return profiles.indices.contains(button.tag) ? (button.tag, service.standalone ? .mail : service) : nil
        default: return nil
        }
    }

    /// The pointer moved over the sidebar, or left it (nil). Resting on a button for a moment
    /// starts loading its view.
    func pointer(at point: NSPoint?) {
        hoverRow(at: point)
        let aim = point.flatMap(target).map { key(profiles[$0.0], $0.1) }
        guard aim != aimedAt else { return }
        aimedAt = aim
        guard let aim, let point, let (i, s) = target(at: point) else { return }
        let id = profiles[i].id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.aimedAt == aim, let p = self.profiles.first(where: { $0.id == id }) else { return }
            self.headStart(p, s)
        }
    }

    /// Loads a view that will probably be opened. It is thrown away if it isn't, soon after.
    func headStart(_ p: Profile, _ s: Service) {
        let k = key(p, s)
        guard tabs[k] == nil, early.isEmpty, !shortOfMemory, freeMemory() > 15, opened.contains(p.id.uuidString) else { return }
        let seen = feedSeen[p.id], checked = lastBurst[k]
        early.insert(k)
        let view = tab(p, s)
        DispatchQueue.main.asyncAfter(deadline: .now() + headStartLimit) { [weak self, weak view] in
            guard let self, self.early.remove(k) != nil, let view, self.tabs[k] === view else { return }
            self.burstSeen[k] = nil
            self.close(view, key: k)
            self.lastBurst[k] = checked  // a glance that was dropped is not a check
            if s == .mail { self.feedSeen[p.id] = self.feedSeen[p.id] ?? seen }
        }
    }

    /// In "Keep Every Page Ready", loads the views you haven't opened yet, one at a time and
    /// only while there is plenty of memory to spare.
    func warmNext() {
        guard memory == .ready, answered == nil, !shortOfMemory, freeMemory() > 40, window.isVisible,
              tabs.values.allSatisfy(\.ready) else { return }
        for p in profiles where opened.contains(p.id.uuidString) && !signedOut.contains(p.id) {
            for s in [Service.mail, .calendar] + p.chats where tabs[key(p, s)] == nil {
                _ = tab(p, s)
                return
            }
        }
    }
}
