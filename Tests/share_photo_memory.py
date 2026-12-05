#!/usr/bin/env python3
"""Run the production ImageIO path with real UIKit and controlled provider races."""
from pathlib import Path
import platform
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
sdk = Path(subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip())
frameworks = sdk / 'System/iOSSupport/System/Library/Frameworks'
with tempfile.TemporaryDirectory(prefix='tgextra-share-photo-tests-') as temporary:
    binary = Path(temporary) / 'tests'
    subprocess.run(['xcrun', 'clang', '-target', f'{platform.machine()}-apple-ios17.0-macabi',
                    '-isysroot', str(sdk), '-iframework', str(frameworks), '-F', str(frameworks),
                    '-fobjc-arc', '-fblocks', '-Werror', str(root / 'Tests/share_photo_memory.m'),
                    str(root / 'Sources/tgapi/Extensions/SwiftgramSharePhoto.m'),
                    '-framework', 'Foundation', '-framework', 'UIKit', '-framework', 'ImageIO', '-framework', 'CoreGraphics',
                    '-Wl,-rpath,/System/iOSSupport/System/Library/Frameworks', '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
