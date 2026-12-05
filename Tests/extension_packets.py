#!/usr/bin/env python3
"""Compile and execute the real extension processor against the host schema fixture."""
from pathlib import Path
import subprocess
import sys
import tempfile
import zlib

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / 'Tools'))
from tl_schema import decode_schema
image = zlib.decompress((root / 'Tests/Fixtures/TelegramApiSchema.zlib').read_bytes())
schema = decode_schema(image)
ids = {c['name']: c['id'] for c in schema['constructors']}
with tempfile.TemporaryDirectory(prefix='tgextra-extension-tests-') as temporary:
    temporary = Path(temporary)
    fixture = temporary / 'schema'
    fixture.write_bytes(image)
    binary = temporary / 'tests'
    subprocess.run(['xcrun', 'clang', '-fobjc-arc', '-fblocks', '-Werror', '-DTGEXTRA_EXTENSION_TESTING=1',
                    f'-DDELETE_SIGNATURE={ids["updateDeleteMessages"]}u', f'-DPHOTO_SIGNATURE={ids["messageMediaPhoto"]}u',
                    f'-DMESSAGE_SIGNATURE={ids["message"]}u', f'-DPEER_SIGNATURE={ids["peerUser"]}u',
                    str(root / 'Tests/extension_packets.m'), str(root / 'Sources/tgapi/Extensions/SharedContainer.m'),
                    str(root / 'Sources/tgapi/Extensions/NotificationPacket.m'), '-framework', 'Foundation', '-lz', '-o', str(binary)], check=True)
    subprocess.run([str(binary), str(temporary / 'group'), str(fixture)], check=True, timeout=30)
