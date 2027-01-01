#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
version=v1.3.0
digest=3cfddbc1e55a79e0732b7b857541240a059959487ccdc5dcf5a431825b92dffc
destination=vendor/MoltenVK.xcframework
if [[ -f "$destination/.arcadia-version" ]] && [[ "$(cat "$destination/.arcadia-version")" == "$digest" ]]; then
    exit 0
fi
mkdir -p vendor
staging="$(mktemp -d vendor/.moltenvk.XXXXXXXX)"
trap 'rm -r "$staging"' EXIT
archive="$staging/MoltenVK-all.tar"
curl --fail --silent --show-error --location --proto '=https' --retry 2 \
    --output "$archive" "https://github.com/KhronosGroup/MoltenVK/releases/download/$version/MoltenVK-all.tar"
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
tar -xf "$archive" -C "$staging" MoltenVK/MoltenVK/static/MoltenVK.xcframework MoltenVK/LICENSE
framework="$staging/MoltenVK/MoltenVK/static/MoltenVK.xcframework"
cp "$staging/MoltenVK/LICENSE" "$framework/LICENSE"
printf '%s\n' "$digest" > "$framework/.arcadia-version"
if [[ -e "$destination" ]]; then
    mv "$destination" "$staging/previous.xcframework"
fi
if ! mv "$framework" "$destination"; then
    if [[ -d "$staging/previous.xcframework" ]]; then
        mv "$staging/previous.xcframework" "$destination"
    fi
    exit 1
fi
