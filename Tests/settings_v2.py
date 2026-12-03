#!/usr/bin/env python3
"""Exercise Settings V2's native Swift fields and UIKit layout on macOS."""
from pathlib import Path
import os
import platform
import subprocess
import sys
import tempfile

if sys.platform != 'darwin':
    print('SKIP Settings V2: Mac Catalyst requires macOS')
    sys.exit(0)

sdk = Path(subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip())
frameworks = sdk / 'System/iOSSupport/System/Library/Frameworks'
if not (frameworks / 'UIKit.framework/Headers/UIKit.h').exists():
    print('SKIP Settings V2: set DEVELOPER_DIR to Xcode with Mac Catalyst')
    sys.exit(0)

root = Path(__file__).resolve().parents[1]
header = r'''
#import <UIKit/UIKit.h>
@interface TGExtraSettingsButton : UIButton
@property(nonatomic, weak) id profileSourceNode;
@property(nonatomic) NSUInteger opens;
- (void)matchSettingsV2Row:(UIView *)row;
- (void)joinSettingsV2Card:(UIView *)card;
@end
BOOL SettingsV2HooksAvailable(void);
NSString *TGExtraReadLog(void);
'''
objc = r'''
#import "Button.h"
@implementation TGExtraSettingsButton
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.accessibilityIdentifier = @"TGExtra.Settings";
        [self addTarget:self action:@selector(openMenu) forControlEvents:UIControlEventTouchUpInside];
    }
    return self;
}
- (void)matchSettingsV2Row:(UIView *)row {}
- (void)joinSettingsV2Card:(UIView *)card {
    for (CALayer *layer in card.layer.sublayers) {
        if ([layer isKindOfClass:CAGradientLayer.class]) {
            layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
        }
    }
}
- (void)openMenu { self.opens++; }
@end
'''
swift = r'''
import UIKit
import Display
import Postbox
import TelegramCore
import TelegramUI
import tgapiC

final class ProfilePageScroller: UIView {
    private(set) var isDragging = false
    var contentHeight: CGFloat = 0 { didSet { updateEdges() } }
    var offset: CGFloat = 0
    private(set) var maxOffset: CGFloat = 0
    override var bounds: CGRect {
        didSet { if bounds.size != oldValue.size { updateEdges() } }
    }
    private func updateEdges() {
        maxOffset = max(0, contentHeight - bounds.height)
        if !isDragging, offset > maxOffset { offset = maxOffset }
    }
    func setDragging(_ value: Bool) { isDragging = value }
}

class ProfilePageContentView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if isHidden || !isUserInteractionEnabled || alpha < 0.01 { return nil }
        for view in subviews.reversed() {
            if let hit = view.hitTest(convert(point, to: view), with: event) { return hit }
        }
        return nil
    }
}
final class ProfileSectionStackView: ProfilePageContentView {}
final class ProfileInfoCardView: UIView {
    private let rowViews: [String: UIView]
    init(_ id: String, _ label: String, y: CGFloat) {
        let row = UIButton(frame: CGRect(x: 0, y: 0, width: 358, height: 52))
        row.accessibilityLabel = label
        rowViews = [id: row]
        super.init(frame: CGRect(x: 0, y: y, width: 358, height: 52))
        addSubview(row)
    }
    required init?(coder: NSCoder) { fatalError() }
}
final class Core {
    var context: AccountContextImpl?
    var peer: EnginePeer? = .user(TelegramUser(1))
    let pageScroller = ProfilePageScroller(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
    let pageContentView = ProfilePageContentView(frame: CGRect(x: 0, y: 0, width: 390, height: 1100))
    init() { pageScroller.addSubview(pageContentView) }
}
enum SettingsScreenComponent {
    final class View: UIView {
        weak var controller: ViewController?
        let core = Core()
        let sectionStackView = ProfileSectionStackView(frame: CGRect(x: 16, y: 200, width: 358, height: 800))
        override init(frame: CGRect) {
            super.init(frame: frame)
            addSubview(core.pageScroller)
            core.pageContentView.addSubview(sectionStackView)
        }
        required init?(coder: NSCoder) { fatalError() }
        func layout(_ cards: [UIView], hidden: Bool = false, dragging: Bool = false, positions: [UIView: CGFloat] = [:]) {
            for view in sectionStackView.subviews where !(view is TGExtraSettingsButton) { view.removeFromSuperview() }
            for card in cards { sectionStackView.addSubview(card) }
            core.pageScroller.setDragging(dragging)
            sectionStackView.isHidden = hidden
            SettingsV2Bridge.prepareStack(sectionStackView)
            for (view, y) in positions { view.frame.origin.y = y }
            // These are the host's ordered operations: stack placement and
            // update, contentHeight (and edges), then the content's bounds.
            core.pageScroller.contentHeight = 1100
            core.pageContentView.bounds.size.height = 1100
            SettingsV2Bridge.updateContentView(core.pageContentView)
        }
        var button: TGExtraSettingsButton? { sectionStackView.subviews.compactMap { $0 as? TGExtraSettingsButton }.first }
    }
}

let screen = SettingsScreenComponent.View(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
precondition(SettingsV2HooksAvailable(), "Resolve Settings V2 classes in the host's ProfileScreen module")
let stack = screen.sectionStackView
let profile = ProfileInfoCardView("myProfile", "Мой профиль", y: 0)
let notifications = ProfileInfoCardView("notifications", "Notifications", y: 68)
let support = ProfileInfoCardView("support", "Ask a Question", y: 700)
screen.layout([profile, notifications, support])
let button = screen.button!
precondition(!button.isHidden && button.frame == CGRect(x: 0, y: 68, width: 358, height: 52))
precondition(button.profileSourceNode as AnyObject === screen, "Keep the source settings screen")
precondition(notifications.frame.minY == 136 && support.frame.minY == 768)
precondition(screen.core.pageScroller.contentHeight == 1168 && screen.core.pageScroller.maxOffset == 368)
precondition(screen.core.pageScroller.bounds.size == CGSize(width: 390, height: 800))
let point = button.convert(CGPoint(x: 100, y: 26), to: stack)
precondition(stack.hitTest(point, with: nil) === button, "TGExtra takes taps in the inserted space")
precondition(button.actions(forTarget: button, forControlEvent: .touchUpInside)?.contains("openMenu") == true)
button.perform(NSSelectorFromString("openMenu"))
precondition(button.opens == 1)
let nativeButton = notifications.subviews.first!
precondition(stack.hitTest(nativeButton.convert(CGPoint(x: 100, y: 26), to: stack), with: nil) === nativeButton)
precondition((stack.accessibilityElements as? [UIView]) == [profile, button, notifications, support])
screen.core.pageScroller.offset = 368
for _ in 0..<10 { screen.layout([profile, notifications, support]) }
precondition(screen.core.pageScroller.contentHeight == 1168 && support.frame.minY == 768)
precondition(screen.core.pageScroller.offset == 368 && !screen.core.pageScroller.isDragging,
             "Relayout at the bottom cannot clamp against the intermediate host height")
precondition(stack.subviews.filter { $0 is TGExtraSettingsButton }.count == 1)
for y in 1...10 {
    screen.core.pageContentView.bounds.origin.y = CGFloat(y)
    SettingsV2Bridge.updateContentView(screen.core.pageContentView)
}
precondition(screen.core.pageScroller.contentHeight == 1168 && support.frame.minY == 768,
             "Avatar expansion and scroll passes cannot reserve space repeatedly")

let swiftgram = ProfileInfoCardView("swiftgram", "Swiftgram", y: 68)
let pro = ProfileInfoCardView("swiftgramPro", "Swiftgram Pro", y: 136)
let corners = CAGradientLayer()
pro.layer.addSublayer(corners)
// Subview creation order need not match visual section order.
screen.layout([profile, pro, swiftgram, notifications, support], positions: [notifications: 204])
precondition(button.frame.minY == 188 && notifications.frame.minY == 256)
precondition(swiftgram.frame.minY == 68 && pro.frame.minY == 136)
precondition(screen.core.pageScroller.contentHeight == 1152)
precondition(corners.maskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner])
precondition((stack.accessibilityElements as? [UIView]) == [profile, swiftgram, pro, button, notifications, support])
screen.layout([profile, swiftgram, notifications, support], dragging: true)
precondition(corners.maskedCorners == [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner])
precondition(button.frame.minY == 120 && screen.core.pageScroller.isDragging)

screen.layout([profile, swiftgram, notifications, support], hidden: true)
precondition(button.isHidden && screen.core.pageScroller.contentHeight == 1100)
precondition(notifications.transform == .identity && support.transform == .identity)
precondition(stack.accessibilityElements == nil && !screen.core.pageScroller.isDragging)
screen.layout([profile, swiftgram, notifications, support])
precondition(!button.isHidden && button.frame.minY == 120)
// Returning to ordinary Telegram removes the Swiftgram anchor and restores the gap.
screen.layout([profile, notifications, support], positions: [notifications: 68])
precondition(button.frame.minY == 68 && screen.core.pageScroller.contentHeight == 1168)

screen.layout([notifications, support])
precondition(button.isHidden && screen.core.pageScroller.contentHeight == 1100)
precondition(notifications.transform == .identity && support.transform == .identity)
let unrelated = ProfilePageContentView(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
let otherStack = ProfileSectionStackView(frame: unrelated.bounds)
unrelated.addSubview(otherStack)
SettingsV2Bridge.prepareStack(otherStack)
SettingsV2Bridge.updateContentView(unrelated)
precondition(otherStack.subviews.isEmpty, "Do not inject into other profile screens")
print("PASS Settings V2: Telegram/Swiftgram/Pro order, repeated layout, scroll edges, drag state, editing, hits and VoiceOver")
'''

