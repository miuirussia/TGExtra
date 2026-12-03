#if canImport(UIKit)
import UIKit
import ObjectiveC

@objc(TGExtraSettingsV2Bridge)
final class SettingsV2Bridge: NSObject {
    private final class LayoutState: NSObject {
        var button: UIButton?
        var shifted: [(UIView, CGAffineTransform)] = []
        var savedAccessibilityElements: [Any]?
        var restoresAccessibility = false
        var dragging: Bool?
        var joinedLayer: CALayer?
        var joinedCorners: CACornerMask = []
        var pending = false
        var updating = false
    }

    private static var stateKey: UInt8 = 0

    private static func state(for stack: UIView) -> LayoutState {
        if let state = objc_getAssociatedObject(stack, &stateKey) as? LayoutState { return state }
        let state = LayoutState()
        objc_setAssociatedObject(stack, &stateKey, state, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return state
    }

    private static func field(_ name: String, _ value: Any) -> Any? {
        HostValueReader.storedField(name, in: value).map(HostValueReader.unwrapOptional)
    }

    private static func screen(above view: UIView) -> UIView? {
        var parent = view.superview
        while let current = parent {
            if String(reflecting: type(of: current)).hasSuffix(".SettingsScreenComponent.View") { return current }
            parent = current.superview
        }
        return nil
    }

    @objc static func prepareStack(_ stack: UIView) {
        guard let screen = screen(above: stack),
              let core = field("core", screen), let scroller = field("pageScroller", core) as? UIView else { return }
        let state = state(for: stack)
        state.joinedLayer?.maskedCorners = state.joinedCorners
        state.joinedLayer = nil
        for (view, transform) in state.shifted { view.transform = transform }
        state.shifted.removeAll()
        if state.restoresAccessibility {
            stack.accessibilityElements = state.savedAccessibilityElements
            state.restoresAccessibility = false
        }
        state.button?.isHidden = true
        state.pending = true
        // The host briefly restores its unextended height before setting the
        // content bounds. Keep that intermediate height from clamping a page
        // already scrolled to the bottom; restore the actual drag state below.
        if state.dragging == nil, let dragging = field("isDragging", scroller) as? Bool,
           HostValueWriter.replacing("isDragging", in: scroller, with: true) != nil {
            state.dragging = dragging
        }
    }

    @objc static func updateContentView(_ content: UIView) {
        guard let screen = screen(above: content), let core = field("core", screen),
              let ownedContent = field("pageContentView", core) as? UIView, ownedContent === content,
              let stack = field("sectionStackView", screen) as? UIView,
              let scroller = field("pageScroller", core) as? UIView else { return }
        let state = state(for: stack)
        // The same bounds setter also carries the expanded avatar's shift on
        // every scroll. Only the bounds write after a stack update is a layout.
        guard state.pending, !state.updating else { return }
        state.pending = false
        state.updating = true
        defer {
            if let dragging = state.dragging {
                _ = HostValueWriter.replacing("isDragging", in: scroller, with: dragging)
                state.dragging = nil
            }
            // ProfilePageScroller observes viewport size changes to refresh its
            // engine's edges. Both writes finish before UIKit can draw a frame.
            var bounds = scroller.bounds
            bounds.size.width += 1.0
            UIView.performWithoutAnimation {
                let original = scroller.bounds
                scroller.bounds = bounds
                scroller.bounds = original
            }
            state.updating = false
        }
        guard !stack.isHidden, stack.alpha > 0.0,
              let hostHeight = field("contentHeight", scroller) as? CGFloat else { return }

        let cards = stack.subviews.filter {
            !$0.isHidden && $0.alpha > 0.0 && String(reflecting: type(of: $0)).hasSuffix(".ProfileInfoCardView")
        }
        func rows(_ card: UIView) -> [String: UIView] {
            field("rowViews", card) as? [String: UIView] ?? [:]
        }
        guard var anchor = cards.first(where: { rows($0)["myProfile"] != nil }),
              let profileRow = rows(anchor)["myProfile"] else { return }
        let profileCard = anchor
        for card in cards where card.frame.minY >= anchor.frame.maxY {
            if rows(card).values.contains(where: {
                ["swiftgram", "swiftgram pro"].contains(($0.accessibilityLabel ?? "").lowercased())
            }) { anchor = card }
        }
        let reference = rows(anchor).values.max(by: { $0.frame.maxY < $1.frame.maxY }) ?? profileRow
        let rowFrame = reference.convert(reference.bounds, to: stack)
        let height = max(44.0, rowFrame.height)
        let spacing: CGFloat = anchor === profileCard ? 16.0 : 0.0
        let offset = height + spacing
        guard rowFrame.width > 0.0,
              let buttonClass = NSClassFromString("TGExtraSettingsButton") as? UIButton.Type else { return }
        let button = state.button ?? buttonClass.init(frame: .zero)
        guard button.responds(to: NSSelectorFromString("matchSettingsV2Row:")) else { return }
        guard HostValueWriter.replacing("contentHeight", in: scroller, with: hostHeight + offset) != nil else { return }
        state.button = button
        if button.superview !== stack { stack.insertSubview(button, aboveSubview: anchor) }
        button.setValue(screen, forKey: "profileSourceNode")
        button.perform(NSSelectorFromString("matchSettingsV2Row:"), with: reference)
        if anchor !== profileCard, button.responds(to: NSSelectorFromString("joinSettingsV2Card:")) {
            if let layer = anchor.layer.sublayers?.first(where: { $0 is CAGradientLayer }) {
                state.joinedLayer = layer
                state.joinedCorners = layer.maskedCorners
            }
            button.perform(NSSelectorFromString("joinSettingsV2Card:"), with: anchor)
        }
        let bottom = anchor.frame.maxY
        for view in stack.subviews where view !== button && view.frame.minY >= bottom {
            state.shifted.append((view, view.transform))
            view.transform = view.transform.translatedBy(x: 0.0, y: offset)
        }
        button.frame = CGRect(x: rowFrame.minX, y: bottom + spacing, width: rowFrame.width, height: height)
        button.isHidden = false
        state.savedAccessibilityElements = stack.accessibilityElements
        state.restoresAccessibility = true
        stack.accessibilityElements = stack.subviews.filter { !$0.isHidden }.sorted { $0.frame.minY < $1.frame.minY }
    }
}
#endif
