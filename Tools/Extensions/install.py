#!/usr/bin/env python3
"""Inject TGExtraExtension into an extracted, decrypted .app BEFORE final IPA signing.

The shared App Group must already exist in both provisioning profiles. This helper
never invents entitlements or copies the application's UI tweak into an extension.
"""
import argparse
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import tempfile

LOAD = '@executable_path/Frameworks/TGExtraExtension.dylib'
POINTS = {'com.apple.usernotifications.service', 'com.apple.share-services'}


def slices(data):
    magic = data[:4]
    if magic == b'\xcf\xfa\xed\xfe':
        return [(0, len(data))]
    if magic not in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
        raise ValueError('expected a little-endian 64-bit Mach-O or universal binary')
    count, = struct.unpack_from('>I', data, 4)
    width = 32 if magic[-1] == 0xbf else 20
    if count > 32 or 8 + count * width > len(data):
        raise ValueError('invalid universal binary')
    result = []
    for i in range(count):
        p = 8 + i * width
        if width == 32:
            offset, length = struct.unpack_from('>QQ', data, p + 8)
        else:
            offset, length = struct.unpack_from('>II', data, p + 8)
        if offset < 8 + count * width or length < 32 or offset + length > len(data):
            raise ValueError('invalid Mach-O slice range')
        if any(offset < a + b and a < offset + length for a, b in result):
            raise ValueError('overlapping Mach-O slices')
        result.append((offset, length))
    return result


def inject(data):
    out = bytearray(data)
    name = LOAD.encode() + b'\0'
    size = (24 + len(name) + 7) & ~7
    addition = struct.pack('<IIIIII', 0xc, size, 24, 0, 0x10000, 0x10000) + name
    addition += bytes(size - len(addition))
    for base, length in slices(data):
        if data[base:base + 4] != b'\xcf\xfa\xed\xfe':
            raise ValueError('unsupported Mach-O slice')
        ncmds, sizeofcmds = struct.unpack_from('<II', data, base + 16)
        if sizeofcmds > length - 32 or ncmds > sizeofcmds // 8:
            raise ValueError('invalid load command table')
        p, end, first_section, installed = base + 32, base + 32 + sizeofcmds, base + length, False
        for _ in range(ncmds):
            if p + 8 > end:
                raise ValueError('truncated load command')
            command, command_size = struct.unpack_from('<II', data, p)
            if command_size < 8 or command_size % 8 or p + command_size > end:
                raise ValueError('invalid load command size')
            if command in (0x21, 0x2c):
                if command_size < 20 or struct.unpack_from('<I', data, p + 16)[0]:
                    raise ValueError('decrypt the extension executable before injection')
            if command == 0xc:
                string_offset, = struct.unpack_from('<I', data, p + 8)
                if string_offset < 24 or string_offset >= command_size:
                    raise ValueError('invalid dylib command')
                installed |= data[p + string_offset:p + command_size].split(b'\0', 1)[0] == name[:-1]
            if command == 0x19:
                if command_size < 72:
                    raise ValueError('invalid segment command')
                count, = struct.unpack_from('<I', data, p + 64)
                if count > (command_size - 72) // 80:
                    raise ValueError('invalid section table')
                for i in range(count):
                    section = p + 72 + 80 * i
                    section_size, = struct.unpack_from('<Q', data, section + 40)
                    offset, = struct.unpack_from('<I', data, section + 48)
                    flags, = struct.unpack_from('<I', data, section + 64)
                    if section_size and offset and (flags & 0xff) not in (1, 0xc, 0x12):
                        first_section = min(first_section, base + offset)
            p += command_size
        if p != end:
            raise ValueError('load command count disagrees with table length')
        if installed:
            continue
        if end + size > first_section or end + size > base + length or any(data[end:end + size]):
            raise ValueError('extension has insufficient zeroed Mach-O header padding')
        out[end:end + size] = addition
        struct.pack_into('<II', out, base + 16, ncmds + 1, sizeofcmds + size)
    return bytes(out)


def entitlements(bundle):
    result = subprocess.run(['codesign', '-d', '--entitlements', ':-', str(bundle)], capture_output=True, check=True)
    start = result.stdout.find(b'<?xml')
    if start < 0:
        raise ValueError(f'no readable signing entitlements: {bundle}')
    return plistlib.loads(result.stdout[start:])


