# Project FISH Launcher

Play and host Fortnite private servers on Linux and Windows. On Linux the game runs through GE-Proton in the Steam Linux
Runtime.

- **Play**: your versions as cards. Pick one, set your launch options and launch it, on your own server or someone else's.
- **Download**: old versions. Each has a menu with the places it can come from, such as an archive or Epic's own servers, and high quality textures can be left out where they are separate. The project's own archive comes first; the launcher reads what's in it from the server.
- **Host**: a game server, using [Project FISH MP](https://github.com/icanlevitateoff/Project-FISH-mp).
- **Backend**: accounts and matchmaking, using [LawinServer](https://github.com/icanlevitateoff/LawinServer).

`fish-launcher --help` lists the command line options.

### Versions that aren't supported

- **21.20 to 22.20** are protected by Byfron's Hyperion, an anti-tamper that encrypts the game and closes it
  under Wine.
- **Everything above 30.00** checks that Epic's own launcher started it, with EasyAntiCheat. 32.11, for example, only says
  "Please launch the game through Epic Games Launcher".

Both keep our game server from working. The launcher marks these versions and says why. We don't ship or support
patched executables.

This project's absolute maximum scope for official support is v30.00, the start of Chapter 5, Season 3. This is because
of extra measures introduced in newer versions that affect our ability to work on this project without tampering with
EasyAntiCheat, which is a boundary like Hyperion that we will never cross. We won't explicitly block launches but we
also will not accept patches to our project, nor will we allow discussion of those patches in any of our communication
channels.

### Hosting without a screen

On Linux, `fish-launcher --host VERSION` also works on a machine without a display, such as a server you reach over SSH.
It then runs in the terminal until you press Ctrl+C. Without a display or a graphics card the game always gets
`-nullrhi`, so it doesn't need DirectX. Add your versions with `fish-launcher --add FOLDER`. The settings are in
`~/.local/share/project-fish-launcher/settings.json`, the same as in the window.

### Testing the game server

`fish-launcher --test VERSION` starts a server that plays a match with bots only, without a window or a player, and
checks how that goes. With `--player` at the end, your game joins a normal server instead and plays the first minutes of
a match by itself, which needs a display.

Both also take several versions, `all`, or `all-supported`, and test them one after the other. At the end there's a table
with what failed and what changed since each version's last run. The exit code is 0 only if everything passed. They use
the same game server DLL as the launcher, so set "Game server DLL" in the settings to test one you built. The launcher
has to be closed meanwhile.

### Letting friends join

Players from outside your home need the server's port, UDP 7777. Turn on "Open the port automatically" on the Host page,
and the launcher asks your router to open it while the server runs, with UPnP, NAT-PMP or PCP. In a terminal, set
`"open_port": true` in `settings.json`. If your router knows none of the three, forward the port yourself. Your computer's
own firewall also has to allow it, for example with `sudo ufw allow 7777/udp`.

If the computer has several addresses, "Address" on the Host page (`"host_address"` in `settings.json`) makes the server
listen on only one of them.

### Your own car radio

Put songs into folders in the launcher's `radio` folder (Backend, "Open radio folder"). Every folder becomes a station in
the game's cars. This needs `ffmpeg`. The launcher doesn't come with any music, and the backend only plays yours to the
computer it's on.

## Install it

Everything is on the [releases page](https://github.com/icanlevitateoff/project-fish-launcher/releases).

- **Arch, CachyOS**: put the `PKGBUILD` in an empty folder and run `makepkg -si` there. `umu-launcher` is in the
  `multilib` repository.
- **Debian, Ubuntu, Fedora**: the deb or rpm.
- **Other Linux systems**: the AppImage.
- **Windows**: unpack the zip and start `fish-launcher.exe`.

## Build it

`packaging/build.sh` builds the Linux version and says what it needs. `packaging/package.sh` makes the deb, rpm and
AppImage from it, and `packaging/arch/PKGBUILD` the Arch package. GitHub Actions builds the Windows version.

While working on the interface, run `packaging/tools.sh` once and then
`FISH_TOOLS="$PWD/build/tools" flutter run -d linux`.

## Where things are

- `lib/core`: finding, launching and downloading games, the backend and the settings. `lib/ui`: the interface.
- `bin/terminal.dart`: the launcher without its window or Flutter, which `fish-launcher` turns into when there is no display.
- `native/broker`: the small Windows program that starts games, relays their output and loads DLLs, on both systems.
- `native/auth`: the DLL that signs the game in to the backend (a fork of Sinum).
- `tools/downloader`: downloads from Epic's servers, using Legendary.

## License

Copyright (C) 2026 IcanLevitate and the FishMP Contributors. GPL-3.0-or-later, see [LICENSE](LICENSE). `native/auth` is a fork of Sinum and keeps
[its own license](native/auth/LICENSE.Sinum); the fonts are under the Open Font License ([Chakra Petch](fonts/OFL.txt), [FISH Dings](fonts/OFL-FishDings.txt)).

Not made or endorsed by Epic Games. Fortnite and its pictures belong to Epic Games.
