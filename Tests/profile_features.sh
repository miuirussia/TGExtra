#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=$(mktemp -d /private/tmp/tgextra-profile-tests.XXXXXX)
cp -R Sources Tests Patches Tools "$build/"
cd "$build"
python3 Tools/update_telegram_api.py --test-output Sources/tgapi/TL/ApiViews.swift
python3 Tests/native_schema.py
for source in Tests/Fixtures/NativeTL/{TLObject,TLSchemaLoader,TLEngine}.m; do
    clang -O2 -fno-objc-arc -I Tests/Fixtures/NativeTL/include -c "$source" -o "$build/native-$(basename "$source").o"
done
clang -O2 -c Tests/Fixtures/NativeTL/Schema.c -o "$build/native-schema.o"
clang -O2 -Werror -DOriginal=TGEFixtureRawConstructor -c Patches/native-tl-v1/payloads/constructor.c -o "$build/native-constructor-thunk.o"
clang -O2 -Werror -DOriginal=TGEFixtureRawResult -c Patches/native-tl-v1/payloads/result.c -o "$build/native-result-thunk.o"
clang -fno-objc-arc -DTGEXTRA_TESTING -I Tests/Fixtures/NativeTL/include -c Tests/native_engine.m -o "$build/native-engine-tests.o"
for source in Tests/Support/TestSupport.m Sources/tgapi/DefaultsMigration.m Sources/tgapi/Preferences.m Sources/tgapi/FunctionHandler.m Sources/tgapi/RustBridge.m Sources/tgapi/GhostExceptions.m Sources/tgapiC/Gzip.m Sources/tgapiC/HostTLSchema.m Sources/tgapiC/NativeTL.m Sources/tgapiC/HistoryAccount.m Sources/tgapiC/MessageCleanup.m Sources/tgapiC/ProfileNavigation.m Sources/tgapi/ForwardCopy.m Sources/tgapi/FilteredMessageLayoutABI.m Tests/forward_copy.m; do
    clang -O2 -fobjc-arc -Wno-deprecated-declarations -DTGEXTRA_TESTING -ISources/tgapiC/include -c "$source" -o "$build/$(basename "$source").o"
done
swiftc -D TGEXTRA_TESTING -Onone -whole-module-optimization -I Sources/tgapiC/include -I Tests/Support -module-cache-path "$build/cache" \
    Sources/tgapi/TL/*.swift Sources/tgapi/*.swift Sources/tgapi/UI/*.swift Tests/profile_features.swift \
    "$build"/*.o -lz -lsqlite3 -Xlinker -export_dynamic -o "$build/ProfileFeaturesTests"
TGEXTRA_TL_SCHEMA="$build/Tests/Fixtures/TelegramApiSchema.zlib" \
TGEXTRA_TEST_FEATURE_DIR="$build" TGEXTRA_TEST_PROFILE_PATH="$build/profiles.plist" "$build/ProfileFeaturesTests"
clang -fobjc-arc -Werror Sources/tgapi/ContentSettings.m Sources/tgapiC/HistoryAccount.m Tests/content_settings_service.m \
    -framework Foundation -o "$build/ContentSettingsServiceTests"
"$build/ContentSettingsServiceTests"
python3 Tests/incoming_deletions.py --objects-dir "$build"
xcrun --sdk iphoneos clang -arch arm64 -miphoneos-version-min=14 -fobjc-arc -Werror -fsyntax-only Sources/tgapi/ContentSettings.m
echo "Feature test artifacts: $build"
