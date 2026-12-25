# Builds fish-broker.exe, the helper that runs inside the Proton prefix.
# On Arch/CachyOS: sudo pacman -S mingw-w64-gcc
MINGW_CC ?= x86_64-w64-mingw32-gcc
OUT ?= ../../build/tools/fish-broker.exe

$(OUT): broker.c
	@mkdir -p $(dir $(OUT))
	$(MINGW_CC) -O2 -Wall -Wextra -Wno-cast-function-type -mconsole -static -s -o $@ $< -lws2_32 -lkernel32 -luser32 -ladvapi32
	@echo "Built $@"

clean:
	rm -f $(OUT)

.PHONY: clean
