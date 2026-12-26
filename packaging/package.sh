#!/usr/bin/env bash
# Packs the launcher that packaging/build.sh built (dist/fish-launcher) as a deb, an rpm and an AppImage in dist/.
#
#   packaging/package.sh [deb] [rpm] [appimage]    (all of them by default)
#
# Run it on Ubuntu 24.04, like CI does: the AppImage gets its 7-Zip, unrar and libatomic from the system.
#   sudo apt install rpm desktop-file-utils 7zip unrar curl
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
dist="$root/dist"
bundle="$dist/fish-launcher"
packaging="$root/packaging"
work="$dist/packaging"
name=fish-launcher
version="$(grep '^version:' "$root/pubspec.yaml" | sed -E 's/version: *"?([^"]*)"?/\1/')"
# dpkg and rpm sort 1.0.0~a2 before 1.0.0
package_version="${version/-/\~}"

# umu-launcher isn't in Debian's, Ubuntu's or Fedora's repositories, so its portable build ships with the launcher
umu_version=1.4.4
umu_sha256=eb590691841f7fad3fc3ad8fd5db4ccb87849fe7948e62b28ece7a4ee48cc851
appimagetool_version=1.9.0
appimagetool_sha256=46fdd785094c7f6e545b61afcfb0f3d98d8eab243f644b4b17698c01d06083d1
runtime_version=20251108
runtime_sha256=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d

[ -x "$bundle/fish-launcher" ] || { echo "Run packaging/build.sh first" >&2; exit 1; }
[ $# -gt 0 ] || set -- deb rpm appimage

# download <url> <sha256> <file>
download() {
  mkdir -p "$(dirname "$3")"
  [ -f "$3" ] || curl -fsSL --retry 3 -o "$3" "$1"
  echo "$2  $3" | sha256sum --check --quiet
}

# Installs the launcher, its desktop entry and umu-run under $1
make_tree() {
  local tree="$1"
  rm -rf "$tree"
  mkdir -p "$tree/opt/$name" "$tree/usr/bin"
  cp -r "$bundle/." "$tree/opt/$name/"
  rm "$tree/opt/$name/fish-launcher.desktop" "$tree/opt/$name/fish-launcher.png"
  ln -s "/opt/$name/fish-launcher" "$tree/usr/bin/fish-launcher"
  install -Dm644 "$packaging/fish-launcher.desktop" "$tree/usr/share/applications/fish-launcher.desktop"
  install -Dm644 "$packaging/fish-launcher.png" "$tree/usr/share/icons/hicolor/256x256/apps/fish-launcher.png"

  local umu="$dist/downloads/umu-launcher-$umu_version-zipapp.tar"
  download "https://github.com/Open-Wine-Components/umu-launcher/releases/download/$umu_version/umu-launcher-$umu_version-zipapp.tar" \
    "$umu_sha256" "$umu"
  tar -xOf "$umu" umu/umu-run > "$tree/opt/$name/tools/umu-run"
  chmod 755 "$tree/opt/$name/tools/umu-run"
  sed "s/@UMU_VERSION@/$umu_version/g" "$packaging/THIRD_PARTY" > "$tree/opt/$name/tools/THIRD_PARTY"
  chmod -R u=rwX,go=rX "$tree"
}

build_deb() {
  local tree="$work/deb"
  make_tree "$tree"
  mkdir "$tree/DEBIAN"
  sed -e "s/@VERSION@/$package_version/" -e "s/@SIZE@/$(du -sk --exclude=DEBIAN "$tree" | cut -f1)/" \
    "$packaging/deb/control" > "$tree/DEBIAN/control"
  install -m755 "$packaging/deb/postinst" "$packaging/deb/postrm" "$tree/DEBIAN/"
  dpkg-deb --root-owner-group -Zxz --build "$tree" "$dist/$name-linux-x64.deb"
}

build_rpm() {
  local tree="$work/rpm"
  make_tree "$tree"
  rpmbuild -bb --quiet --target x86_64 \
    --define "_topdir $work/rpmbuild" --define "launcher_version $package_version" --define "launcher_tree $tree" \
    "$packaging/rpm/fish-launcher.spec"
  mv "$work/rpmbuild/RPMS/x86_64/"*.rpm "$dist/$name-linux-x64.rpm"
}

build_appimage() {
  local tree="$work/AppDir"
  make_tree "$tree"
  rm -r "$tree/usr/bin"
  ln -s "opt/$name/fish-launcher" "$tree/AppRun"
  ln -s usr/share/applications/fish-launcher.desktop "$tree/fish-launcher.desktop"
  ln -s usr/share/icons/hicolor/256x256/apps/fish-launcher.png "$tree/fish-launcher.png"
  ln -s fish-launcher.png "$tree/.DirIcon"

  # An AppImage can't depend on packages, so the tools that unpack downloads and one library come along. The rest is from the system.
  local tools="$tree/opt/$name/tools" program
  install -m755 "$(readlink -f "$(command -v unrar)")" "$tools/unrar"
  install -m755 /usr/lib/7zip/7z "$tools/7z"
  install -m644 /usr/lib/7zip/7z.so "$tools/7z.so"
  # Node.js needs it, and not every system has it
  install -m644 /usr/lib/x86_64-linux-gnu/libatomic.so.1 "$tools/libatomic.so.1"
  for program in 7zip unrar libatomic1; do
    install -m644 "/usr/share/doc/$program/copyright" "$tools/$program.copyright"
  done

  local tool="$dist/downloads/appimagetool-$appimagetool_version.AppImage" runtime="$dist/downloads/appimage-runtime-$runtime_version"
  download "https://github.com/AppImage/appimagetool/releases/download/$appimagetool_version/appimagetool-x86_64.AppImage" \
    "$appimagetool_sha256" "$tool"
  download "https://github.com/AppImage/type2-runtime/releases/download/$runtime_version/runtime-x86_64" \
    "$runtime_sha256" "$runtime"
  chmod 755 "$tool"
  ARCH=x86_64 VERSION="$version" "$tool" --appimage-extract-and-run --no-appstream --runtime-file "$runtime" \
    "$tree" "$dist/$name-linux-x64.AppImage"
}

for format in "$@"; do
  case "$format" in
    deb|rpm|appimage) echo "==> Packing the $format"; "build_$format" ;;
    *) echo "Unknown format $format" >&2; exit 1 ;;
  esac
done
rm -rf "$work"
ls -lh "$dist/$name-linux-x64."*
