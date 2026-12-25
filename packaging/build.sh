#!/usr/bin/env bash
# Builds the Linux launcher into dist/fish-launcher and dist/fish-launcher-linux-x64.tar.gz.
#
# Needs Flutter (stable), clang, cmake, ninja, pkgconf, gtk3, python (with venv) and the mingw-w64 cross compiler.
#   Arch/CachyOS: sudo pacman -S --needed clang cmake ninja pkgconf gtk3 python mingw-w64-gcc
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
packaging/tools.sh
commit="${FISH_COMMIT:-$(git rev-parse --short=7 HEAD 2>/dev/null || echo local)}"
flutter build linux --release --dart-define=FISH_COMMIT="$commit"

# Runs instead when there is no window to open
dart compile exe -DFISH_COMMIT="$commit" -o build/fish-launcher-terminal bin/terminal.dart

stage="$root/dist/fish-launcher"
rm -rf "$stage"
mkdir -p "$stage"
cp -r build/linux/x64/release/bundle/. "$stage/"
cp -r build/tools "$stage/tools"
cp build/fish-launcher-terminal "$stage/"
cp packaging/fish-launcher.desktop packaging/fish-launcher.png LICENSE "$stage/"
tar -C dist -czf dist/fish-launcher-linux-x64.tar.gz fish-launcher
echo "Built dist/fish-launcher-linux-x64.tar.gz ($commit)"
