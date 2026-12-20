#!/bin/sh
# Build Core/ScalkCore.xcframework for iOS (aarch64-apple-ios) and
# iOS Simulator (aarch64-apple-ios-sim) from pure-Rust Core/scalk-core.
# Pure POSIX sh — zero Python dependencies.
# Copyright (c) 2026 TJ Theesfeld <william@theesfeld.net>

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
CRATE_DIR="$REPO_ROOT/Core/scalk-core"
INCLUDE_DIR="$CRATE_DIR/include"
OUT_XCFRAMEWORK="$REPO_ROOT/Core/ScalkCore.xcframework"
TARGET_DIR="$CRATE_DIR/target"

IOS_TARGET="aarch64-apple-ios"
SIM_TARGET="aarch64-apple-ios-sim"

if ! command -v cargo >/dev/null 2>&1; then
    printf 'error: cargo not found in PATH\n' >&2
    exit 1
fi

if ! command -v rustup >/dev/null 2>&1; then
    printf 'error: rustup not found in PATH\n' >&2
    exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
    printf 'error: xcodebuild not found (must run on macOS with Xcode installed)\n' >&2
    exit 1
fi

printf '==> Ensuring Rust targets (%s, %s)...\n' "$IOS_TARGET" "$SIM_TARGET"
rustup target add "$IOS_TARGET" "$SIM_TARGET"

printf '==> Setting iOS minimum deployment target (26.0) and stripping debuginfo...\n'
export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-26.0}"
export RUSTFLAGS="${RUSTFLAGS:+$RUSTFLAGS }-C debuginfo=0"

printf '==> Building %s (release)...\n' "$IOS_TARGET"
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --release --target "$IOS_TARGET"

printf '==> Building %s (release)...\n' "$SIM_TARGET"
cargo build --manifest-path "$CRATE_DIR/Cargo.toml" --release --target "$SIM_TARGET"

IOS_LIB="$TARGET_DIR/$IOS_TARGET/release/libscalk_core.a"
SIM_LIB="$TARGET_DIR/$SIM_TARGET/release/libscalk_core.a"

if [ ! -f "$IOS_LIB" ]; then
    printf 'error: missing iOS staticlib at %s\n' "$IOS_LIB" >&2
    exit 1
fi

if [ ! -f "$SIM_LIB" ]; then
    printf 'error: missing iOS Simulator staticlib at %s\n' "$SIM_LIB" >&2
    exit 1
fi

if [ ! -f "$INCLUDE_DIR/scalk_core.h" ] || [ ! -f "$INCLUDE_DIR/module.modulemap" ]; then
    printf 'error: missing C headers or module.modulemap in %s\n' "$INCLUDE_DIR" >&2
    exit 1
fi

printf '==> Stripping debug and local symbols from static libraries...\n'
strip -S -x "$IOS_LIB"
strip -S -x "$SIM_LIB"

printf '==> Packaging %s...\n' "$OUT_XCFRAMEWORK"
rm -rf "$OUT_XCFRAMEWORK"

xcodebuild -create-xcframework \
    -library "$IOS_LIB" -headers "$INCLUDE_DIR" \
    -library "$SIM_LIB" -headers "$INCLUDE_DIR" \
    -output "$OUT_XCFRAMEWORK"

printf '==> Successfully built %s\n' "$OUT_XCFRAMEWORK"
