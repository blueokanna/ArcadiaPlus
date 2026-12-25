#!/usr/bin/env bash
set -euo pipefail
umask 077

missing=()
for name in IOS_DISTRIBUTION_CERTIFICATE_BASE64 IOS_DISTRIBUTION_CERTIFICATE_PASSWORD IOS_AD_HOC_PROFILE_BASE64; do
  if [[ -z "${!name:-}" ]]; then
    missing+=("$name")
  fi
done

if [[ $# -eq 1 && "$1" == --signing-mode ]]; then
  if [[ -z "${missing[0]:-}" ]]; then
    echo signed
  else
    printf 'Missing iOS signing secret: %s\n' "${missing[@]}" >&2
    if [[ "${REQUIRE_SIGNED_IOS:-false}" == true ]]; then
      exit 1
    fi
    echo compile-only
  fi
  exit 0
fi

verify_device_architecture() {
  local app="$1" executable
  executable="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app/Info.plist")"
  if [[ -z "$executable" || "$executable" == */* || ! -s "$app/$executable" ]] ||
    [[ "$(lipo -archs "$app/$executable")" != arm64 ]]; then
    echo 'Expected an arm64 iOS device executable' >&2
    return 1
  fi
}

if [[ $# -eq 1 && "$1" == --unsigned ]]; then
  : "${RELEASE_VERSION:?}" "${RELEASE_BUILD_NUMBER:?}"
  flutter build ios --release --no-codesign --no-pub --build-name "$RELEASE_VERSION" \
    --build-number "$RELEASE_BUILD_NUMBER"
  app='build/ios/iphoneos/Runner.app'
  python3 scripts/ios_release_signing.py verify-build "$app" "$RELEASE_VERSION" "$RELEASE_BUILD_NUMBER"
  verify_device_architecture "$app"
  exit 0
fi

if [[ $# -ne 0 ]]; then
  echo 'Usage: build_ios_release.sh [--signing-mode | --unsigned]' >&2
  exit 2
fi
if [[ -n "${missing[0]:-}" ]]; then
  printf 'Missing required iOS release secret: %s\n' "${missing[@]}" >&2
  exit 1
fi

: "${RUNNER_TEMP:?}" "${RELEASE_TAG:?}" "${RELEASE_VERSION:?}" "${RELEASE_BUILD_NUMBER:?}"
signing_config='ios/Flutter/ReleaseSigning.xcconfig'
if [[ -e "$signing_config" ]]; then
  echo "Refusing to replace $signing_config" >&2
  exit 1
fi

work="$(mktemp -d "$RUNNER_TEMP/arcadia-ios.XXXXXX")"
keychain="$work/signing.keychain-db"
profile_path=''
previous_keychains=()
while IFS= read -r key; do
  previous_keychains+=("$key")
done < <(security list-keychains -d user | sed -nE 's/^[[:space:]]*"(.*)"$/\1/p')

cleanup() {
  rm -f "$signing_config"
  if [[ -n "$profile_path" ]]; then rm -f "$profile_path"; fi
  if [[ -e "$keychain" ]]; then
    security list-keychains -d user -s "${previous_keychains[@]}" || true
    security delete-keychain "$keychain" || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

printf '%s' "$IOS_DISTRIBUTION_CERTIFICATE_BASE64" | base64 -D > "$work/certificate.p12"
printf '%s' "$IOS_AD_HOC_PROFILE_BASE64" | base64 -D > "$work/profile.mobileprovision"
unset IOS_DISTRIBUTION_CERTIFICATE_BASE64 IOS_AD_HOC_PROFILE_BASE64

password="$(openssl rand -hex 24)"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 7200 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/certificate.p12" -k "$keychain" \
  -P "$IOS_DISTRIBUTION_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
unset IOS_DISTRIBUTION_CERTIFICATE_PASSWORD
rm "$work/certificate.p12"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "${previous_keychains[@]}"
security find-identity -v -p codesigning "$keychain" > "$work/identities.txt"
security cms -D -i "$work/profile.mobileprovision" > "$work/profile.plist"

profile_id="$(python3 scripts/ios_release_signing.py prepare "$work" "$signing_config")"
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profiles"
destination="$profiles/$profile_id.mobileprovision"
if [[ -e "$destination" ]]; then
  cmp "$work/profile.mobileprovision" "$destination"
else
  profile_path="$destination"
  install -m 600 "$work/profile.mobileprovision" "$profile_path"
fi

flutter build ipa --release --no-pub --build-name "$RELEASE_VERSION" \
  --build-number "$RELEASE_BUILD_NUMBER" --export-options-plist "$work/ExportOptions.plist"

shopt -s nullglob
packages=(build/ios/ipa/*.ipa)
if [[ ${#packages[@]} -ne 1 || ! -s "${packages[0]:-}" ]]; then
  echo 'Flutter did not export exactly one non-empty IPA' >&2
  exit 1
fi
ditto -x -k "${packages[0]}" "$work/export"
apps=("$work/export/Payload/"*.app)
if [[ ${#apps[@]} -ne 1 ]]; then
  echo 'IPA must contain exactly one top-level application' >&2
  exit 1
fi
codesign --verify --deep --strict "${apps[0]}"
verify_device_architecture "${apps[0]}"
codesign -d --extract-certificates="$work/signer" "${apps[0]}"
codesign -d --entitlements - "${apps[0]}" > "$work/entitlements.plist"
security cms -D -i "${apps[0]}/embedded.mobileprovision" > "$work/embedded.plist"
python3 scripts/ios_release_signing.py verify "$work" "${apps[0]}" "$RELEASE_VERSION" "$RELEASE_BUILD_NUMBER"
mkdir -p dist
install -m 644 "${packages[0]}" "dist/ArcadiaPlus-$RELEASE_TAG-ios-arm64-ad-hoc.ipa"
