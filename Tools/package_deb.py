#!/usr/bin/env python3
"""Capture Theos's final staging tree, then compress it into a DEB on Linux."""
import argparse
import copy
import gzip
import io
import json
import lzma
from pathlib import Path
import tarfile


def stage(directory, deb, level=9):
    directory, deb = Path(directory), Path(deb)
    if not (directory / 'DEBIAN/control').is_file():
        raise ValueError('Theos must finish preparing DEBIAN/control before staging')
    destination = deb.with_name(deb.name + '.stage.tar')
    destination.parent.mkdir(parents=True, exist_ok=True)

    def ownership(member):
        member.uid = member.gid = 0
        member.uname, member.gname = 'root', 'wheel'
        member.pax_headers = {}
        return member

    with tarfile.open(destination, 'w', dereference=False) as archive:
        metadata = json.dumps({'filename': deb.name, 'level': level}).encode()
        entry = tarfile.TarInfo('package.json')
        entry.size = len(metadata)
        archive.addfile(entry, io.BytesIO(metadata))
        archive.add(directory, arcname='stage', filter=ownership)
    print(f'Staged {destination}')
    return destination


def ar_member(name, data):
    header = (name + '/').ljust(16) + '0'.ljust(12) + '0'.ljust(6) * 2
    header += '100644'.ljust(8) + str(len(data)).ljust(10) + '`\n'
    return header.encode('ascii') + data + (b'\n' if len(data) % 2 else b'')


def package(source, output):
    control, data = io.BytesIO(), io.BytesIO()
    with tarfile.open(source, 'r:') as staged:
        metadata = json.load(staged.extractfile('package.json'))
        filename, level = metadata['filename'], metadata['level']
        if Path(filename).name != filename or not filename.endswith('.deb') or not 1 <= level <= 9:
            raise ValueError('Invalid staged package metadata')
        fields = dict(line.split(': ', 1) for line in staged.extractfile('stage/DEBIAN/control').read().decode().splitlines()
                      if ': ' in line)
        expected = f"{fields['Package']}_{fields['Version']}_{fields['Architecture']}.deb"
        if filename != expected:
            raise ValueError(f'Package filename differs from control metadata: {filename} != {expected}')
        with tarfile.open(fileobj=control, mode='w', format=tarfile.GNU_FORMAT) as controls, \
                tarfile.open(fileobj=data, mode='w', format=tarfile.GNU_FORMAT) as contents:
            for entry in staged:
                if entry.name == 'package.json':
                    continue
                if not entry.name.startswith('stage/') and entry.name != 'stage':
                    raise ValueError(f'Unexpected staging entry: {entry.name}')
                member = copy.copy(entry)
                relative = entry.name.removeprefix('stage').lstrip('/')
                if relative == 'DEBIAN' or relative.startswith('DEBIAN/'):
                    target = controls
                    relative = relative.removeprefix('DEBIAN').lstrip('/')
                else:
                    target = contents
                member.name = './' + relative if relative else '.'
                if member.islnk():
                    prefix = 'stage/DEBIAN/' if target is controls else 'stage/'
                    if not member.linkname.startswith(prefix):
                        raise ValueError('Hard link crosses package archive boundaries')
                    member.linkname = './' + member.linkname.removeprefix(prefix)
                target.addfile(member, staged.extractfile(entry) if entry.isfile() else None)
    destination = Path(output) / filename
    destination.parent.mkdir(parents=True, exist_ok=True)
    with destination.open('wb') as archive:
        archive.write(b'!<arch>\n')
        archive.write(ar_member('debian-binary', b'2.0\n'))
        archive.write(ar_member('control.tar.gz', gzip.compress(control.getvalue(), compresslevel=level, mtime=0)))
        archive.write(ar_member('data.tar.lzma', lzma.compress(data.getvalue(), format=lzma.FORMAT_ALONE, preset=level)))
    print(f'Created {destination}')
    return destination


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('-b', '--stage', action='store_true', help='Capture the final tree instead of creating a DEB')
    parser.add_argument('-Z', choices=('lzma',), default='lzma')
    parser.add_argument('-z', type=int, choices=range(1, 10), default=9)
    parser.add_argument('--output', type=Path, default=Path('packages'))
    parser.add_argument('paths', nargs='+', type=Path)
    args = parser.parse_args()
    if args.stage:
        if len(args.paths) != 2:
            parser.error('Staging requires a directory and the intended DEB filename')
        stage(*args.paths, level=args.z)
    else:
        for source in args.paths:
            package(source, args.output)


if __name__ == '__main__':
    main()
