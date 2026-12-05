import Foundation

@objc(TGExtraCallTargets)
final class CallTargets: NSObject {
    @objc static func hasCurrentCall(_ manager: Any) -> Bool {
        for field in ["currentCallValue", "currentGroupCallValue"] {
            guard let value = HostValueReader.storedField(field, in: manager) else { continue }
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle != .optional || !mirror.children.isEmpty { return true }
        }
        return false
    }
}
