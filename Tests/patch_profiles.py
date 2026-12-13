#!/usr/bin/env python3
"""Run each profile test on its required platform without dropping mixed suites."""
import argparse
import importlib
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))

NATIVE = {
    'rust_portable.PortableRustTests.test_engine_links_and_executes_objc_bridge_on_two_layouts',
    'secret_chats.SecretChatTests.test_policies',
    'secret_chats.SecretChatTests.test_production_bridges',
    'swiftgram_pro_ipatch.SwiftgramProIpatchTests.test_payload_preserves_the_reviewed_witness_abi_and_error_path',
}


def cases(suite):
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from cases(item)
        else:
            yield item


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('platform', choices=('portable', 'native'))
    args = parser.parse_args()
    loader = unittest.defaultTestLoader
    tests = [test for module in ('rust_portable', 'secret_chats', 'swiftgram_pro_ipatch')
             for test in cases(loader.loadTestsFromModule(importlib.import_module(module)))]
    missing = NATIVE - {test.id() for test in tests}
    if missing:
        raise ValueError(f'Native tests disappeared or failed to load: {missing}')
    selected = unittest.TestSuite(test for test in tests if (test.id() in NATIVE) == (args.platform == 'native'))
    result = unittest.TextTestRunner(verbosity=2).run(selected)
    return 0 if result.wasSuccessful() else 1


if __name__ == '__main__':
    sys.exit(main())
