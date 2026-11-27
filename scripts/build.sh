#!/bin/bash
set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output_directory="$project_root/build"
scratch_directory="$(mktemp -d "${TMPDIR:-/tmp}/file-associations.XXXXXX")"
trap 'rm -rf "$scratch_directory"' EXIT

manager_source="$project_root/Sources/Manager"
extension_source="$project_root/Sources/FinderMenu"
app="$scratch_directory/文件关联助手.app"
extension="$app/Contents/PlugIns/FinderMenu.appex"
manager_binary="$app/Contents/MacOS/FileAssociationManager"
extension_binary="$extension/Contents/MacOS/FinderMenu"
sdk="$(xcrun --sdk macosx --show-sdk-path)"

mkdir -p "$app/Contents/MacOS" "$extension/Contents/MacOS" "$output_directory"
cp "$manager_source/Info.plist" "$app/Contents/Info.plist"
cp "$extension_source/Info.plist" "$extension/Contents/Info.plist"
ditto "$manager_source/Resources" "$app/Contents/Resources"
ditto "$extension_source/Resources" "$extension/Contents/Resources"

for architecture in arm64 x86_64; do
    target="$architecture-apple-macosx13.0"
    cache="$scratch_directory/modules-$architecture"
    xcrun swiftc -sdk "$sdk" -target "$target" -module-cache-path "$cache" \
        -parse-as-library -enable-bare-slash-regex "$manager_source/Main.swift" \
        -o "$scratch_directory/manager-$architecture"
    xcrun swiftc -sdk "$sdk" -target "$target" -module-cache-path "$cache" \
        -parse-as-library -enable-bare-slash-regex -application-extension \
        -Xlinker -e -Xlinker _NSExtensionMain "$extension_source/FinderMenu.swift" \
        -o "$scratch_directory/extension-$architecture"
done

xcrun lipo -create "$scratch_directory/manager-arm64" "$scratch_directory/manager-x86_64" \
    -output "$manager_binary"
xcrun lipo -create "$scratch_directory/extension-arm64" "$scratch_directory/extension-x86_64" \
    -output "$extension_binary"
chmod 755 "$manager_binary" "$extension_binary"

codesign --force --sign - --entitlements "$extension_source/FinderMenu.entitlements" "$extension"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"

archive="$scratch_directory/FileAssociations-macOS.zip"
ditto -c -k --keepParent "$app" "$archive"
mv -f "$archive" "$output_directory/FileAssociations-macOS.zip"
printf '%s\n' "$output_directory/FileAssociations-macOS.zip"
