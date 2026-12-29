# Tellurium (vendored, patched) — TEMPORARY

A copy of plooshi/Tellurium (BSD-3-Clause, see LICENSE.Tellurium), built as
`tellurium.dll` so the launcher can inject it in place of our own `sinum.dll`.
This exists only to compare the two login redirects in actual play, on a
throwaway branch. **Do not merge to main.**

Tellurium targets Visual Studio. To build it with our mingw-w64 cross compiler,
the vendored copy in `src/` has these minimal changes, none of which touch the
redirect logic:

- `Redirection.h`: `#include "url.h"` -> `"URL.h"` (the file is `URL.h`; Linux is
  case-sensitive).
- `Patchfinder.cpp`, `Unreal.h`: `__int64(x)` function-style casts -> `(long long)(x)`
  (GCC rejects a function-style cast on a multi-word type).
- `Hooks.cpp`: `freopen_s(...)` -> `freopen(...)` (MSVC secure-CRT only; this is
  inside the console option, which is off by default).
- `URL.h`: the `__clang__` branch (which uses the runtime `SetHost`) is taken for
  GCC too, and the one direct `SetHost<Backend>()` call in `Unreal.cpp` is switched
  to the runtime `SetHost(Backend)`. This is Tellurium's own non-MSVC code path, so
  the behaviour is unchanged.

Build flags add `-fpermissive` (MSVC allows an implicit function-pointer-to-void*
conversion that GCC warns on) and force-include `<cstdio> <cstring> <algorithm>
<cstdint>` (MSVC pulls these in through its own headers).

Options.h is left at Tellurium's defaults: backend `http://127.0.0.1:3551`, URL set
`Default`, memory-leak fix on, and `bHasPushWidget` off (so it does NOT patch the
game's exit or environment-security checks).
