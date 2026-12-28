import AppKit
import WebKit

// Opening one message, from a notification or the Dock menu: Gmail's print page shows it
// almost at once, and the full Gmail takes its place as soon as it has the message open.

/// The hexadecimal message number Gmail's pages use, from a feed entry's id.
func messageNumber(_ feedID: String) -> String? {
    guard feedID.hasPrefix("tag:gmail.google.com,"), let last = feedID.split(separator: ":").last,
          let n = UInt64(last) else { return nil }
    return String(n, radix: 16)
}

/// A page with only one conversation in it. Its own scripts never run.
final class MessagePreview: WKWebView, WKNavigationDelegate {
    var opened: ((URL) -> Void)?   // a link in the message was clicked
    var shown: (() -> Void)?
    var gone: (() -> Void)?        // it could not be shown; Gmail itself carries on

    /// Plain system type on a clean sheet, in place of the print page's bare tables. Mail is
    /// designed for white paper, so the sheet stays white whatever the window around it is.
    static let style = """
    (function () {
      if (location.hostname !== 'mail.google.com') return;
      var css = document.createElement('style');
      css.textContent = `
        :root { color-scheme: light dark; --back: #f5f5f7; --ink: #1d1d1f; --quiet: #6e6e73; }
        @media (prefers-color-scheme: dark) { :root { --back: #1e1e20; --ink: #f5f5f7; --quiet: #98989d; } }
        html { background: var(--back); }
        body { margin: 0; padding: 30px 32px 60px; background: transparent !important; color: var(--ink); }
        body, td, div, p, a, font { font-family: -apple-system, system-ui, sans-serif; }
        .bodycontainer > table, hr { display: none; }
        .maincontent { max-width: 720px; margin: 0 auto; }
        .maincontent > table:not(.message) { margin: 0 0 20px 22px; }
        .maincontent > table:not(.message) font[size="+1"] b { font-size: 22px; font-weight: 600; line-height: 1.3; }
        .maincontent > table:not(.message) font[size="-1"] { display: inline-block; margin-top: 5px; font-size: 12px; color: var(--quiet); }
        table.message { margin-top: 12px; padding: 18px 22px 10px; background: #fff; color: #1d1d1f; color-scheme: light;
                        border-radius: 12px; box-shadow: 0 0 0 .5px rgba(0,0,0,.12), 0 1px 2px rgba(0,0,0,.06); }
        table.message > tbody > tr:first-child font { font-size: 13px; color: #6e6e73; }
        table.message > tbody > tr:first-child b { font-weight: 600; color: #1d1d1f; }
        table.message > tbody > tr:first-child td[align=right] font { font-size: 12px; }
        table.message .recipient { color: #6e6e73; font-size: 12px; line-height: 1.5; }
        table.message > tbody > tr > td > table > tbody > tr > td { padding: 14px 0 10px; }
        table.message > tbody > tr > td > table > tbody > tr > td > div > font { font-size: 14px; line-height: 1.5; }
        table.message img { max-width: 100%; }
        @media (prefers-color-scheme: dark) {
          table.message.plain { background: #2c2c2e; color: #f2f2f7; color-scheme: dark; box-shadow: 0 0 0 1px rgba(255,255,255,.08); }
          table.message.plain > tbody > tr:first-child b { color: #f2f2f7; }
          table.message.plain > tbody > tr:first-child font, table.message.plain .recipient { color: #a1a1a6; }
          table.message.plain a:link { color: #6cb0ff; }
        }`;
      (document.head || document.documentElement).appendChild(css);
      // Mail that brings its own design keeps its white paper. Plain writing follows the
      // window into dark mode. A reply address is shown only when it isn't the sender's.
      Array.prototype.forEach.call(document.querySelectorAll('table.message'), function (m) {
        var body = m.querySelector('table'), from = m.querySelector('font');
        if (body && !body.querySelector('table, img, style, [bgcolor], [color], [style*="color"], [style*="background"]')) m.classList.add('plain');
        function address(e) {  // the last one, so an address posing as a name is not taken for it
          var all = e && e.textContent.toLowerCase().match(/[^\\s<>:,]+@[^\\s<>,]+/g);
          return all && all[all.length - 1];
        }
        var reply = m.querySelector('.replyto');
        if (reply && address(reply) && address(reply) === address(from)) reply.style.display = 'none';
      });
    })()
    """

