#!/usr/bin/env bash
set -euo pipefail

cd "$SRCROOT/.."
export IPHONEOS_DEPLOYMENT_TARGET
export CARGO_TARGET_DIR="$BUILD_DIR/arcadia-rust"
profile=debug
cargo_profile=()
if [[ "$CONFIGURATION" == Release ]]; then
    profile=release
    cargo_profile=(--release)
fi

archives=()
for arch in $ARCHS; do
    case "$PLATFORM_NAME:$arch" in
        iphoneos:arm64) target=aarch64-apple-ios ;;
        iphonesimulator:arm64) target=aarch64-apple-ios-sim ;;
        iphonesimulator:x86_64) target=x86_64-apple-ios ;;
        *) echo "Unsupported iOS platform architecture: $PLATFORM_NAME:$arch" >&2; exit 1 ;;
    esac
    SDKROOT="$(xcrun --sdk "$PLATFORM_NAME" --show-sdk-path)" cargo build --locked --lib --target "$target" "${cargo_profile[@]}"
    archives+=("$CARGO_TARGET_DIR/$target/$profile/libarcadia_native.a")
done

mkdir -p "$DERIVED_FILE_DIR"
xcrun lipo -create "${archives[@]}" -output "$DERIVED_FILE_DIR/libarcadia_native.a"
