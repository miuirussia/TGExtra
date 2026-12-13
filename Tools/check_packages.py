#!/usr/bin/env python3
"""Validate the three release DEBs and their matching iPatch payloads."""
import argparse
import io
import lzma
from pathlib import Path
import struct
import tarfile
import zipfile

from package_ipatch import read_archive, manifest, repository_components

SCHEMES = {'iphoneos-arm': '', 'iphoneos-arm64': 'var/jb/', 'iphoneos-arm64e': ''}


def deb_members(data):
    if not data.startswith(b'!<arch>\n'):
        raise ValueError('Invalid DEB signature')
    members, offset = {}, 8
    while offset < len(data):
        header = data[offset:offset + 60]
        if len(header) != 60 or header[58:] != b'`\n':
            raise ValueError('Invalid DEB member header')
        size = int(header[48:58])
        name = header[:16].decode('ascii').strip().rstrip('/')
        start = offset + 60
        if size < 0 or start + size > len(data) or name in members:
            raise ValueError('Invalid or duplicate DEB member')
        members[name] = data[start:start + size]
        offset = start + size + size % 2
    if members.get('debian-binary') != b'2.0\n':
        raise ValueError('Unsupported Debian archive version')
    return members


def tar_members(data):
    entries = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode='r:*') as archive:
        for entry in archive:
            name = entry.name.removeprefix('./')
            if name in entries:
                raise ValueError(f'Duplicate archive path: {name}')
            entries[name] = (entry, archive.extractfile(entry).read() if entry.isfile() else None)
    return entries


def architectures(data):
    magic, count = struct.unpack_from('>II', data)
    if magic != 0xcafebabe or count != 2:
        raise ValueError('Expected a universal library with two architectures')
    found = set()
    for index in range(count):
        cpu, subtype, offset, size, _ = struct.unpack_from('>IIIII', data, 8 + index * 20)
        if offset + size > len(data) or size < 32:
            raise ValueError('Invalid universal library slice')
        header = struct.unpack_from('<IIII', data, offset)
        if header != (0xfeedfacf, cpu, subtype, 6):
            raise ValueError('Expected a Mach-O dynamic library matching its fat header')
        found.add((cpu, subtype & 0xffffff))
    if found != {(0x100000c, 0), (0x100000c, 2)}:
        raise ValueError(f'Unexpected library architectures: {found}')


def check(directory, patches):
    packages = sorted(Path(directory).glob('*.deb'))
    if len(packages) != len(SCHEMES):
        raise ValueError('Expected exactly three release DEBs')
    _, payloads = repository_components(Path(patches))
    seen, extensions = set(), set()
    for deb in packages:
        raw = deb.read_bytes()
        members = deb_members(raw)
        control = tar_members(members['control.tar.gz'])['control'][1].decode()
        fields = dict(line.split(': ', 1) for line in control.splitlines() if ': ' in line)
        arch = fields['Architecture']
        if arch not in SCHEMES or arch in seen:
            raise ValueError(f'Unexpected or duplicate package architecture: {arch}')
        seen.add(arch)
        if deb.name != f"{fields['Package']}_{fields['Version']}_{arch}.deb":
            raise ValueError('DEB filename differs from its control metadata')
        entries = tar_members(lzma.decompress(members['data.tar.lzma']))
        prefix = SCHEMES[arch]
        library = prefix + 'Library/MobileSubstrate/DynamicLibraries/'
        for name in ('TGExtra', 'TGExtraExtension'):
            entry, binary = entries[library + name + '.dylib']
            if not entry.isfile() or not entry.mode & 0o111 or (entry.uid, entry.gid) != (0, 0):
                raise ValueError('Library must be executable and owned by root')
            architectures(binary)
            if library + name + '.plist' not in entries:
                raise ValueError(f'Missing filter plist: {name}')
        if prefix + 'Library/Application Support/TGExtra/TGExtra.bundle/en.lproj/Localizable.strings' not in entries:
            raise ValueError('Missing localization bundle')
        extension = entries[library + 'TGExtraExtension.dylib'][1]
        extensions.add(extension)
        archive = read_archive(deb.with_suffix('.ipatch'))
        manifest(archive)
        for name, payload in payloads.items():
            if archive.get(name) != payload:
                raise ValueError(f'iPatch differs from tested payloads: {name}')
        embedded = deb_members(archive['tweaks/' + deb.name])
        embedded_entries = tar_members(embedded.pop('data.tar.gz'))
        if embedded != {name: body for name, body in members.items() if not name.startswith('data.tar')}:
            raise ValueError('Sideload DEB changed package metadata')
        # Compare contents: rewriting gzip may change its container timestamp.
        def contents(items):
            return {name: (entry.mode, entry.uid, entry.gid, entry.type, entry.linkname, body)
                    for name, (entry, body) in items.items()}
        excluded = {library + 'TGExtraExtension.dylib', library + 'TGExtraExtension.plist'}
        if contents(embedded_entries) != contents({name: entry for name, entry in entries.items() if name not in excluded}):
            raise ValueError('iPatch must embed the matching sideload DEB')
        with zipfile.ZipFile(io.BytesIO(archive['extensions/TGExtraExtensionInstaller.zip'])) as installer:
            if installer.read('TGExtraExtension.dylib') != extension:
                raise ValueError('iPatch installer differs from the signed extension')
        print(f'PASS {deb.name}: metadata, paths, permissions, architectures and iPatch payloads')
    if len(extensions) != 1:
        raise ValueError('All schemes must use the same signed extension')
    if {path.stem for path in Path(directory).glob('*.ipatch')} != {path.stem for path in packages}:
        raise ValueError('Release DEBs and iPatch packages must match one to one')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--patches', type=Path, required=True)
    args = parser.parse_args()
    check(args.directory, args.patches)
