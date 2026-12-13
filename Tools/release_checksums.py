#!/usr/bin/env python3
"""Write portable checksums for the final release packages."""
import argparse
import hashlib
from pathlib import Path


def checksums(directory):
    sections = []
    for arch, title in (('iphoneos-arm', 'Rootful'), ('iphoneos-arm64', 'Rootless'), ('iphoneos-arm64e', 'RootHide')):
        matches = sorted(directory.glob(f'*_{arch}.deb'))
        if len(matches) != 1:
            raise ValueError(f'Expected one {title} package')
        sections.append((f'{title} ({arch})', matches[0]))
    sections.extend((f'ipatch: {path.name}', path) for path in sorted(directory.glob('*.ipatch')))
    lines = []
    for title, path in sections:
        data = path.read_bytes()
        lines.append('### ' + title)
        for name, label in (('md5', 'MD5'), ('sha1', 'SHA1'), ('sha256', 'SHA256')):
            lines.append(f'* {label}: {hashlib.new(name, data).hexdigest()}')
        lines.append('')
    return '\n'.join(lines) + '\n'


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    args.output.write_text(checksums(args.directory))
