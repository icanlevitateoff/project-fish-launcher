#!/usr/bin/env bash
# Prints the PKGBUILD for a release: it downloads the release's tarball and checks it.
#   packaging/arch/for_release.sh <tag> <tarball>
set -euo pipefail

tag="$1"
sum="$(sha256sum "$2" | cut -d' ' -f1)"
echo '# Arch Linux / CachyOS package for Project FISH Launcher. Put it in an empty folder, then: makepkg -si'
sed -e '1,/^pkgname=/{/^#/d}' \
  -e "s|^source=.*|source=(\"\$pkgname-\$pkgver.tar.gz::\$url/releases/download/$tag/fish-launcher-linux-x64.tar.gz\")|" \
  -e "s|^sha256sums=.*|sha256sums=('$sum')|" \
  "$(dirname "$0")/PKGBUILD"
