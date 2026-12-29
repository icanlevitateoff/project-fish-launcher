#!/usr/bin/env bash
# Gets everything that ships in the launcher's "tools" folder into build/tools, for the system it runs on:
#   fish-broker.exe, sinum.dll   built from native/ (needs mingw-w64; skipped where make or mingw is missing)
#   fish-legendary               built from tools/downloader (needs Python 3.10 to 3.13)
#   backend/                     LawinServer's release. LAWINSERVER_ZIP can be a local file or another URL.
#   node                         Linux only: runs the backend
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
tools="$root/build/tools"
node_version=26.15.1
mkdir -p "$tools"

if command -v x86_64-w64-mingw32-gcc >/dev/null; then
  make -C "$root/native/broker"
  make -C "$root/native/auth"
  make -C "$root/native/tellurium"   # TEMPORARY sign-in DLL experiment
elif [ ! -f "$tools/fish-broker.exe" ] || [ ! -f "$tools/sinum.dll" ] || [ ! -f "$tools/tellurium.dll" ]; then
  echo "mingw-w64 is missing, and build/tools doesn't have fish-broker.exe, sinum.dll and tellurium.dll" >&2
  exit 1
fi

"$root/tools/downloader/build.sh"

rm -rf "$tools/backend"
mkdir "$tools/backend"
zip="$root/build/lawinserver.zip"
source="${LAWINSERVER_ZIP:-https://github.com/icanlevitateoff/LawinServer/releases/latest/download/lawinserver-windows-x64.zip}"
if [ -f "$source" ]; then cp "$source" "$zip"; else curl -fsSL --retry 3 -o "$zip" "$source"; fi
# Not unzip, which Git Bash on Windows may not have
python="$(command -v python3 || command -v python)"
"$python" -m zipfile -e "$zip" "$tools/backend"

if [ "$(uname -s)" = Linux ]; then
  # The backend runs in Node itself here, so its Windows program isn't needed
  rm "$tools/backend/lawinserver.exe"
  name="node-v$node_version-linux-x64"
  archive="$root/build/$name.tar.xz"
  [ -f "$archive" ] || curl -fsSL --retry 3 -o "$archive" "https://nodejs.org/dist/v$node_version/$name.tar.xz"
  (cd "$root/build" && curl -fsSL --retry 3 "https://nodejs.org/dist/v$node_version/SHASUMS256.txt" | grep " $name.tar.xz\$" | sha256sum --check --quiet)
  tar -xJf "$archive" -C "$root/build" "$name/bin/node" "$name/LICENSE"
  install -m755 "$root/build/$name/bin/node" "$tools/node"
  install -m644 "$root/build/$name/LICENSE" "$tools/node.LICENSE"
fi
cp "$root/native/auth/"LICENSE* "$tools/"
cp "$root/native/tellurium/LICENSE.Tellurium" "$root/native/tellurium/NOTICE.md" "$tools/"   # TEMPORARY