    static func address(_ number: String) -> URL {
        URL(string: "https://mail.google.com/mail/u/0/?ui=2&view=pt&search=all&th=\(number)")!
    }

    init(_ number: String, store: WKWebsiteDataStore, frame: NSRect) {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = store
        cfg.applicationNameForUserAgent = "Version/18.5 Safari/605.1.15"
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        cfg.userContentController.addUserScript(WKUserScript(source: MessagePreview.style, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        super.init(frame: frame, configuration: cfg)
        autoresizingMask = [.width, .height]
        alphaValue = 0
        navigationDelegate = self
        load(URLRequest(url: MessagePreview.address(number)))
    }
    required init?(coder: NSCoder) { nil }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if action.navigationType == .linkActivated {
            if let url { opened?(url) }
            return decisionHandler(.cancel)
        }
        let print = url?.scheme == "https" && url?.host == "mail.google.com" && url?.query?.contains("view=pt") == true
        guard action.targetFrame?.isMainFrame == true, print else {
            if action.targetFrame?.isMainFrame == true { gone?() }  // sent to sign in, for instance
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let ok = (response.response as? HTTPURLResponse)?.statusCode == 200 && response.canShowMIMEType
        if !ok { gone?() }
        decisionHandler(ok ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        evaluateJavaScript("!!document.querySelector('table.message')") { [weak self] there, _ in
            if there as? Bool == true { self?.shown?() } else { self?.gone?() }
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { gone?() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { gone?() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { gone?() }
}

extension AppDelegate {
    /// Brings one message forward in the full Gmail, showing it straight away if Gmail has to
    /// load first.
    func openMail(_ p: Profile, _ number: String) {
        guard let i = profiles.firstIndex(where: { $0.id == p.id }) else { return }
        let k = key(p, .mail)
        current = i
        service = .mail
        early.remove(k)
        if let open = tabs[k], open.revealed, open.url?.host == Provider.google.host(.mail) {
            open.evaluateJavaScript("location.hash = '#all/\(number)'")
            return show(covered: false)
        }
        if let open = tabs[k] {
            guard !open.revealed else { return show() }  // on a sign-in page
            close(open, key: k)  // nothing has been shown yet, so nothing is lost
        }
        _ = tab(p, .mail, at: URL(string: "https://mail.google.com/mail/u/0/#all/\(number)")!)
        show(covered: false)
        preview(p, number)
    }

    func preview(_ p: Profile, _ number: String) {
        guard let under = tabs[key(p, .mail)] else { return }
        let view = MessagePreview(number, store: store(p.id), frame: container.bounds)
        view.pageZoom = zoom
        view.opened = { [weak self, weak under] url in
            guard let self, let under else { return }
            if url.scheme?.lowercased() == "mailto" { self.compose(url, in: p) } else { self.openInChrome(url, from: under) }
        }
        view.gone = { [weak self, weak view] in if self?.messagePreview === view { self?.dropPreview() } }
        view.shown = { [weak self, weak view] in
            guard let self, let view, self.messagePreview === view else { return }
            view.alphaValue = 1
            self.updatePlaceholder()
            self.updateProgress()
        }
        container.addSubview(view, positioned: .below, relativeTo: progressBar)
        messagePreview = view
    }

    func dropPreview() {
        guard let view = messagePreview else { return }
        messagePreview = nil
        view.navigationDelegate = nil
        view.stopLoading()
        view.removeFromSuperview()
        updatePlaceholder()
    }

    // MARK: Dock menu

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        unreadMenu(handoff(), target: self, action: #selector(openFromDock(_:)))
    }

    @objc func openFromDock(_ sender: NSMenuItem) {
        guard let nid = sender.representedObject as? String else { return }
        openNotification(nid)
    }
}
