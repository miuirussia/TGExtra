#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

python3 Tools/build_payloads.py
for test in runtime_payload_metadata update_patches check_resources check_api_schema native_tl_profile \
    settings_support_labels extension_packaging rust_patching ipatch_packaging; do
    python3 "Tests/$test.py"
done
python3 Tests/patch_profiles.py portable
python3 Tests/notification_call_profiles.py
if [[ "$(uname -s)" == Linux ]]; then
    bash Tests/menu_entry.sh
fi
