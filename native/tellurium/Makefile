# TEMPORARY, do not merge. Builds plooshi/Tellurium as tellurium.dll with mingw-w64,
# so the launcher can inject it instead of our own sinum.dll and we can compare which
# login redirect reaches sign-in and a loaded server map on each game version.
#   Arch/CachyOS: sudo pacman -S --needed mingw-w64-gcc
# See NOTICE.md for the few source changes made to build the Visual Studio project here.
MINGW_CXX ?= x86_64-w64-mingw32-g++
CXXFLAGS ?= -O2 -std=c++20 -municode -fpermissive -include cstdio -include cstring -include algorithm -include cstdint -Isrc
LDFLAGS ?= -shared -static -s -Wl,--subsystem,windows
OUT ?= ../../build/tools/tellurium.dll

SOURCES := src/dllmain.cpp src/Hooks.cpp src/Patchfinder.cpp src/Redirection.cpp src/Unreal.cpp src/pch.cpp
HEADERS := $(wildcard src/*.h)

$(OUT): $(SOURCES) $(HEADERS)
	@mkdir -p $(dir $(OUT))
	$(MINGW_CXX) $(CXXFLAGS) -o $@ $(SOURCES) $(LDFLAGS)

clean:
	rm -f $(OUT)

.PHONY: clean
