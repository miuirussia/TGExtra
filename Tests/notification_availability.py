#!/usr/bin/env python3
"""Execute incoming notification readiness against the Apple Objective-C runtime."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='tgextra-incoming-readiness-') as tmp:
    hooks = Path(tmp) / 'hooks'
    subprocess.run(['clang', '-O2', '-Wall', '-Werror', '-Wno-unused-parameter',
                    str(root / 'Tests/native_feature_hooks.c'), '-o', str(hooks)], check=True)
    subprocess.run([str(hooks)], check=True)
    binary = Path(tmp) / 'tests'
    subprocess.run(['clang', '-fobjc-arc', '-fblocks', '-O2', '-Wall', '-Werror', '-Wno-unused-parameter',
                    '-framework', 'Foundation', str(root / 'Tests/incoming_native_availability.m'),
                    '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