with tempfile.TemporaryDirectory(prefix='tgextra-settings-v2-') as tmp:
    work = Path(tmp)
    (work / 'Button.h').write_text(header)
    hooks = (root / 'Sources/tgapi/UI/SettingsV2Hooks.x').read_text()
    resolver = hooks[hooks.index('static Class TGExtraSettingsV2Class'):hooks.index('%group')]
    (work / 'Button.m').write_text(objc + resolver + '''
BOOL SettingsV2HooksAvailable(void) {
    return TGExtraSettingsV2Class(@"ProfileSectionStackView") != Nil &&
        TGExtraSettingsV2Class(@"ProfilePageContentView") != Nil;
}
''')
    swift += (root / 'Tests/settings_v2_profile.swift').read_text()
    (work / 'main.swift').write_text(swift)
    target = f'{platform.machine()}-apple-ios15.0-macabi'
    common = [
        '-target', target, '-sdk', str(sdk), '-Fsystem', str(frameworks),
        '-I', str(work), '-L', str(work),
    ]
    modules = [
        ('SwiftSignalKit', 'Tests/Fixtures/MessageCleanup/Signal.swift'),
        *[(name, f'Tests/Fixtures/ProfileNavigation/{name}.swift') for name in [
            'Postbox', 'TelegramCore', 'Display', 'TelegramPresentationData', 'AccountContext', 'TelegramUI',
        ]],
    ]
    libraries = []
    for name, source in modules:
        subprocess.run([
            'xcrun', 'swiftc', *common, '-emit-library', '-emit-module', '-module-name', name,
            str(root / source), *libraries, '-Xlinker', '-rpath', '-Xlinker', str(work),
            '-emit-module-path', str(work / f'{name}.swiftmodule'), '-o', str(work / f'lib{name}.dylib'),
        ], check=True)
        libraries.append(f'-l{name}')
    subprocess.run([
        'xcrun', 'clang', '-target', target, '-isysroot', str(sdk),
        '-iframework', str(frameworks), '-fobjc-arc', '-Werror',
        '-c', str(work / 'Button.m'), '-o', str(work / 'button.o'),
    ], check=True)
    objects = [work / 'button.o']
    for name, source, flags in [
        ('navigation', 'Sources/tgapiC/ProfileNavigation.m', []),
        ('logger', 'Sources/tgapi/Logger/Logger.m', ['-DTGEXTRA_TESTING']),
        ('account', 'Sources/tgapiC/HistoryAccount.m', []),
    ]:
        obj = work / f'{name}.o'
        subprocess.run([
            'xcrun', 'clang', '-target', target, '-isysroot', str(sdk),
            '-iframework', str(frameworks), '-fobjc-arc', '-Werror', *flags,
            '-c', str(root / source), '-o', str(obj),
        ], check=True)
        objects.append(obj)
    for optimization in ['-Onone', '-O']:
        binary = work / 'tests'
        subprocess.run([
            'xcrun', 'swiftc', *common, *libraries, optimization, '-module-name', 'ProfileScreen',
            '-I', str(root / 'Sources/tgapiC/include'),
            '-Xlinker', '-rpath', '-Xlinker', str(work),
            '-import-objc-header', str(work / 'Button.h'),
            str(root / 'Sources/tgapi/HostValueReader.swift'),
            str(root / 'Sources/tgapi/HostValueWriter.swift'),
            str(root / 'Sources/tgapi/HostAccountReader.swift'),
            str(root / 'Sources/tgapi/UI/ProfileNavigation.swift'),
            str(root / 'Sources/tgapi/UI/SettingsV2Bridge.swift'),
            str(work / 'main.swift'), *map(str, objects), '-o', str(binary),
        ], check=True)
        subprocess.run([str(binary)], check=True, env=dict(
            os.environ, TGEXTRA_TEST_LOG_PATH=str(work / 'profile.log')))
    # Changed size and changed case tags must fail before entering the host ABI.
    definitions = swift[:swift.index('let screen = SettingsScreenComponent.View')]
    (work / 'main.swift').write_text(definitions + '''
let screen = SettingsScreenComponent.View(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
let source = ViewController()
let navigation = UINavigationController(rootViewController: source)
let shared = SharedAccountContextImpl()
let context = AccountContextImpl(postbox: Postbox(), shared: shared)
screen.controller = source
screen.core.context = context
let profile = ProfileInfoCardView("myProfile", "My Profile", y: 0)
screen.layout([profile])
var done = false
ProfileNavigation.loadProfile(peerId: 42, fromNode: screen.button!.profileSourceNode!) {
    precondition($0 == nil)
    done = true
}
precondition(done && context.account.postbox.transactions == 0 && shared.opened.isEmpty)
print("PASS Settings V2 changed native profile mode rejected before lookup/navigation")
''')
    for changed in ['FUTURE_SETTINGS_PROFILE_MODE_LAYOUT', 'FUTURE_SETTINGS_PROFILE_MODE_CASES']:
        for name in ['AccountContext', 'TelegramUI']:
            subprocess.run([
                'xcrun', 'swiftc', *common, '-D', changed, '-emit-library', '-emit-module',
                '-module-name', name, str(root / f'Tests/Fixtures/ProfileNavigation/{name}.swift'),
                *[lib for lib in libraries if lib not in ['-lAccountContext', '-lTelegramUI'] or
                  (name == 'TelegramUI' and lib == '-lAccountContext')],
                '-Xlinker', '-rpath', '-Xlinker', str(work),
                '-emit-module-path', str(work / f'{name}.swiftmodule'), '-o', str(work / f'lib{name}.dylib'),
            ], check=True)
        subprocess.run([
            'xcrun', 'swiftc', *common, *libraries, '-module-name', 'ProfileScreen',
            '-I', str(root / 'Sources/tgapiC/include'),
            '-Xlinker', '-rpath', '-Xlinker', str(work),
            '-import-objc-header', str(work / 'Button.h'),
            *[str(root / f'Sources/tgapi/{file}.swift') for file in [
                'HostValueReader', 'HostValueWriter', 'HostAccountReader',
                'UI/ProfileNavigation', 'UI/SettingsV2Bridge',
            ]],
            str(work / 'main.swift'), *map(str, objects), '-o', str(binary),
        ], check=True)
        subprocess.run([str(binary)], check=True)
