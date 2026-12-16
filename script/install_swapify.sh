#!/usr/bin/env bash
# Created by Peter C. Allport on 12/15/26.
set -euo pipefail
cd "$(dirname "$0")/.."
prefix="$PWD/build/swapify-0.5.0"
mkdir -p build
source_dir="$(mktemp -d "$PWD/build/swapify-source.XXXXXXXX")"
git clone --quiet --depth 1 --branch v0.5.0 https://github.com/tornikegomareli/swapify.git "$source_dir"
cd "$source_dir"
test "$(git rev-parse HEAD)" = 9f6a671a380a396f4a7bc8f30c19c86608f2bda6
# Keep a background launch from interrupting the current desktop session.
launcher=Sources/SwapifyCore/App/LaunchPlatform.swift
sed -i '' 's|"/usr/bin/open", "-n",|"/usr/bin/open", "-g", "-n",|' "$launcher"
grep -q '"/usr/bin/open", "-g", "-n"' "$launcher"
make install PREFIX="$prefix" SWIFT_FLAGS=--disable-automatic-resolution
cd "$prefix"
rm -rf -- "$source_dir"
