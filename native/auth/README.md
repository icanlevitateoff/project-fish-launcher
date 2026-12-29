# Auth redirect DLL

A fork of [Sinum](https://github.com/projectnovafn/Sinum) by Project Nova (Windows
part, commit 19fbed9), licensed under its MIT license with the Project Era clause:
see [LICENSE.Sinum](LICENSE.Sinum). The launcher injects it into Fortnite as
`sinum.dll` so requests to Epic's online services go to the launcher's backend
(`http://127.0.0.1:3551`).

It replaces `FCurlHttpRequest::ProcessRequest` in its vtable (and the EOS SDK's
equivalent), like Sinum. Differences:

- The hooked function is found through the `.pdata` unwind table and must be
  referenced from a vtable. Every reference to each of Sinum's strings is tried, so
  a string referenced from another function first doesn't break the hook.
- Failures go to `%TEMP%\FishMP\auth.log` (inside the Proton prefix on Linux)
  instead of a Memcury message box.
- Sinum keeps every game from closing itself. Here only servers get that (`-fishmp=server`),
  because a game that hosts a match closes itself after a few seconds. Players' games are
  left alone, and Sinum's "unsafe environment" patch is left out everywhere.
- Our strings are allocated on our own heap, so FMemory::Realloc isn't needed.
- `SetURL`'s vtable slot is looked up by its code (`src/slots.h`), separately for the
  game and the EOS SDK. It's 10 up to 27.11 but 13 in 30.00's game, where 10 is the
  destructor. If the lookup finds nothing, 10 is used as before.
- Environment overrides: `FISH_AUTH_URL` (backend), `FISH_AUTH_GETURL_INDEX` and
  `FISH_AUTH_SETURL_INDEX` (IHttpRequest vtable slots; setting the second
  one turns the lookup off for both).

Build with the mingw-w64 cross compiler (`pacman -S mingw-w64-gcc`): `make`, which
writes `../../build/tools/sinum.dll`. `packaging/tools.sh` and CI build it too.
