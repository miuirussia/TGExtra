// Appended to the UIKit Settings V2 integration test's main.swift.
func waitForProfile(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(5)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
    precondition(condition(), "Timed out loading the Settings V2 profile")
}

let shared = SharedAccountContextImpl()
UserDefaults.standard.removeObject(forKey: "TGExtraForceProfileServerLookup")
let firstAccount = AccountContextImpl(postbox: Postbox(), shared: shared)
let secondAccount = AccountContextImpl(postbox: Postbox(), shared: shared)
let sourceController = ViewController()
let sourceNavigation = UINavigationController(rootViewController: sourceController)
screen.controller = sourceController
screen.core.context = firstAccount
screen.layout([profile, notifications, support])
let savedId: Int64 = 7_331_000_001
firstAccount.account.postbox.peers[PeerId(namespace: 0, id: savedId)] = TelegramUser(savedId)

func loadSavedProfile() -> (() -> Bool)? {
    var done = false
    var prepared: (() -> Bool)?
    ProfileNavigation.loadProfile(peerId: NSNumber(value: savedId), fromNode: button.profileSourceNode!) {
        prepared = $0
        done = true
    }
    waitForProfile { done }
    return prepared
}

var prepared = loadSavedProfile()
precondition(prepared != nil && shared.opened.isEmpty, "Load before dismissing TGExtra: \(TGExtraReadLog() ?? "")")
precondition(prepared?() == true, "Settings V2 submits a native profile open")
precondition(shared.opened.count == 1 && shared.opened[0].0 === firstAccount.account)
precondition(shared.opened[0].1 == savedId, "Preserve the 64-bit exception ID")
precondition(sourceNavigation.viewControllers.count == 1, "A native Profile V2 push may be deferred")
prepared = nil
shared.pendingPush?()
shared.pendingPush = nil
precondition(sourceNavigation.viewControllers.count == 2, "Keep the push callback alive after the opener returns")

// Even after another account has been used, the button's screen owns the lookup.
screen.core.context = secondAccount
precondition(loadSavedProfile() == nil, "Never resolve the first account's cached peer in the second")
precondition(secondAccount.account.postbox.transactions == 1 && secondAccount.account.refreshes == [savedId])
precondition(shared.opened.count == 1)

// A switch during the asynchronous lookup must invalidate the prepared action.
screen.core.context = firstAccount
var lookupDone = false
ProfileNavigation.loadProfile(peerId: NSNumber(value: savedId), fromNode: button.profileSourceNode!) {
    precondition($0?() == false, "Do not open after the source switches accounts during lookup")
    lookupDone = true
}
screen.core.context = secondAccount
waitForProfile { lookupDone }
precondition(shared.opened.count == 1)

// A switch while the native host awaits Profile V2 data must also prevent a push.
screen.core.context = firstAccount
prepared = loadSavedProfile()
precondition(prepared?() == true)
prepared = nil
let previousControllers = sourceNavigation.viewControllers.count
screen.core.context = secondAccount
shared.pendingPush?()
shared.pendingPush = nil
precondition(sourceNavigation.viewControllers.count == previousControllers)

// Missing local peers still use the existing server recovery in the source account.
screen.core.context = firstAccount
firstAccount.account.postbox.peers.removeAll()
firstAccount.account.remoteUsers[savedId] = TelegramUser(savedId)
prepared = loadSavedProfile()
precondition(firstAccount.account.refreshes == [savedId])
precondition(prepared?() == true)
precondition(shared.opened.last!.0 === firstAccount.account)
shared.pendingPush?()
shared.pendingPush = nil
prepared = nil
precondition(sourceNavigation.viewControllers.count == previousControllers + 1)
let previousLookups = firstAccount.account.postbox.transactions
screen.core.context = nil
precondition(loadSavedProfile() == nil, "Missing source context cannot fall back to another account")
screen.core.context = firstAccount
screen.controller = nil
precondition(loadSavedProfile() == nil, "Missing source navigation must fail before loading a peer")
precondition(firstAccount.account.postbox.transactions == previousLookups)
print("PASS Settings V2 real profile navigation: native ABI, deferred push, source account, switches during lookup/push and server recovery")
