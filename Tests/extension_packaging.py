#!/usr/bin/env python3
"""Exercise executable injection, entitlement gates and inclusion in release archives."""
import importlib.util
import io
import json
import lzma
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import sys
import tempfile
import tarfile
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'Tools'))
from package_ipatch import package, sideload_deb, extension_from_deb
spec = importlib.util.spec_from_file_location('extension_install', ROOT / 'Tools/Extensions/install.py')
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


def executable(padding=512, cryptid=0, filetype=2):
    segment = bytearray(152)
    struct.pack_into('<II', segment, 0, 0x19, len(segment))
    struct.pack_into('<I', segment, 64, 1)
    struct.pack_into('<Q', segment, 72 + 40, 4)
    first = 32 + len(segment) + 24 + padding
    struct.pack_into('<I', segment, 72 + 48, first)
    encryption = struct.pack('<IIIIII', 0x2c, 24, first, 4, cryptid, 0)
    header = struct.pack('<IIIIIIII', 0xfeedfacf, 0x100000c, 0, filetype, 2, len(segment) + len(encryption), 0, 0)
    return header + segment + encryption + bytes(padding) + b'CODE'


class ExtensionPackaging(unittest.TestCase):
    def test_release_cli_needs_no_theos_and_deduplicates_resources(self):
        with tempfile.TemporaryDirectory() as temporary:
            temporary = Path(temporary)
            payload = executable(filetype=6)
            data = io.BytesIO()
            with tarfile.open(fileobj=data, mode='w') as archive:
                for name, body in [('TGExtra.dylib', b'main'), ('TGExtraExtension.dylib', payload)]:
                    entry = tarfile.TarInfo('Library/MobileSubstrate/DynamicLibraries/' + name)
                    entry.size = len(body)
                    archive.addfile(entry, io.BytesIO(body))
            body = lzma.compress(data.getvalue(), format=lzma.FORMAT_ALONE)
            header = b'data.tar.lzma/'.ljust(16) + b'0'.ljust(12) + b'0'.ljust(6) * 2 + b'100644'.ljust(8) + str(len(body)).encode().ljust(10) + b'`\n'
            deb = temporary/'input.deb'
            deb.write_bytes(b'!<arch>\n' + header + body + (b'\n' if len(body) % 2 else b''))
            self.assertEqual(extension_from_deb(deb.read_bytes()), payload)
            client = temporary/'client.ipatch'
            variants = [{'id': name, 'bundle_ids': ['test.telegram'], 'binaries': [
                {'id': 'main', 'path': 'Telegram', 'edits': []}]} for name in ['native-tl-v1', 'rust', 'secret']]
            with zipfile.ZipFile(client, 'w') as archive:
                archive.writestr('manifest.json', json.dumps({'format': 'ipatch', 'version': 4, 'name': 'Client', 'components': [{
                    'id': 'required', 'name': 'TGExtra', 'match': 'all_matching', 'variants': variants}]}))
            output = temporary/'result.ipatch'
            subprocess.run([sys.executable, str(ROOT/'Tools/package_ipatch.py'), '--deb', str(deb),
                '--merge', str(client), '--output', str(output)], env=dict(os.environ, PATH='/not-installed', THEOS='/not-installed'),
                check=True, capture_output=True)
            with zipfile.ZipFile(output) as archive:
                value = json.loads(archive.read('manifest.json'))
                resources = [r for c in value['components'] for v in c['variants'] for r in v.get('resources', [])]
                self.assertEqual(len(resources), 1, 'Composable matching variants must not install a resource repeatedly')
                self.assertEqual(resources[0]['destination'], 'TGExtraExtensionInstaller.zip')
                installer_zip = archive.read('extensions/TGExtraExtensionInstaller.zip')
                with zipfile.ZipFile(io.BytesIO(installer_zip)) as installer_archive:
                    self.assertEqual(installer_archive.read('TGExtraExtension.dylib'), payload)

    def test_sideload_deb_excludes_extension_bridge_but_keeps_main_tweak(self):
        output = io.BytesIO()
        with tarfile.open(fileobj=output, mode='w:xz') as archive:
            for name in ('TGExtra.dylib', 'TGExtraExtension.dylib', 'TGExtraExtension.plist'):
                entry = tarfile.TarInfo('var/jb/Library/MobileSubstrate/DynamicLibraries/' + name)
                entry.size = 4
                archive.addfile(entry, io.BytesIO(b'data'))
        body = output.getvalue()
        header = b'data.tar.xz/'.ljust(16) + b'0'.ljust(12) + b'0'.ljust(6) + b'0'.ljust(6) + b'100644'.ljust(8)
        header += str(len(body)).encode().ljust(10) + b'`\n'
        original = b'!<arch>\n' + header + body + (b'\n' if len(body) % 2 else b'')
        result = sideload_deb(original)
        self.assertIn(b'data.tar.gz/', result[:68])
        size = int(result[56:66])
        with tarfile.open(fileobj=io.BytesIO(result[68:68 + size]), mode='r:gz') as archive:
            self.assertEqual([Path(e.name).name for e in archive.getmembers()], ['TGExtra.dylib'])
        # The actual jailbreak DEB is untouched; filtering concerns only its iPatch copy.
        with tarfile.open(fileobj=io.BytesIO(original[68:68 + len(body)]), mode='r:xz') as archive:
            self.assertEqual(len(archive.getmembers()), 3)

    def test_injection_is_idempotent_and_preserves_code(self):
        data = executable()
        injected = installer.inject(data)
        self.assertIn(installer.LOAD.encode(), injected)
        self.assertEqual(len(data), len(injected))
        self.assertEqual(injected[-4:], b'CODE')
        self.assertEqual(installer.inject(injected), injected)

    def test_rejects_encrypted_or_tight_or_corrupt_executables(self):
        for data in (executable(0), executable(cryptid=1), b'junk', executable()[:100]):
            with self.assertRaises((ValueError, struct.error)):
                installer.inject(data)

    def test_validates_all_extensions_before_installing(self):
        with tempfile.TemporaryDirectory() as temporary:
            app = Path(temporary) / 'Telegram.app'
            app.mkdir()
            (app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'test.telegram'}))
            dylib = Path(temporary) / 'TGExtraExtension.dylib'
            dylib.write_bytes(executable(filetype=6))
            for name in ('A', 'B'):
                extension = app / 'PlugIns' / (name + '.appex')
                extension.mkdir(parents=True)
                (extension / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': name, 'NSExtension': {
                    'NSExtensionPointIdentifier': 'com.apple.usernotifications.service'}}))
                (extension / name).write_bytes(executable())
            entitled = {'com.apple.security.application-groups': ['group.test.telegram']}
            with patch.object(installer, 'entitlements', side_effect=lambda bundle: {} if bundle.name == 'B.appex' else entitled):
                with self.assertRaisesRegex(ValueError, 'BOTH'):
                    installer.install(app, dylib)
            self.assertEqual((app / 'PlugIns/A.appex/A').read_bytes(), executable())
            self.assertFalse((app / 'PlugIns/A.appex/Frameworks').exists())
            with patch.object(installer, 'entitlements', return_value=entitled):
                self.assertEqual(installer.install(app, dylib), 2)
                self.assertEqual(installer.install(app, dylib), 2)
            for name in ('A', 'B'):
                extension = app / 'PlugIns' / (name + '.appex')
                self.assertIn(installer.LOAD.encode(), (extension / name).read_bytes())
                self.assertEqual((extension / 'Frameworks/TGExtraExtension.dylib').read_bytes(), dylib.read_bytes())
                self.assertEqual(plistlib.loads((extension / 'Info.plist').read_bytes())['TGExtraSharedAppGroup'], 'group.test.telegram')

    def test_release_archive_contains_payload_and_installer(self):
        with tempfile.TemporaryDirectory() as temporary:
            temporary = Path(temporary)
            deb = temporary / 'test.deb'
            deb.write_bytes(b'!<arch>\nfixture')
            dylib = temporary / 'TGExtraExtension.dylib'
            dylib.write_bytes(executable(filetype=6))
            client = temporary / 'client.ipatch'
            value = {'format': 'ipatch', 'version': 4, 'name': 'Client', 'components': [{
                'id': 'required', 'name': 'TGExtra', 'match': 'all_matching', 'variants': [{
                    'id': 'client', 'bundle_ids': ['test.telegram'], 'binaries': [{'id': 'main', 'path': 'Telegram', 'edits': []}]}]}]}
            with zipfile.ZipFile(client, 'w') as archive:
                archive.writestr('manifest.json', json.dumps(value))
            output = temporary / 'release.ipatch'
            package(output, deb=deb, merges=[client], extension_dylib=dylib)
            with zipfile.ZipFile(output) as archive:
                bundle = archive.read('extensions/TGExtraExtensionInstaller.zip')
                with zipfile.ZipFile(io.BytesIO(bundle)) as contents:
                    self.assertEqual(contents.read('TGExtraExtension.dylib'), dylib.read_bytes())
                    self.assertIn(b'def install(', contents.read('install.py'))
                manifest = json.loads(archive.read('manifest.json'))
                resources = manifest['components'][0]['variants'][0]['resources']
                self.assertEqual({r['destination'] for r in resources}, {
                    'TGExtraExtensionInstaller.zip'})
                self.assertTrue(all(not r['destination'].endswith(('.dylib', '.deb')) for r in resources),
                                'Executable libraries must use the DEB/tweak path accepted by the engine')


if __name__ == '__main__':
    unittest.main()
