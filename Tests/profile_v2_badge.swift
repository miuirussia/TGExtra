import UIKit

// The badge only needs the reflected account ID; wire harvesting is covered by own_user_accounts.swift.
enum PeerInfoStore {
    static func rememberOwnUserId(_ id: Int64, account: String) {}
    static func ownUserId(for account: String) -> NSNumber? { nil }
}
enum RenderedMessageReader {
    static func peerKey(fromPeerId value: Any) -> Int64? {
        guard let id = value as? PeerID, id.namespace == 0 else { return nil }
        return id.id
    }
}

private struct Account {
    let basePath: String
    var peerId: Int64
}
private final class Context {
    var account = Account(basePath: "/accounts/account-42", peerId: 42)
}
private struct PeerID { var namespace: Int32 = 0; let id: Int64 }
private struct Peer {
    let id: PeerID
    struct Flags { let rawValue: Int32 }
    let flags: Flags
    init(id: Int64, flags: Int32 = 0, namespace: Int32 = 0) {
        self.id = PeerID(namespace: namespace, id: id)
        self.flags = Flags(rawValue: flags)
    }
}
private final class Component { var view: UIView? }

final class ProfileHeaderView: UIView {
    fileprivate var softCopyPeer: Peer? = Peer(id: 42)
    let nameContainer = UIView()
    private let nameContent = UIView()
    let titleLineLabel = UIView()
    private var badge = Component()
    private var statusMark = Component()
    private var verificationMark = Component()

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(nameContainer)
        nameContainer.addSubview(nameContent)
        nameContainer.addSubview(titleLineLabel)
        nameContainer.frame = CGRect(x: 150, y: 180, width: 80, height: 28)
        nameContent.frame = nameContainer.bounds
        titleLineLabel.frame = nameContainer.bounds
        titleLineLabel.alpha = 0
    }
    required init?(coder: NSCoder) { fatalError() }

    func addStatus() -> UIView {
        let view = UIView(frame: CGRect(x: 234, y: 180, width: 24, height: 28))
        addSubview(view)
        statusMark.view = view
        return view
    }
    var nameBadge: UILabel? { nameContent.viewWithTag(9988) as? UILabel }
    var titleBadge: UILabel? { titleLineLabel.viewWithTag(9988) as? UILabel }
    var nameMutual: UIImageView? { nameContent.viewWithTag(9989) as? UIImageView }
    var titleMutual: UIImageView? { titleLineLabel.viewWithTag(9989) as? UIImageView }
    func scaleName(_ scale: CGFloat) { nameContent.transform = CGAffineTransform(scaleX: scale, y: scale) }
    func showCompactTitle() { nameContent.alpha = 0; titleLineLabel.alpha = 1 }
    func restoreName() { nameContent.alpha = 1; titleLineLabel.alpha = 0 }
    func widenName(_ width: CGFloat) {
        nameContainer.frame = CGRect(x: 8, y: 180, width: width, height: 28)
        nameContent.frame = nameContainer.bounds
    }
}

private final class Core {
    let context = Context()
    var peer: Peer? = Peer(id: 42)
    var peerId: Int64? = 42
    let headerView = ProfileHeaderView(frame: CGRect(x: 0, y: 0, width: 393, height: 400))
}
enum ProfileScreenComponent {
    final class View: UIView {
        fileprivate let core = Core()
        override init(frame: CGRect) { super.init(frame: frame); addSubview(core.headerView) }
        required init?(coder: NSCoder) { fatalError() }
    }
}
enum SettingsScreenComponent {
    final class View: UIView {
        fileprivate let core = Core()
        override init(frame: CGRect) { super.init(frame: frame); addSubview(core.headerView) }
        required init?(coder: NSCoder) { fatalError() }
    }
}

