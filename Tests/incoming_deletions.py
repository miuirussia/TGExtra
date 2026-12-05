#!/usr/bin/env python3
"""Run actual incoming adapters/shared policy with the full app archive and wire codec."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]

parser = argparse.ArgumentParser()
parser.add_argument('--objects-dir', type=Path, required=True)
args = parser.parse_args()
with tempfile.TemporaryDirectory(prefix='tgextra-incoming-tests-') as tmp:
    tmp = Path(tmp)
    objects = list(args.objects_dir.glob('*.o'))
    for name in ('global', 'messages', 'range'):
        obj = tmp / (name + '.o')
        suffix = {'global': 'Globals', 'messages': 'Messages', 'range': 'Range'}[name]
        subprocess.run(['clang', '-O2', '-Werror', '-DGate=TGEIncoming'+suffix+'Gate',
            '-DOriginal=TGEOriginalIncoming'+suffix, '-c',
            str(ROOT/f'Patches/notification-calls-v1/payloads/incoming-{name}-gate.c'), '-o', str(obj)], check=True)
        objects.append(obj)
    for name, path in [('native', ROOT/'Sources/tgapi/IncomingDeletionNative.m'), ('adapter', ROOT/'Tests/incoming_native_adapter.m')]:
        obj = tmp / (name + '.o')
        subprocess.run(['clang', '-fobjc-arc', '-fblocks', '-Werror', '-DTGEXTRA_INCOMING_TESTING=1',
            '-c', str(path), '-o', str(obj)], check=True)
        objects.append(obj)
    sources = [*sorted((ROOT/'Sources/tgapi/TL').glob('*.swift')),
               *sorted((ROOT/'Sources/tgapi').glob('*.swift')), *sorted((ROOT/'Sources/tgapi/UI').glob('*.swift')),
               ROOT/'Sources/tgapi/Extensions/NotificationPostbox.swift', ROOT/'Tests/incoming_deletions.swift']
    binary = tmp/'tests'
    subprocess.run(['swiftc', '-D', 'TGEXTRA_TESTING', '-Onone', '-whole-module-optimization',
        '-I', str(ROOT/'Sources/tgapiC/include'), '-I', str(ROOT/'Tests/Support'), '-module-cache-path', str(tmp/'cache'),
        *map(str, sources), *map(str, objects), '-lz', '-lsqlite3', '-Xlinker', '-export_dynamic', '-o', str(binary)], check=True)
    subprocess.run([str(binary)], env=dict(os.environ, TGEXTRA_TL_SCHEMA=str(ROOT/'Tests/Fixtures/TelegramApiSchema.zlib'),
        TGEXTRA_TEST_PROFILE_PATH=str(tmp/'profiles.plist')), check=True)
