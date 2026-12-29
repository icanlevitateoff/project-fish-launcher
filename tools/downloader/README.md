# fish-legendary

Downloads a game build from an Epic manifest with [Legendary](https://github.com/legendary-gl/legendary)'s
download manager. Stock Legendary can only install games owned by a signed-in Epic account; this uses the same
downloader directly, so no account is needed. It only works while the build's chunks are still on Epic's servers.

The launcher runs it as a separate program and reads its progress from stdout (one JSON object per line):

```
fish-legendary --manifest <file or url> --base-url <chunk url> [--base-url <mirror>] --output <directory>
```

- `{"type": "progress", "progress": 41.5, "speed": 73400320, "eta": 610}` (percent, bytes/s, seconds)
- `{"type": "done"}` or `{"type": "error", "message": "..."}`
- `--without-hq` leaves out the high quality textures and DirectX 12 shaders, about half of a newer build.
- `--check` only checks that every chunk still exists, without downloading.
- Closing stdin or killing it stops the download with all of its processes. Running it again with the same folder
  resumes it.
- When a server stops answering, it gives up after about a minute. Legendary itself would retry forever.

Build it with `./build.sh` (Linux, or Git Bash on Windows). PyInstaller can't cross-compile, so the Windows exe has
to be built on Windows; CI does both.

Legendary is GPL-3.0-or-later, and so is this program.
