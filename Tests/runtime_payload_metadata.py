#!/usr/bin/env python3
"""Keep the shipped runtime matcher in sync with the compiler's iPatch gates."""
from contextlib import redirect_stdout
import io
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'Tools'))


def rebuild(patches, check=False):
    # Each CLI invocation starts a fresh compiler cache.
    subprocess.run([sys.executable, '-c',
        'import sys; from pathlib import Path; sys.path.insert(0, sys.argv[1]); '
        'from build_payloads import rebuild; rebuild(Path(sys.argv[2]), sys.argv[3] == "1")',
        str(ROOT / 'Tools'), str(patches), '1' if check else '0'],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, check=True)


def code_in_header(header, index):
    body = re.search(rb'TGEIncomingCode' + str(index).encode() + rb'\[\] = \{([^}]+)\}', header)[1]
    return bytes(int(token, 16) for token in body.split(b','))


with tempfile.TemporaryDirectory(prefix='tgextra-runtime-metadata-') as name, redirect_stdout(io.StringIO()):
    patches = Path(name) / 'Patches'
    profile = patches / 'notification-calls-v1'
    shutil.copytree(ROOT / 'Patches/notification-calls-v1', profile)
    source_header = ROOT / 'Sources/tgapi/NativeIncomingProfiles.h'
    original = source_header.read_bytes()
    rebuild(patches)
    artifact = profile / 'RuntimeIncomingPatterns.h'
    before = artifact.read_bytes()
    for index, kind in enumerate(('incoming-global', 'incoming-messages')):
        assert code_in_header(before, index) == (profile / f'payloads/{kind}-gate.bin').read_bytes()
        source = profile / f'payloads/{kind}-gate.c'
        text = source.read_text()
        assert 'TGExtraIncomingReplayDelete' in text
        source.write_text(text.replace('TGExtraIncomingReplayDelete', 'TGExtraIncomingReplayDeleteForTest'))
    rebuild(patches)
    after = artifact.read_bytes()
    assert after != before, 'A newly compiled adapter must replace stale runtime patterns'
    for index, kind in enumerate(('incoming-global', 'incoming-messages')):
        code = (profile / f'payloads/{kind}-gate.bin').read_bytes()
        assert b'TGExtraIncomingReplayDeleteForTest\0' in code
        assert code_in_header(after, index) == code, 'Artifact header must contain the actual shipped adapter bytes'
    rebuild(patches, check=True)
    artifact.write_bytes(before)
    try:
        rebuild(patches, check=True)
    except subprocess.CalledProcessError as error:
        assert 'RuntimeIncomingPatterns.h' in error.stderr
    else:
        raise AssertionError('Check must reject matcher data compiled from another payload')
    assert source_header.read_bytes() == original, 'Temporary profile builds must leave workspace runtime metadata intact'
print('PASS runtime adapter metadata: actual compiled gates, changed compiler output, stale-artifact rejection and isolated rebuilds')
