#!/usr/bin/env python3
"""Exercise the shipped factory gate against host-shaped Swift closures."""
from pathlib import Path
import platform
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
if platform.system() != 'Darwin' or platform.machine() != 'arm64':
    print('SKIP native filtered-message ABI: requires Apple Silicon')
    raise SystemExit(0)
with tempfile.TemporaryDirectory(prefix='tgextra-filtered-messages-') as directory:
    work = Path(directory)
    support = work/'support.m'
    support.write_text('''
#import <Foundation/Foundation.h>
typedef struct { void *code, *context; } Closure;
extern Closure __attribute__((swiftcall)) Gate(void *, void *, void * __attribute__((swift_context)));
extern Closure __attribute__((swiftcall)) MakeFilteredLayoutFixture(void *);
Closure __attribute__((swiftcall)) RunFilteredLayoutGate(void *node) {
    Closure source = MakeFilteredLayoutFixture(node);
    return Gate(source.code, source.context, node);
}
NSString *TGExtraHistoryAccountForPath(NSString *path) { return path.lastPathComponent; }
static BOOL layoutSupported = YES;
BOOL TGExtraFilteredMessageLayoutSupported(void) { return layoutSupported; }
void SetFilteredLayoutSupported(BOOL supported) { layoutSupported = supported; }
''')
    objects = []
    for source in [support, ROOT/'Patches/swiftgram-filtered-posts-v1/payloads/layout.c', ROOT/'Sources/tgapi/FilteredMessageLayoutABI.m']:
        obj = work/(source.stem+'.o')
        subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-O2', '-Werror', '-c', str(source), '-o', str(obj)], check=True)
        objects.append(obj)
    binary = work/'tests'
    sources = ['HostValueReader.swift', 'HostAccountReader.swift', 'RenderedMessageReader.swift', 'FilteredMessages.swift']
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-O', '-I', str(ROOT/'Sources/tgapiC/include'),
                    *[str(ROOT/'Sources/tgapi'/name) for name in sources], str(ROOT/'Tests/filtered_messages.swift'),
                    *map(str, objects), '-Xlinker', '-export_dynamic', '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=30)
