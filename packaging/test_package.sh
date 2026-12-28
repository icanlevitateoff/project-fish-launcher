#!/usr/bin/env bash
# Installs a package made by packaging/package.sh with the system's package manager and checks that the launcher and the
# programs that come with it start. Needs root; meant for a throwaway container or CI machine.
#
#   packaging/test_package.sh dist/fish-launcher-linux-x64.{deb,rpm,AppImage}
set -euo pipefail
# With pipefail, a reader that stops early (head, grep -q or -m1) can fail the program that is still writing. So the
# pipes below read everything.

package="$(realpath "$1")"

install_packages() {
  if command -v apt-get >/dev/null; then
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq
    apt-get install -yqq "$@" >/dev/null
  else
    dnf install -yq "$@" >/dev/null
  fi
}

echo "==> Installing $(basename "$package") on $(. /etc/os-release && echo "$PRETTY_NAME")"
case "$package" in
  *.deb)
    install_packages "$package" xvfb xauth
    launcher=fish-launcher bundle=/opt/fish-launcher ;;
  *.rpm)
    install_packages "$package" xorg-x11-server-Xvfb xorg-x11-xauth
    launcher=fish-launcher bundle=/opt/fish-launcher ;;
  *.AppImage)
    # What a desktop has anyway
    if command -v apt-get >/dev/null; then
      install_packages libgtk-3-0t64 libegl1 libgles2 python3 ca-certificates xvfb xauth
    else
      install_packages gtk3 libglvnd-egl libglvnd-gles mesa-libEGL mesa-dri-drivers python3 which xorg-x11-server-Xvfb xorg-x11-xauth
    fi
    # Containers have no FUSE
    export APPIMAGE_EXTRACT_AND_RUN=1
    extracted="$(mktemp -d)"
    (cd "$extracted" && "$package" --appimage-extract >/dev/null)
    launcher="$package" bundle="$extracted/squashfs-root/opt/fish-launcher" ;;
  *) echo "Unknown package $package" >&2; exit 1 ;;
esac

echo "==> Launcher"
XDG_DATA_HOME="$(mktemp -d)" timeout 60 xvfb-run -a "$launcher" --list | tee /dev/stderr | grep "No versions added yet" >/dev/null

# There is no version to host, but only the launcher without a window gets as far as saying that
echo "==> Launcher without a display"
(env -u DISPLAY -u WAYLAND_DISPLAY XDG_DATA_HOME="$(mktemp -d)" "$launcher" --host 0.0 2>&1 || true) |
  tee /dev/stderr | grep "There is no version" >/dev/null
(XDG_DATA_HOME="$(mktemp -d)" timeout 60 xvfb-run -a "$launcher" --test 0.0 2>&1 || true) |
  tee /dev/stderr | grep "There is no version" >/dev/null

echo "==> umu-run"
"$bundle/tools/umu-run" --help | sed -n 1p

echo "==> Backend"
if [[ "$package" == *.AppImage ]]; then export LD_LIBRARY_PATH="$bundle/tools"; fi # Like the launcher does
"$bundle/tools/node" --version
unset LD_LIBRARY_PATH
test -f "$bundle/tools/backend/index.js"

echo "==> Legendary downloader"
"$bundle/tools/fish-legendary" --help | sed -n 1p

echo "==> Download tools"
if [[ "$package" == *.AppImage ]]; then
  PATH="$bundle/tools:$PATH"
  unrar | grep UNRAR
fi
7z | grep 7-Zip

# Ubuntu 24.04 and later only let the Steam Linux Runtime work if the package turned on bubblewrap's AppArmor profile
if [[ "$package" == *.deb ]] && [ "$(cat /proc/sys/kernel/apparmor_restrict_unprivileged_userns 2>/dev/null)" = 1 ] &&
    systemctl is-active -q apparmor 2>/dev/null; then
  echo "==> bubblewrap"
  runuser -u nobody -- bwrap --ro-bind / / --unshare-user --unshare-pid true
fi
echo "==> OK"
