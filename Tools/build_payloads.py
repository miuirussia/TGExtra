#!/usr/bin/env python3
"""Rebuild existing reviewed profiles' C payloads without reference IPAs (macOS/Clang)."""
import argparse
import json
import struct
from pathlib import Path

from payloads import compile_payload, ipatch_payload
from prepare_native_tl import payload_template as native_payload
from prepare_rust_patch import PATCH_NAME, SELECTORS
from portable import payload_template as rust_payload, profile_identifier
from prepare_secret_chats import GATES, payload_source as secret_source, payload_template as secret_payload

ROOT = Path(__file__).resolve().parents[1]


def incoming_runtime_header(patterns):
    array = lambda value: '{' + ','.join(f'0x{x:02x}' for x in value) + '}'
    names = tuple(patterns)
    if names[:2] != ('incoming-global', 'incoming-messages'):
        raise ValueError('incomplete incoming replay gate patterns')
    lines = ['// Generated from the same reviewed incoming adapters; relocation bits alone are masked.',
             'typedef struct { unsigned long size; const unsigned char *bytes, *mask; } TGEIncomingGate;']
    for index, name in enumerate(names):
        code, mask = patterns[name]
        lines += [f'static const unsigned char TGEIncomingCode{index}[] = ' + array(code) + ';',
                  f'static const unsigned char TGEIncomingMask{index}[] = ' + array(mask) + ';']
    lines.append('static const TGEIncomingGate TGEIncomingGates[] = {')
    lines += [f'    {{ {len(patterns[name][0])}, TGEIncomingCode{index}, TGEIncomingMask{index} }},'
              for index, name in enumerate(names)]
    return ('\n'.join(lines + ['};']) + '\n').encode()


def rebuild(patches, check=False):
    def write(path, data):
        if check:
            if path.read_bytes() != data:
                raise ValueError(f'stale C payload: {path}; run python3 Tools/build_payloads.py')
        elif not path.exists() or path.read_bytes() != data:
            path.write_bytes(data)

    for path in sorted(patches.glob('*/patch.json')):
        item = json.loads(path.read_text())
        identifier = path.parent.name
        if identifier == 'swiftgram-filtered-posts-v1':
            code, relocations = ipatch_payload(path.parent/'payloads/layout.c', 'bridge.layout', {'_dlsym': 'import.dlsym'})
            patch, = item['components'][0]['variants'][0]['binaries']
            block, = patch['payloads']
            if check and (block['size'] != len(code) or block['relocations'] != relocations):
                raise ValueError('stale filtered-message layout payload metadata')
            block.update(size=len(code), relocations=relocations)
            write(path.parent/block['source'], code)
            write(path, (json.dumps(item, indent=2)+'\n').encode())
            print(('Checked ' if check else 'Built ')+identifier)
            continue
        if identifier == 'notification-calls-v1':
            incoming = {}
            for variant in item['components'][0]['variants']:
                for patch in variant['binaries']:
                    for block in patch['payloads']:
                        imports = {'_Original': 'entry' if patch['id'] in ('postbox', 'global') else 'bridge.trampoline', '_dlsym': 'import.dlsym'} if block['id'] == 'bridge.gate' else (
                            {'_File': 'file', '_Body': 'body'} if patch['id'] == 'postbox' else {'_Rest': 'rest'})
                        code, relocations = ipatch_payload(path.parent / Path(block['source']).with_suffix('.c'), block['id'], imports)
                        if check and (block['size'] != len(code) or block['relocations'] != relocations):
                            raise ValueError('stale notification/call payload metadata')
                        block.update(size=len(code), relocations=relocations)
                        write(path.parent / block['source'], code)
                        if patch['id'].startswith('incoming-') and block['id'] == 'bridge.gate':
                            mask = bytearray(b'\xff' * len(code))
                            for relocation in relocations:
                                offset = relocation['offset']
                                if relocation['type'] in ('b', 'bl'):
                                    struct.pack_into('<I', mask, offset, 0xfc000000)
                                elif relocation['type'] == 'adrp_add':
                                    struct.pack_into('<II', mask, offset, 0x9f00001f, 0xffc003ff)
                                else:
                                    raise ValueError('unknown incoming gate relocation')
                            pattern = (code, bytes(mask))
                            if patch['id'] in incoming and incoming[patch['id']] != pattern:
                                raise ValueError('incoming gate code differs between clients')
                            incoming[patch['id']] = pattern
            if incoming:
                header = incoming_runtime_header(incoming)
                write(path.parent / 'RuntimeIncomingPatterns.h', header)
                if patches.resolve() == (ROOT / 'Patches').resolve():
                    write(ROOT / 'Sources/tgapi/NativeIncomingProfiles.h', header)
            write(path, (json.dumps(item, indent=2)+'\n').encode())
            print(('Checked ' if check else 'Built ')+identifier)
            continue
        if identifier == 'secret-chats-v1':
            for name in GATES:
                write(path.parent/f'payloads/{name}.c', secret_source(name).encode())
            for variant in item['components'][0]['variants']:
                for patch in variant['binaries']:
                    for block in patch['payloads']:
                        name = Path(block['source']).stem
                        code, relocations = secret_payload(name, block['id'],
                            'original.'+block['id'].removeprefix('bridge.'),
                            source=path.parent/Path(block['source']).with_suffix('.c'))
                        if check and (block['size'] != len(code) or block['relocations'] != relocations):
                            raise ValueError('stale secret-chat payload metadata')
                        block.update(size=len(code), relocations=relocations)
                        write(path.parent/block['source'], code)
            write(path, (json.dumps(item, indent=2)+'\n').encode())
            print(('Checked ' if check else 'Built ')+identifier)
            continue
        if identifier == 'swiftgram-pro-status-v1':
            code, fixups = compile_payload(path.parent/'payloads/status.c')
            if fixups or len(code) != 20:
                raise ValueError('Swift witness adapter must remain exactly 20 bytes without fixups')
            write(path.parent/'payloads/status.bin', code)
            print(('Checked ' if check else 'Built ')+identifier)
            continue
        if identifier != 'native-tl-v1' and not identifier.startswith('rust-abi5-'):
            continue
        variant, = item['components'][0]['variants']
        patch, = variant['binaries']
        files = {}
        for block in patch['payloads']:
            name = block['id'].removeprefix('bridge.')
            source = path.parent/Path(block['source']).with_suffix('.c')
            if identifier == 'native-tl-v1':
                code, relocations = native_payload(name, source=source)
            else:
                code, relocations = rust_payload(*SELECTORS[name], name, source=source)
            block.update(size=len(code), relocations=relocations)
            files[block['source']] = code
        destination = path.parent
        if identifier.startswith('rust-abi5-'):
            new_identifier = profile_identifier(patch, files)
            destination = patches/new_identifier
            item['name'] = PATCH_NAME
            variant.update(id=new_identifier, description=item['name'])
            if check and destination != path.parent:
                raise ValueError(f'stale Rust profile identity: {path.parent}')
            if not check and destination != path.parent and destination.exists():
                raise ValueError(f'Rust profile destination already exists: {destination}')
        for source, data in files.items():
            write(path.parent/source, data)
        write(path, (json.dumps(item, indent=2)+'\n').encode())
        if not check and destination != path.parent:
            path.parent.rename(destination)
        print(('Checked ' if check else 'Built ')+destination.name)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    rebuild(ROOT/'Patches', args.check)
