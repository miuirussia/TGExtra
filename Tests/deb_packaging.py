#!/usr/bin/env python3
"""Compare Linux DEB assembly with Theos, preserving links, permissions and metadata."""
import lzma
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'Tools'))
from package_deb import stage, package
from check_packages import deb_members, tar_members
from release_checksums import checksums


def contents(path):
    members = deb_members(path.read_bytes())
    output = []
    for name in ('control.tar.gz', 'data.tar.lzma'):
        data = lzma.decompress(members[name]) if name.endswith('.lzma') else members[name]
        entries = tar_members(data)
        output.append({key: (entry.mode, entry.uid, entry.gid, entry.type, entry.linkname, body)
                       for key, (entry, body) in entries.items()})
    return output


class DebPackaging(unittest.TestCase):
    def test_matches_theos_for_all_schemes(self):
        theos = Path(os.environ.get('THEOS', ROOT / '.build/theos'))
        for arch, prefix in (('iphoneos-arm', ''), ('iphoneos-arm64', 'var/jb'), ('iphoneos-arm64e', '')):
            with self.subTest(arch=arch), tempfile.TemporaryDirectory() as name:
                root = Path(name)
                tree = root / 'stage'
                control = tree / 'DEBIAN'
                control.mkdir(parents=True)
                control.chmod(0o755)
                (control / 'control').write_text(f'Package: test.tgextra\nVersion: 1.2.3-4\nArchitecture: {arch}\n'
                                                'Description: Package fixture\nMaintainer: Test <test@example.com>\n')
                postinst = control / 'postinst'
                postinst.write_text('#!/bin/sh\nexit 0\n')
                postinst.chmod(0o755)
                library = tree / prefix / 'Library/Application Support/TGExtra'
                library.mkdir(parents=True)
                payload = library / 'fixture.dylib'
                payload.write_bytes(b'\x00signed library bytes\xff')
                payload.chmod(0o755)
                (library / 'current').symlink_to('fixture.dylib')
                staged = stage(tree, root / f'test.tgextra_1.2.3-4_{arch}.deb')
                actual = package(staged, root / 'out')
                expected = root / 'theos.deb'
                subprocess.run(['perl', str(theos / 'bin/dm.pl'), '-Zlzma', '-z9', '-b', str(tree), str(expected)], check=True)
                assembled, reference = contents(actual), contents(expected)
                for entries in assembled:
                    self.assertTrue(all(values[1:3] == (0, 0) for values in entries.values()))
                if sys.platform == 'darwin':
                    # A local dm.pl invocation has no fakeroot on macOS.
                    reference = [{key: (values[0], 0, 0, *values[3:]) for key, values in entries.items()}
                                 for entries in reference]
                self.assertEqual(assembled, reference)
                if sys.platform == 'linux':
                    result = subprocess.check_output(['dpkg-deb', '--field', str(actual), 'Architecture'], text=True)
                    self.assertEqual(result.strip(), arch)

    def test_filename_must_match_control_metadata(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            (root / 'stage/DEBIAN').mkdir(parents=True)
            (root / 'stage/DEBIAN/control').write_text('Package: test.tgextra\nVersion: 1\nArchitecture: iphoneos-arm\n')
            staged = stage(root / 'stage', root / 'wrong.deb')
            with self.assertRaisesRegex(ValueError, 'control metadata'):
                package(staged, root / 'out')

    def test_checksums_cover_all_final_archives(self):
        with tempfile.TemporaryDirectory() as name:
            root = Path(name)
            for arch in ('iphoneos-arm', 'iphoneos-arm64', 'iphoneos-arm64e'):
                for suffix in ('deb', 'ipatch'):
                    (root / f'test_1_{arch}.{suffix}').write_bytes(b'abc')
            body = checksums(root)
            self.assertEqual(body.count('### '), 6)
            self.assertEqual(body.count('* MD5: 900150983cd24fb0d6963f7d28e17f72'), 6)
            self.assertEqual(body.count('* SHA256: ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'), 6)


if __name__ == '__main__':
    unittest.main()
