import Foundation

struct Number32 { let rawValue: Int32 }
struct Number64 { let rawValue: Int64 }
struct PeerId { let namespace: Number32; let id: Number64 }
struct MessageId: Equatable {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
    static func == (l: Self, r: Self) -> Bool {
        l.peerId.namespace.rawValue == r.peerId.namespace.rawValue && l.peerId.id.rawValue == r.peerId.id.rawValue && l.namespace == r.namespace && l.id == r.id
    }
}
struct Message { let id: MessageId }
enum Content { case message(message: Message, read: Bool, selection: Int, attributes: Int, location: Int?); case group(messages: [(Message, Bool, Int, Int, Int?)]) }
struct Account { let basePath: String }
struct Context { let account: Account }
final class Transition {}
final class Updates { var ids: [MessageId] = [] }
final class Interaction {
    let updates = Updates()
    var calls: [MessageId] { updates.ids }
    let requestMessageUpdate: (MessageId, Bool, Transition?) -> Void
    init() {
        let updates = self.updates
        requestMessageUpdate = { id, flag, transition in
            precondition(!flag && transition == nil)
            updates.ids.append(id)
        }
    }
}
final class Item {
    let content: Content
    let context: Context
    let controllerInteraction: Interaction
    let expectedId: MessageId
    init(id: Int32, account: String = "account-1", peer: Int64 = 42, peerNamespace: Int32 = 0, namespace: Int32 = 0, album: Bool = false) {
        let m = Message(id: MessageId(peerId: PeerId(namespace: Number32(rawValue: peerNamespace), id: Number64(rawValue: peer)), namespace: namespace, id: id))
        expectedId = m.id
        content = album ? .group(messages: [(m, false, 0, 0, nil), (m, false, 0, 0, nil)]) : .message(message: m, read: false, selection: 0, attributes: 0, location: nil)
        context = Context(account: Account(basePath: "/accounts/"+account))
        controllerInteraction = Interaction()
    }
}
class NodeBase: NSObject {
    var item: Item?
    var matchedFilterKeyword: String?
}
final class Node: NodeBase {}
struct Params { let width, left, right, available: Double; let standalone: Bool }
enum Merge: Int32 { case none, full, semantic }
struct Header { let date, topic, above, below, selectedAbove, selectedBelow: Bool }
struct Insets { let top, left, bottom, right: Double }
struct Size { let width, height: Double }
struct Layout { let contentSize: Size; let insets: Insets }
enum Animation { case none; case system(Double, AnyObject); case crossfade }
final class Apply {}
typealias HostApply = (Animation, Apply, Bool) -> Void
typealias HostLayout = (Item, Params, Merge, Merge, Header) -> (Layout, HostApply)

@_silgen_name("RunFilteredLayoutGate")
func gate(_ node: Node) -> HostLayout
@_silgen_name("SetFilteredLayoutSupported")
func setLayoutSupported(_ supported: Bool)

var destructions = 0
final class Token { deinit { destructions += 1 } }

var applied = false
@_silgen_name("MakeFilteredLayoutFixture")
func makeFixture(_ node: Node) -> HostLayout {
    let token = Token()
    return { item, params, top, bottom, header in
        withExtendedLifetime(token) {}
        precondition(item === node.item && params.width == 390 && params.left == 8 && params.right == 9 && params.available == 800 && params.standalone)
        precondition(top == .full && bottom == .semantic && header.date && !header.topic && header.above && !header.below && header.selectedAbove && !header.selectedBelow)
        return (Layout(contentSize: Size(width: params.width, height: 700), insets: Insets(top: 5, left: 6, bottom: 7, right: 8)), { _, _, synchronous in
            precondition(synchronous)
            applied = true
        })
    }
}

func layout(_ node: Node) -> Double {
    applied = false
    let wrapped = gate(node)
    let (result, apply) = wrapped(node.item!, Params(width: 390, left: 8, right: 9, available: 800, standalone: true), .full, .semantic,
        Header(date: true, topic: false, above: true, below: false, selectedAbove: true, selectedBelow: false))
    precondition(result.contentSize.width == 390 && result.insets.top == 5 && result.insets.left == 6 && result.insets.bottom == 7 && result.insets.right == 8)
    apply(.none, Apply(), true)
    precondition(applied)
    return result.contentSize.height
}

@main struct FilteredMessagesTests {
    static func main() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: FilteredMessages.preference)
        defer { defaults.removeObject(forKey: FilteredMessages.preference) }
        let node = Node()
        node.item = Item(id: 1)
        node.matchedFilterKeyword = "filter"
        precondition(!defaults.bool(forKey: FilteredMessages.preference))
        precondition(layout(node) == 700 && FilteredMessages.state(from: node) == nil)
        defaults.set(true, forKey: FilteredMessages.preference)
        setLayoutSupported(false)
        precondition(!FilteredMessages.isSupported() && layout(node) == 700 && FilteredMessages.state(from: node) == nil,
                     "An unavailable or partial native adapter must preserve the original layout")
        setLayoutSupported(true)
        precondition(layout(node) == 44, "Matched post must use compact height")
        precondition(FilteredMessages.toggle(node: node))
        precondition(node.item!.controllerInteraction.calls.count == 1)
        precondition(node.item!.controllerInteraction.calls.last == node.item!.expectedId, "Preserve the complete native MessageId")
        precondition(layout(node) == 744)
        precondition(FilteredMessages.toggle(node: node) && layout(node) == 44)
        precondition(FilteredMessages.toggle(node: node) && layout(node) == 744)
        let other = Node()
        other.matchedFilterKeyword = "filter"
        other.item = Item(id: 1)
        precondition(layout(other) == 744, "Keep expansion across reused views")
        for item in [Item(id: 1, account: "account-2"), Item(id: 1, peer: 43), Item(id: 1, peerNamespace: 2), Item(id: 1, namespace: 1), Item(id: 2), Item(id: 3, album: true)] {
            other.item = item
            precondition(layout(other) == 44, "Isolate identities and collapse whole albums")
            precondition(FilteredMessages.toggle(node: other) && item.controllerInteraction.calls.last == item.expectedId,
                         "Update the exact source peer and message across all namespaces")
        }
        other.item = Item(id: 50)
        precondition(!FilteredMessages.toggle(node: other), "A reused node must not toggle its old binding")
        other.matchedFilterKeyword = nil
        precondition(layout(other) == 700 && FilteredMessages.state(from: other) == nil)
        let oldKey = FilteredMessages.state(from: node)!["key"] as! String
        defaults.set(false, forKey: FilteredMessages.preference)
        precondition(layout(node) == 700 && !FilteredMessages.toggle(node: node))
        precondition(FilteredMessages.matches(node: node, messageKey: oldKey), "Identify the same filtered post after disabling")
        precondition(!FilteredMessages.matches(node: other, messageKey: oldKey), "Do not restore another message's dimming")
        precondition(destructions == 15, "Release original and wrapped closure contexts exactly once: \(destructions)")
        print("PASS native Swift layout ABI, apply closure, context ownership, heights, toggles, albums, reuse, account/chat/namespace isolation and disabled state")
    }
}
