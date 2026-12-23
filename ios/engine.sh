#!/bin/bash
# Builds the Rust engine for whatever Xcode is building for. Xcode runs this before compiling.
set -euo pipefail
cd "$(dirname "$0")/../engine"
case "${PLATFORM_NAME:-iphoneos}" in
  iphonesimulator) target=aarch64-apple-ios-sim ;;
  *) target=aarch64-apple-ios ;;
esac
# RUSTFLAGS leaves this Mac's folders out of the app.
# A clean environment: Xcode's own settings would make cargo build its helpers for the phone. rustup's cargo reads rust-toolchain.toml.
env -i HOME="$HOME" PATH="$HOME/.cargo/bin:/usr/bin:/bin" IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-27.0}" \
  RUSTFLAGS="--remap-path-prefix=$HOME=~" cargo build --release --quiet --lib --target "$target"
