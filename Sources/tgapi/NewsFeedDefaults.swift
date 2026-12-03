import Foundation

@objc(TGExtraNewsFeedDefaults)
final class NewsFeedDefaults: NSObject {
    @objc static func applyToNode(_ node: AnyObject) {
        guard UserDefaults.standard.bool(forKey: "TGExtraNewsAddedByDefault") else { return }
        // The host initializes this Int before super.init(), then uses it to
        // configure both feed visibility and readiness after super returns.
        _ = HostValueWriter.replacing("selectedSegment", in: node, with: Int(1))
    }
}
