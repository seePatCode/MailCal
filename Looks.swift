import AppKit

// Small pieces of the app's own look: the sidebar's badges, names and motion, the loading
// line and the page shown when something can't be opened.

var stillness: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

/// Lets a view settle into place from a slightly different size, about its own centre.
func spring(_ view: NSView, from scale: CGFloat) {
    guard let layer = view.layer, !stillness() else { return }
    let x = view.bounds.midX, y = view.bounds.midY
    let small = CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(x, y, 0), scale, scale, 1), -x, -y, 0)
    let settle = CASpringAnimation(keyPath: "transform")
    settle.fromValue = small
    settle.toValue = CATransform3DIdentity
    settle.damping = 13
    settle.stiffness = 320
    settle.mass = 1
    settle.duration = settle.settlingDuration
    layer.add(settle, forKey: "spring")
}

/// Cuts a gap for a badge out of the picture beneath it, so the sidebar shows through and
/// the badge stays crisp over any photo and any background.
func cutOut(_ badge: NSRect, from picture: NSView) {
    let hole = picture.convert(badge, from: picture.superview).insetBy(dx: -2, dy: -2)
    let path = CGMutablePath()
    path.addRect(picture.bounds)
    path.addRoundedRect(in: hole, cornerWidth: min(hole.width, hole.height) / 2, cornerHeight: hole.height / 2)
    let mask = CAShapeLayer()
    mask.frame = picture.bounds
    mask.path = path
    mask.fillRule = .evenOdd
    picture.layer?.mask = mask
}

/// Text fields draw from the top; a count belongs in the middle of its badge.
final class CentredCell: NSTextFieldCell {
    override func drawInterior(withFrame frame: NSRect, in view: NSView) {
        let text = attributedStringValue, size = text.size()
        text.draw(at: NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
    }
}

/// A red count in the corner of a sidebar picture.
func badgeLabel(_ count: Int, right: CGFloat, top: CGFloat) -> NSTextField {
    let badge = NSTextField(labelWithString: "")
    badge.cell = CentredCell(textCell: count > 999 ? "999+" : "\(count)")
    badge.font = .monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
    badge.textColor = .white
    badge.alignment = .center
    badge.wantsLayer = true
    badge.layer?.backgroundColor = NSColor.systemRed.cgColor
    badge.layer?.cornerRadius = 7.5
    badge.layer?.masksToBounds = true
    let width = max(15, badge.intrinsicContentSize.width + 5)
    badge.frame = NSRect(x: right - width, y: top, width: width, height: 15)
    badge.toolTip = "\(count) unread"
    return badge
}

/// A name under a sidebar picture. One too long for its place is set in narrower letters,
/// which fits more of it, before anything is left out.
func nameLabel(_ text: String, selected: Bool, frame: NSRect) -> NSTextField {
    let name = NSTextField(labelWithString: text), weight: NSFont.Weight = selected ? .semibold : .medium
    name.font = .systemFont(ofSize: 10, weight: weight)
    if name.intrinsicContentSize.width > frame.width { name.font = .systemFont(ofSize: 10, weight: weight, width: .condensed) }
    name.textColor = selected ? .labelColor : .secondaryLabelColor
    name.lineBreakMode = .byTruncatingTail
    name.allowsDefaultTighteningForTruncation = true
    name.alignment = .center
    name.frame = frame
    return name
}

/// The thin line that shows a page loading: bright at its leading end, fading behind.
final class LoadingLine: NSView {
    override func makeBackingLayer() -> CALayer {
        let line = CAGradientLayer()
        line.startPoint = CGPoint(x: 0, y: 0.5)
        line.endPoint = CGPoint(x: 1, y: 0.5)
        line.cornerRadius = 1
        return line
    }
    func colour(_ accent: NSColor) {
        (layer as? CAGradientLayer)?.colors = [0.0, 0.55, 1.0].map { accent.withAlphaComponent($0).cgColor }
    }
}

/// The sidebar's scroller. Whatever runs past its ends fades away instead of being cut off,
/// and never shows through beneath the window's own buttons.
final class RailScroll: NSScrollView {
    var topRoom: CGFloat = 28  // the height of the window's buttons
    private let fade = CAGradientLayer()