func frame(_ view: UIView, in screen: UIView) -> CGRect { view.convert(view.bounds, to: screen) }
let screen = ProfileScreenComponent.View(frame: CGRect(x: 0, y: 0, width: 393, height: 800))
let controller = UIViewController()
controller.view = UIView(frame: screen.frame)
controller.view.addSubview(screen)
let header = screen.core.headerView
screen.layoutIfNeeded()
precondition(header.nameBadge?.text?.contains("TGExtra User") == true, "V2's own profile receives a badge")
// Saved Messages keeps the account peer in core while the header shows its correspondent.
for accountId: Int64 in [42, 5_576_711_589, 7_846_965_839] {
    screen.core.context.account.peerId = accountId
    screen.core.peer = Peer(id: accountId)
    screen.core.peerId = accountId
    header.softCopyPeer = Peer(id: 43)
    header.layoutSubviews()
    precondition(header.nameBadge == nil && header.titleBadge == nil,
                 "A saved correspondent cannot inherit the core account's user or owner badge")
    for ownerId: Int64 in [5_576_711_589, 7_846_965_839] {
        header.softCopyPeer = Peer(id: ownerId)
        header.layoutSubviews()
        precondition(header.nameBadge?.text?.contains("TGExtra Owner") == true &&
                     header.titleBadge?.text?.contains("TGExtra Owner") == true,
                     "Only the displayed owner supplies the owner badge")
    }
}
screen.core.context.account.peerId = 42
screen.core.peer = Peer(id: 42)
screen.core.peerId = 42
header.softCopyPeer = Peer(id: 42)
header.layoutSubviews()
print("PASS Profile V2 Saved Messages: displayed identity and both owners isolated from core account")
let nameBadge = header.nameBadge!
let titleBadge = header.titleBadge!
precondition(!nameBadge.isHidden && !titleBadge.isHidden, "Prepare both native title states")
precondition(frame(nameBadge, in: screen).minX == 236)
let status = header.addStatus()
header.layoutSubviews()
precondition(frame(nameBadge, in: screen).minX == 264, "Clear V2's native emoji status")
let fade = CAKeyframeAnimation(keyPath: "opacity")
fade.values = [1, 1, 0]
fade.duration = 1
fade.speed = 0
fade.timeOffset = 0.5
status.layer.add(fade, forKey: "profile-opacity")
status.alpha = 0
header.layoutSubviews()
precondition(frame(nameBadge, in: screen).minX == 264,
             "Keep the mark's space while baked motion parks model alpha at zero")
status.layer.removeAllAnimations()
status.alpha = 1
header.layoutSubviews()
precondition(header.nameBadge === nameBadge, "Repeated layout reuses the badge")

header.scaleName(0.75)
header.layoutSubviews()
precondition(!nameBadge.isHidden && frame(nameBadge, in: screen).minX == 264)
let before = frame(nameBadge, in: screen)
header.nameContainer.center.y -= 40
precondition(abs(frame(nameBadge, in: screen).minY - before.minY + 40) < 0.001,
             "A native title movement carries the badge without another hook call")
header.showCompactTitle()
precondition(nameBadge.superview?.alpha == 0 && titleBadge.superview?.alpha == 1,
             "Badges inherit the title crossfade without a layout pass")
header.titleLineLabel.layer.mask = CALayer()
header.layoutSubviews()
precondition(titleBadge.isHidden, "A clipped title cannot clip away a seemingly visible badge")
header.titleLineLabel.layer.mask = nil
header.restoreName()
header.scaleName(1)
status.isHidden = true
header.nameContainer.frame = CGRect(x: 150, y: 180, width: 80, height: 28)

// V2 carries scrolling in the header's bounds while its children keep screen positions.
header.bounds.origin.y = -500
header.center.y -= 500
header.nameContainer.center.y = 60
header.layoutSubviews()
precondition(!nameBadge.isHidden, "A scrolled title uses the screen viewport, not the header's shifted bounds")
precondition(frame(nameBadge, in: screen).midY == 60)
let rightControl = UIButton(frame: frame(nameBadge, in: screen))
controller.view.addSubview(rightControl)
header.layoutSubviews()
precondition(!nameBadge.isHidden && frame(nameBadge, in: screen).maxX == 144,
             "Avoid navigation controls outside the V2 component")
let leftControl = UIButton(frame: frame(nameBadge, in: screen))
controller.view.addSubview(leftControl)
header.layoutSubviews()
precondition(nameBadge.isHidden, "Hide if both sides are occupied")
rightControl.isHidden = true
leftControl.isHidden = true
header.layoutSubviews()
precondition(!nameBadge.isHidden)
header.bounds.origin.y = 0
header.center.y += 500

// Match a native bake: geometry's model is at the destination while its animation is paused earlier.
let movingTitle = nameBadge.superview!
let wideName = screen.bounds.width - 2 * (nameBadge.bounds.width + 14) + 20
header.widenName(wideName)
header.nameContainer.center.x = screen.bounds.midX
header.layoutSubviews()
precondition(nameBadge.isHidden, "The expanded name has no safe badge slot")
let shrink = CAKeyframeAnimation(keyPath: "transform")
shrink.values = [NSValue(caTransform3D: CATransform3DIdentity),
                 NSValue(caTransform3D: CATransform3DMakeScale(0.5, 0.5, 1))]
shrink.duration = 0.3
shrink.speed = 0
shrink.timeOffset = 0.01
movingTitle.layer.add(shrink, forKey: "profile-geometry")
header.scaleName(0.5)
header.layoutSubviews()
precondition(movingTitle.layer.animation(forKey: "profile-geometry")?.speed == 0)
precondition(nameBadge.isHidden,
             "A paused geometry bake must not expose a destination-safe badge beside the wider visible name")
