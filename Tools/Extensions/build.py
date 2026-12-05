#!/usr/bin/env python3
"""Build the small extension-only dylib (never link the application tweak into appex)."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def build(output, architectures=('arm64',), catalyst=False):
    sdk_name = 'macosx' if catalyst else 'iphoneos'
    sdk = subprocess.check_output(['xcrun', '--sdk', sdk_name, '--show-sdk-path'], text=True).strip()
    theos = Path(os.environ.get('THEOS', ROOT / '.build/theos'))
    logos = theos / 'bin/logos.pl'
    if not logos.is_file():
        raise ValueError(f'Logos missing: {logos}; set THEOS to the installed Theos directory')
    directory = ROOT / 'Sources/tgapi/Extensions'
    sources = [directory / name for name in ('SharedContainer.m', 'NotificationPacket.m', 'SwiftgramSharePhoto.m', 'ExtensionRustRuntime.m', 'ExtensionRustBridge.m', 'NotificationPostboxNative.m')]
    sources += [ROOT / 'Sources/tgapiC/HistoryAccount.m', ROOT / 'Sources/tgapiC/HostTLSchema.m']
    output = Path(output).resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='tgextra-extension-') as temporary:
        temporary = Path(temporary)
        for name in ('NotificationExtension', 'SwiftgramSharePhoto'):
            generated = temporary / (name + '.m')
            generated.write_bytes(subprocess.check_output(['perl', str(logos), '-c', 'generator=internal', str(directory / (name + '.x'))]))
            sources.append(generated)
        slices = []
        for arch in architectures:
            flags = ['-isysroot', sdk, '-fobjc-arc', '-fblocks', '-Os', '-DTGEXTRA_EXTENSION_TARGET=1',
                     '-Wno-incomplete-implementation', '-I', str(directory), '-I', str(directory.parent),
                     '-I', str(ROOT / 'Sources/tgapiC/include')]
            if catalyst:
                frameworks = Path(sdk) / 'System/iOSSupport/System/Library/Frameworks'
                flags += ['-target', f'{arch}-apple-ios17.0-macabi', '-iframework', str(frameworks), '-F', str(frameworks)]
            else:
                flags += ['-target', f'{arch}-apple-ios14.0', '-fapplication-extension']
                if arch == 'arm64e':
                    flags += ['-fptrauth-objc-class-ro']
            objects = []
            for index, source in enumerate(sources):
                obj = temporary / f'{arch}-{index}.o'
                subprocess.run(['xcrun', 'clang', *flags, '-c', str(source), '-o', str(obj)], check=True)
                objects.append(obj)
            binary = temporary / f'{arch}.dylib'
            swift_flags = ['-sdk', sdk, '-target', f'{arch}-apple-ios17.0-macabi' if catalyst else f'{arch}-apple-ios14.0',
                           '-module-name', 'TGExtraExtensionPostbox', '-module-cache-path', str(temporary / 'swift-cache')]
            if catalyst:
                swift_flags += ['-F', str(frameworks)]
            elif arch == 'arm64e':
                swift_flags += ['-Xfrontend', '-sign-class-ro', '-Xcc', '-fptrauth-objc-class-ro']
            policy = temporary / f'{arch}-postbox.o'
            subprocess.run(['xcrun', 'swiftc', *swift_flags, '-Osize', '-whole-module-optimization', '-parse-as-library',
                            '-emit-object', str(directory / 'NotificationPostbox.swift'), '-o', str(policy)], check=True)
            objects.append(policy)
            subprocess.run(['xcrun', 'swiftc', *swift_flags, '-emit-library', *map(str, objects),
                            '-Xclang-linker', '-isysroot', '-Xclang-linker', sdk,
                            '-framework', 'Foundation', '-framework', 'UIKit', '-framework', 'ImageIO',
                            '-framework', 'CoreGraphics', '-lz', '-Xlinker', '-install_name', '-Xlinker', '@rpath/TGExtraExtension.dylib',
                            '-o', str(binary)], check=True)
            slices.append(binary)
        subprocess.run(['xcrun', 'lipo', '-create', *map(str, slices), '-output', str(output)], check=True)
        if not catalyst:
            subprocess.run(['codesign', '--force', '--sign', '-', str(output)], check=True)
    return output


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--arch', action='append', dest='architectures')
    parser.add_argument('--catalyst', action='store_true')
    args = parser.parse_args()
    build(args.output, args.architectures or ['arm64'], args.catalyst)
