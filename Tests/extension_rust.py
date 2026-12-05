#!/usr/bin/env python3
from pathlib import Path
import platform
import subprocess
import sys
import tempfile
import zlib

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / 'Tools'))
from tl_schema import decode_schema
image = zlib.decompress((root / 'Tests/Fixtures/TelegramApiSchema.zlib').read_bytes())
schema = decode_schema(image)
signature = next(c['id'] for c in schema['constructors'] if c['name'] == 'updateDeleteMessages')
with tempfile.TemporaryDirectory(prefix='tgextra-extension-rust-') as temporary:
    temporary = Path(temporary)
    fixture = temporary / 'schema'
    fixture.write_bytes(image)
    binary = temporary / 'tests'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fblocks', '-Werror', '-Wno-incomplete-implementation',
                    '-DTGEXTRA_EXTENSION_TARGET=1', '-DTGEXTRA_EXTENSION_TESTING=1', '-DTGEXTRA_TESTING=1',
                    f'-DDELETE_SIGNATURE={signature}u', str(root / 'Tests/extension_rust.m'),
                    str(root / 'Sources/tgapi/Extensions/ExtensionRustBridge.m'),
                    str(root / 'Sources/tgapi/Extensions/SharedContainer.m'),
                    str(root / 'Sources/tgapi/Extensions/NotificationPacket.m'),
                    str(root / 'Sources/tgapiC/HistoryAccount.m'), '-framework', 'Foundation', '-lz', '-o', str(binary)], check=True)
    subprocess.run([str(binary), str(temporary / 'group'), str(fixture)], check=True, timeout=30)