movingTitle.layer.removeAnimation(forKey: "profile-geometry")
// No explicit layout: the bounded refresh must restore a safe badge after the native bake ends.
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
precondition(!nameBadge.isHidden, "Restore destination placement after geometry settles without another layout")
precondition(frame(nameBadge, in: screen).maxX <= screen.bounds.maxX - 8)
header.scaleName(1)

// Ancestor motion can be grouped, and the retry must recheck the native marks and navigation controls.
header.widenName(80)
header.nameContainer.frame.origin.x = 150
status.isHidden = false
header.layoutSubviews()
let slide = CABasicAnimation(keyPath: "position.y")
slide.fromValue = header.nameContainer.center.y + 80
slide.toValue = header.nameContainer.center.y
slide.duration = 0.3
let group = CAAnimationGroup()
group.animations = [slide]
group.duration = 0.3
group.speed = 0
group.timeOffset = 0.01
header.nameContainer.layer.add(group, forKey: "profile-geometry")
header.layoutSubviews()
precondition(nameBadge.isHidden && titleBadge.isHidden, "Grouped ancestor geometry guards both native titles")
rightControl.frame = frame(nameBadge, in: screen)
rightControl.isHidden = false
header.nameContainer.layer.removeAnimation(forKey: "profile-geometry")
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
precondition(!nameBadge.isHidden && frame(nameBadge, in: screen).maxX == 144,
             "Settled refresh reserves native status and avoids a navigation control added during the bake")
rightControl.isHidden = true
header.layoutSubviews()
precondition(frame(nameBadge, in: screen).minX == 264, "Native status remains reserved after recovery")
status.isHidden = true
print("PASS Profile V2 paused geometry bake: unsafe intermediate placement hidden, settled placement restored")

header.widenName(377)
header.layoutSubviews()
precondition(nameBadge.isHidden, "Long names cannot push the badge outside the viewport")
header.widenName(80)
header.nameContainer.frame.origin.x = 150
for id: Int64 in [5_576_711_589, 7_846_965_839] {
    screen.core.peer = Peer(id: id)
    header.softCopyPeer = Peer(id: id)
    header.layoutSubviews()
    precondition(!nameBadge.isHidden && nameBadge.text!.contains("Owner"))
}
screen.core.peer = Peer(id: 43)
header.softCopyPeer = Peer(id: 43)
header.layoutSubviews()
precondition(header.nameBadge == nil && header.titleBadge == nil, "Reusing the header for another peer removes both badges")
screen.core.context.account.peerId = 43
header.layoutSubviews()
precondition(header.nameBadge?.text?.contains("User") == true, "Resolve the visible account's own ID")
screen.core.context.account.peerId = 42
header.layoutSubviews()
precondition(header.nameBadge == nil, "A background account cannot identify the visible profile")
screen.core.peer = nil
screen.core.peerId = nil
header.softCopyPeer = nil
header.layoutSubviews()
precondition(header.nameBadge == nil, "Loading data does not turn an unknown peer into the own profile")
screen.core.peerId = 42
header.layoutSubviews()
precondition(header.nameBadge == nil && header.titleBadge == nil,
             "A known core ID cannot identify a header without displayed peer data")

header.removeFromSuperview()
header.layoutSubviews()
precondition(header.nameBadge == nil && header.titleBadge == nil, "Detached headers clear stale identity")
let unrelated = ProfileHeaderView(frame: header.frame)
screen.addSubview(unrelated)
unrelated.layoutSubviews()
precondition(unrelated.nameBadge == nil, "Only the core's own header can use its identity")
let settings = SettingsScreenComponent.View(frame: screen.frame)
settings.core.headerView.layoutSubviews()
precondition(settings.core.headerView.nameBadge != nil, "Settings V2 shares the native profile header")
settings.core.headerView.nameContainer.layer.add(group, forKey: "profile-geometry")
settings.core.headerView.layoutSubviews()
settings.core.context.account.peerId = 43
settings.core.headerView.nameContainer.layer.removeAnimation(forKey: "profile-geometry")
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
precondition(settings.core.headerView.nameBadge == nil && settings.core.headerView.titleBadge == nil,
             "A delayed refresh resolves the source account again instead of restoring a stale own-profile badge")

weak var releasedHeader: ProfileHeaderView?
do {
    let temporaryScreen = ProfileScreenComponent.View(frame: screen.frame)
    releasedHeader = temporaryScreen.core.headerView
    temporaryScreen.core.headerView.nameContainer.layer.add(group, forKey: "profile-geometry")
    temporaryScreen.core.headerView.layoutSubviews()
}
precondition(releasedHeader == nil, "The pending refresh must not retain a dismissed header")
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
print("PASS Profile V2 geometry refresh: fresh source-account identity and weak header lifetime")
print("PASS Profile V2 badge: real Swift fields, own/owner identity, accounts, both titles, status, scroll, controls and reuse")