def atomic_write(path, data):
    mode = path.stat().st_mode & 0o777 if path.exists() else 0o644
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temporary:
        temporary.write(data)
        staged = Path(temporary.name)
    try:
        staged.chmod(mode)
        os.replace(staged, path)
    finally:
        staged.unlink(missing_ok=True)


def install(app, dylib, app_group=None):
    app = app.resolve(strict=True)
    dylib = dylib.resolve(strict=True)
    if app.suffix != '.app':
        raise ValueError('--app must be an extracted application bundle')
    # Validate the supplied payload, not just its name.
    payload = dylib.read_bytes()
    payload_cpus = set()
    for base, length in slices(payload):
        if payload[base:base + 4] != b'\xcf\xfa\xed\xfe' or struct.unpack_from('<I', payload, base + 12)[0] != 6:
            raise ValueError('--dylib must contain MH_DYLIB slices')
        payload_cpus.add(struct.unpack_from('<I', payload, base + 4)[0])
    app_groups = set(entitlements(app).get('com.apple.security.application-groups', []))
    plans = []
    if (app / 'PlugIns').is_symlink():
        raise ValueError('PlugIns cannot be a symbolic link')
    for extension in sorted((app / 'PlugIns').glob('*.appex')):
        if extension.is_symlink():
            raise ValueError(f'extension cannot be a symbolic link: {extension}')
        info = plistlib.loads((extension / 'Info.plist').read_bytes())
        point = info.get('NSExtension', {}).get('NSExtensionPointIdentifier')
        if point not in POINTS:
            continue
        executable = info.get('CFBundleExecutable', '')
        if not executable or Path(executable).name != executable:
            raise ValueError('unsafe extension executable path')
        binary = extension / executable
        if binary.is_symlink():
            raise ValueError('extension executable cannot be a symbolic link')
        groups = app_groups & set(entitlements(extension).get('com.apple.security.application-groups', []))
        group = app_group or 'group.' + plistlib.loads((app / 'Info.plist').read_bytes())['CFBundleIdentifier']
        if point == 'com.apple.usernotifications.service' and group not in groups:
            raise ValueError(f'{extension.name}: {group} must be entitled in BOTH application and extension')
        original = binary.read_bytes()
        if any(struct.unpack_from('<I', original, base + 4)[0] not in payload_cpus for base, length in slices(original)):
            raise ValueError(f'{extension.name}: extension CPU architecture is missing from dylib')
        patched = inject(original)
        if (extension / 'Frameworks').is_symlink() or (extension / 'Frameworks/TGExtraExtension.dylib').is_symlink():
            raise ValueError('extension Frameworks and dylib cannot be symbolic links')
        if group in groups:
            info['TGExtraSharedAppGroup'] = group
        plans.append((extension, binary, patched, info))
    if not plans:
        raise ValueError('application contains no notification service or share extensions')
    # All executable and entitlement checks finish before changing any bundle.
    for extension, binary, patched, info in plans:
        frameworks = extension / 'Frameworks'
        if frameworks.is_symlink():
            raise ValueError('Frameworks cannot be a symbolic link')
        frameworks.mkdir(exist_ok=True)
        shutil.copy2(dylib, frameworks / 'TGExtraExtension.dylib')
        atomic_write(binary, patched)
        atomic_write(extension / 'Info.plist', plistlib.dumps(info))
        metadata = app / 'TGExtraRustBridge.plist'
        if metadata.is_file():
            # Runtime verifies ABI and the actual image UUID before using addresses.
            atomic_write(extension / metadata.name, metadata.read_bytes())
        print(f'Injected {extension.name}: {LOAD}')
    if app_group:
        info = plistlib.loads((app / 'Info.plist').read_bytes())
        info['TGExtraSharedAppGroup'] = app_group
        atomic_write(app / 'Info.plist', plistlib.dumps(info))
    print('Re-sign embedded dylibs, extensions and then the application with the existing App Group entitlements before installing the IPA.')
    return len(plans)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, required=True)
    parser.add_argument('--dylib', type=Path, default=Path(__file__).with_name('TGExtraExtension.dylib'),
                        help='defaults to TGExtraExtension.dylib beside this installer')
    parser.add_argument('--app-group', help='existing shared entitlement, for re-signed bundle IDs')
    args = parser.parse_args()
    try:
        install(args.app, args.dylib, args.app_group)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        parser.exit(1, f'extension installation: {error}\n')