    override func reflectScrolledClipView(_ clip: NSClipView) {
        super.reflectScrolledClipView(clip)
        updateFade()
    }
    override func layout() {
        super.layout()
        updateFade()
    }
    var fadesTop: Bool { contentView.bounds.minY > 0.5 }
    var fadesBottom: Bool { (documentView?.frame.height ?? 0) - contentView.bounds.maxY > 0.5 }

    func updateFade() {
        wantsLayer = true
        guard bounds.height > 0, fadesTop || fadesBottom else { layer?.mask = nil; return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        // From the top of the view down, whichever way its layer counts.
        let flipped = layer?.contentsAreFlipped() == true
        fade.startPoint = CGPoint(x: 0.5, y: flipped ? 0 : 1)
        fade.endPoint = CGPoint(x: 0.5, y: flipped ? 1 : 0)
        let clear = NSColor.clear.cgColor, solid = NSColor.black.cgColor, h = bounds.height
        fade.colors = [fadesTop ? clear : solid, fadesTop ? clear : solid, solid, solid, fadesBottom ? clear : solid]
        fade.locations = [0, topRoom / h, (topRoom + 16) / h, 1 - 36 / h, 1].map { NSNumber(value: Double($0)) }
        layer?.mask = fade
        CATransaction.commit()
    }
}

extension AppDelegate {
    /// Moves the one selection card to a sidebar entry.
    func glideSelection(to target: NSRect) {
        selectionCard.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.09).cgColor
        guard !selectionCard.frame.isEmpty, !stillness(), window.isVisible else { return selectionCard.frame = target }
        guard selectionCard.frame != target else { return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.26
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            selectionCard.animator().frame = target
        }
    }

    /// Adds a count to a sidebar picture, with a small pop when it has just gone up.
    func addBadge(_ count: Int, over picture: NSView, key k: String) {
        defer { shownBadges[k] = count }
        guard count > 0 else { return }
        let wide = count > 999  // moved out a little, clear of a letter in the middle
        let badge = badgeLabel(count, right: picture.frame.maxX + (wide ? 14 : 10), top: picture.frame.minY - (wide ? 8 : 6))
        cutOut(badge.frame, from: picture)
        rail.addSubview(badge)
        if let before = shownBadges[k], count > before, window.isVisible { spring(badge, from: 0.5) }
    }

    /// Lights the entry under the pointer and brings up its icons. Nil when it leaves.
    func hoverRow(at point: NSPoint?) {
        hoverPoint = point
        let row = point.flatMap { p in railRows.firstIndex { $0.frame.contains(p) } }
        for (i, entry) in railRows.enumerated() {
            for icon in entry.icons where !icon.isOn {
                icon.contentTintColor = .labelColor.withAlphaComponent(i == row || entry.selected ? 0.8 : 0.45)
            }
        }
        let lit = row.map { railRows[$0] }.flatMap { $0.selected ? nil : $0 }
        rail.effectiveAppearance.performAsCurrentDrawingAppearance {
            hoverCard.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.045).cgColor
        }
        if let lit { hoverCard.frame = lit.frame }
        let alpha: CGFloat = lit == nil ? 0 : 1
        guard hoverCard.alphaValue != alpha else { return }
        if stillness() { hoverCard.alphaValue = alpha; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            hoverCard.animator().alphaValue = alpha
        }
    }

    /// The account in bold and the view beside it, quieter. They dim with the window's buttons.
    func drawTitle(_ name: String, _ view: String) {
        let title = NSMutableAttributedString(string: "  " + name, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
        title.append(NSAttributedString(string: "  " + view, attributes: [
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]))
        titleLabel.attributedStringValue = title
        titleLabel.sizeToFit()
        titleLabel.alphaValue = window.isKeyWindow ? 1 : 0.75
    }

    /// What stands in for a page that couldn't be opened.
    func describeFailure(_ failure: String, code: Int) {
        let offline = code == NSURLErrorNotConnectedToInternet
        let unreachable = [NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed, NSURLErrorTimedOut].contains(code)
        statusIcon.image = NSImage(systemSymbolName: offline ? "wifi.slash" : "exclamationmark.triangle", accessibilityDescription: nil)
        statusLabel.stringValue = offline ? "You’re Offline" : "Couldn’t Open \(service.label)"
        statusDetail.stringValue = offline ? "Connect to the internet, then try again."
            : unreachable ? "MailCal can’t reach \(service.label) right now." : failure
    }
}