let mutualScreen = ProfileScreenComponent.View(frame: screen.frame)
let mutualHeader = mutualScreen.core.headerView
controller.view.addSubview(mutualScreen)
mutualHeader.softCopyPeer = Peer(id: 43, flags: 1 << 7)
mutualHeader.layoutSubviews()
precondition(mutualHeader.nameMutual != nil && mutualHeader.titleMutual != nil,
             "Mutual contacts receive icons in both V2 title states without a TGExtra badge")
let nameMutual = mutualHeader.nameMutual!
let titleMutual = mutualHeader.titleMutual!
precondition(!nameMutual.isHidden && !titleMutual.isHidden && nameMutual.image != nil)
precondition(nameMutual.isAccessibilityElement && nameMutual.accessibilityLabel == "PROFILE_MUTUAL_CONTACT")
let mutualStatus = mutualHeader.addStatus()
mutualHeader.layoutSubviews()
precondition(frame(nameMutual, in: mutualScreen).minX >= frame(mutualStatus, in: mutualScreen).maxX + 6,
             "The V2 mutual icon clears native status marks")
let mutualBefore = frame(nameMutual, in: mutualScreen)
mutualHeader.nameContainer.center.y -= 40
precondition(abs(frame(nameMutual, in: mutualScreen).minY - mutualBefore.minY + 40) < 0.001)
mutualHeader.showCompactTitle()
precondition(nameMutual.superview?.alpha == 0 && titleMutual.superview?.alpha == 1,
             "Mutual icons follow the native title crossfade without a layout")
mutualHeader.titleLineLabel.clipsToBounds = true
mutualHeader.layoutSubviews()
precondition(titleMutual.isHidden, "Clipped compact titles cannot expose an incomplete mutual icon")
mutualHeader.titleLineLabel.clipsToBounds = false
mutualHeader.restoreName()
mutualStatus.isHidden = true
mutualHeader.layoutSubviews()
let mutualControl = UIButton(frame: frame(nameMutual, in: mutualScreen))
controller.view.addSubview(mutualControl)
mutualHeader.layoutSubviews()
precondition(nameMutual.isHidden || !frame(nameMutual, in: controller.view).intersects(mutualControl.frame),
             "Mutual icons avoid the controller's navigation controls")
mutualControl.removeFromSuperview()
mutualHeader.softCopyPeer = Peer(id: 5_576_711_589, flags: 1 << 7)
mutualHeader.layoutSubviews()
precondition(!nameMutual.isHidden && mutualHeader.nameBadge?.isHidden == false &&
             !frame(nameMutual, in: mutualScreen).intersects(frame(mutualHeader.nameBadge!, in: mutualScreen)),
             "Mutual and owner badges coexist without overlap")
mutualHeader.softCopyPeer = Peer(id: 43, flags: 1 << 7)
mutualHeader.nameContainer.layer.add(group, forKey: "mutual-geometry")
mutualHeader.layoutSubviews()
precondition(nameMutual.isHidden && titleMutual.isHidden, "Mutual icons hide during baked geometry changes")
mutualHeader.nameContainer.layer.removeAllAnimations()
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
precondition(!nameMutual.isHidden && !titleMutual.isHidden,
             "The bounded refresh restores mutual icons even without a TGExtra badge")
mutualHeader.widenName(377)
mutualHeader.layoutSubviews()
precondition(nameMutual.isHidden, "Long names cannot place a mutual icon outside the viewport")
mutualHeader.widenName(80)
mutualHeader.nameContainer.frame.origin.x = 150
mutualScreen.core.peer = Peer(id: 42, flags: 1 << 7)
for displayedPeer: Peer? in [Peer(id: 43), Peer(id: 43, flags: 1 << 7, namespace: 2), nil] {
    mutualHeader.softCopyPeer = displayedPeer
    mutualHeader.layoutSubviews()
    precondition(mutualHeader.nameMutual == nil && mutualHeader.titleMutual == nil,
                 "Only the displayed user's current mutual flag can supply V2 icons")
}
mutualHeader.softCopyPeer = Peer(id: 43, flags: 1 << 7)
mutualHeader.layoutSubviews()
mutualHeader.removeFromSuperview()
mutualHeader.layoutSubviews()
precondition(mutualHeader.nameMutual == nil && mutualHeader.titleMutual == nil,
             "Detached V2 headers clear mutual icons")
print("PASS Profile V2 mutual contacts: both titles, status, scroll, controls, owner, geometry refresh and reuse")
