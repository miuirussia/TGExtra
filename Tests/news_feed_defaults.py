#!/usr/bin/env python3
"""Exercise the News initializer hook with real Swift stored fields on macOS."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
source = (ROOT / 'Sources/tgapi/NewsFeedDefaults.x').read_text()
hook = source.split('%hook TGExtraNewsDisplayNode\n', 1)[1].split('%end', 1)[0]
hook = hook.replace('%orig', '[super init]')

with tempfile.TemporaryDirectory(prefix='tgextra-news-defaults-') as tmp:
    work = Path(tmp)
    header = work / 'Host.h'
    header.write_text('''
#import <Foundation/Foundation.h>
@interface ASDisplayNode : NSObject
@end
void selectNewsClass(Class cls);
''')
    objc = work / 'Host.m'
    objc.write_text('''
#import "Host.h"
#import "NewsFeedDefaults.h"
#import <objc/runtime.h>
static Class TGExtraNewsScreenNodeClass;
void selectNewsClass(Class cls) { TGExtraNewsScreenNodeClass = cls; }
@implementation ASDisplayNode
''' + hook + '\n@end\n')
    main = work / 'main.swift'
    main.write_text('''
import Foundation

final class NewsScreenNode: ASDisplayNode {
    private var selectedSegment = 0
    private(set) var forYouHidden = false
    private(set) var addedHidden = true
    private(set) var readySegment = 0

    override init() {
        super.init()
        // The host configures its lists and readiness after super returns.
        forYouHidden = selectedSegment != 0
        addedHidden = selectedSegment != 1
        readySegment = selectedSegment
    }

    var segment: Int { selectedSegment }
    func select(_ value: Int) { selectedSegment = value }
}

final class UnrelatedNode: ASDisplayNode { var selectedSegment = 0 }
final class ChangedNode: NSObject { var selectedSegment: Int32 = 0 }
final class MissingFieldNode: NSObject { var other = 42 }

let key = "TGExtraNewsAddedByDefault"
let defaults = UserDefaults.standard
let saved = defaults.object(forKey: key)
defer {
    if let saved { defaults.set(saved, forKey: key) }
    else { defaults.removeObject(forKey: key) }
}
selectNewsClass(NSClassFromString("NewsScreen.NewsScreenNode"))
precondition(NSClassFromString("NewsScreen.NewsScreenNode") == NewsScreenNode.self)
defaults.removeObject(forKey: key)
precondition(NewsScreenNode().segment == 0)
defaults.set(true, forKey: key)
let added = NewsScreenNode()
precondition(added.segment == 1, "Set the initial tab during super.init")
precondition(added.forYouHidden && !added.addedHidden && added.readySegment == 1,
             "Both visible content and readiness follow the Added tab")
added.select(0)
precondition(added.segment == 0, "Manual tab changes remain available")
precondition(NewsScreenNode().segment == 1, "Each new screen uses the preference")
precondition(UnrelatedNode().selectedSegment == 0, "Only hook NewsScreenNode")
let changed = ChangedNode()
NewsFeedDefaults.applyToNode(changed)
precondition(changed.selectedSegment == 0, "Skip changed field types")
let missing = MissingFieldNode()
NewsFeedDefaults.applyToNode(missing)
precondition(missing.other == 42, "Skip missing fields")
defaults.set(false, forKey: key)
precondition(NewsScreenNode().segment == 0)
print("PASS News default tab: off/on/off, Swift initializer timing, manual selection and incompatible fields")
''')
    obj = work / 'Host.o'
    binary = work / 'tests'
    subprocess.run(['clang', '-fobjc-arc', '-Werror', '-c', str(objc),
                    '-I' + str(ROOT / 'Sources/tgapi'), '-o', str(obj)], check=True)
    subprocess.run(['swiftc', '-module-name', 'NewsScreen', '-import-objc-header', str(header),
                    str(ROOT / 'Sources/tgapi/HostValueWriter.swift'),
                    str(ROOT / 'Sources/tgapi/NewsFeedDefaults.swift'), str(main),
                    str(obj), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
