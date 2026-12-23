#!/usr/bin/env bash
# Builds fish-legendary for the current system into build/tools. Needs Python 3.10 to 3.13.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
work="$here/build"
python="${PYTHON:-python3}"
command -v "$python" >/dev/null || python=python

"$python" -m venv "$work/venv"
bin="$work/venv/bin"
[ -d "$bin" ] || bin="$work/venv/Scripts"

"$bin/python" -m pip install --quiet --disable-pip-version-check -r "$here/requirements.txt"
"$bin/python" -m PyInstaller --noconfirm --clean --log-level WARN --onefile --console --name fish-legendary \
  --distpath "$here/../../build/tools" --workpath "$work/pyinstaller" --specpath "$work" \
  "$here/fish_legendary.py"
