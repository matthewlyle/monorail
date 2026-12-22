#!/bin/bash
# Checks that the files the Mac and iPhone apps share still compile for iPhone, on their own.
set -euo pipefail
cd "$(dirname "$0")/../mac/Sources"
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
echo "module CEngine { header \"$PWD/CEngine/include/engine.h\" export * }" > "$d/module.modulemap"
xcrun --sdk iphonesimulator swiftc -typecheck -target arm64-apple-ios26.0-simulator -swift-version 6 -default-isolation MainActor \
  -Xcc -fmodule-map-file="$d/module.modulemap" tinytunes/Shared/*.swift
echo "The shared files compile for iPhone."
