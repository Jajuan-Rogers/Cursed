CC ?= cc
LUAJIT ?= luajit
UNAME_S := $(shell uname -s)
FFMPEG_PKGS := libavformat libavcodec libavutil libswscale

ifeq ($(UNAME_S),Darwin)
  HOMEBREW_PREFIX ?= $(shell if [ -d /opt/homebrew ]; then echo /opt/homebrew; else echo /usr/local; fi)
  PKG_CONFIG ?= $(shell command -v pkg-config 2>/dev/null || echo $(HOMEBREW_PREFIX)/bin/pkg-config)
  export PKG_CONFIG_PATH := $(HOMEBREW_PREFIX)/lib/pkgconfig:$(HOMEBREW_PREFIX)/opt/ffmpeg/lib/pkgconfig:/opt/homebrew/lib/pkgconfig:/usr/local/lib/pkgconfig:$(PKG_CONFIG_PATH)
  SHIM_TARGET := libmedia_shim.dylib
  SHIM_CFLAGS := -O3 -Wall -Wextra -Werror -dynamiclib -fPIC -install_name @rpath/libmedia_shim.dylib
else
  PKG_CONFIG ?= pkg-config
  SHIM_TARGET := libmedia_shim.so
  SHIM_CFLAGS := -O3 -Wall -Wextra -Werror -shared -fPIC -Wl,-soname,libmedia_shim.so
endif

all: shim

shim: $(SHIM_TARGET)

$(SHIM_TARGET): csrc/media_shim.c csrc/media_limits.h
	@command -v "$(PKG_CONFIG)" >/dev/null 2>&1 || { \
		echo "error: pkg-config not found ($(PKG_CONFIG)); install pkg-config and FFmpeg dev libraries" >&2; \
		exit 1; \
	}
	@$(PKG_CONFIG) --exists $(FFMPEG_PKGS) || { \
		echo "error: missing FFmpeg pkg-config packages ($(FFMPEG_PKGS))" >&2; \
		$(PKG_CONFIG) --print-errors $(FFMPEG_PKGS) >&2 || true; \
		exit 1; \
	}
	$(CC) $(SHIM_CFLAGS) $$($(PKG_CONFIG) --cflags $(FFMPEG_PKGS)) -o $@ $< $$($(PKG_CONFIG) --libs $(FFMPEG_PKGS))

# Separate output, so the release shim is never replaced by a sanitizer build.
ASAN_SHIM := libmedia_shim.asan.so
ASAN_TESTS := tests/test_media.lua tests/test_batch4_media.lua tests/test_sec_ffi_media.lua

# Linux only: LuaJIT itself is not instrumented, so the runtime is preloaded.
# nodelete keeps the FFmpeg libraries mapped at exit. Otherwise LeakSanitizer
# reports what their constructors allocated and cannot symbolize real leaks.
# The release shim is a prerequisite because a test runs `make shim` itself.
check-asan: csrc/media_shim.c csrc/media_limits.h $(SHIM_TARGET)
	$(CC) -O1 -g -fno-omit-frame-pointer -Wall -Wextra -Werror \
		-fsanitize=address,undefined -fno-sanitize-recover=all -shared -fPIC -Wl,-z,nodelete \
		$$($(PKG_CONFIG) --cflags $(FFMPEG_PKGS)) -o $(ASAN_SHIM) $< \
		$$($(PKG_CONFIG) --libs $(FFMPEG_PKGS))
	@set -e; for t in $(ASAN_TESTS); do \
		CURSED_MEDIA_SHIM="$(CURDIR)/$(ASAN_SHIM)" \
		LD_PRELOAD="$$($(CC) -print-file-name=libasan.so) $$($(CC) -print-file-name=libubsan.so)" \
		ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=print_stacktrace=1 \
		$(LUAJIT) $$t; \
	done
	rm -f $(ASAN_SHIM)

# Runs the examples in docs/src and writes the guide, docs/index.html. Needs Python 3 and the shim.
docs: $(SHIM_TARGET)
	python3 docs/src/build.py

dump_abi: tools/dump_abi.c csrc/media_limits.h
	$(CC) -O2 -Wall -Wextra -Werror -o $@ $<

check-abi: dump_abi
	@out=$$(mktemp) && ./dump_abi > "$$out" && $(LUAJIT) tools/check_abi.lua "$$out"; \
		st=$$?; rm -f "$$out"; exit $$st

check-version:
	@$(LUAJIT) tools/check_version.lua

# Used by the rockspec. The shim goes next to the modules, where the decoder looks.
install: shim
	@test -n "$(LUADIR)" || { echo "error: LUADIR is not set" >&2; exit 1; }
	mkdir -p "$(LUADIR)"
	cp -R cursed "$(LUADIR)/"
	cp $(SHIM_TARGET) "$(LUADIR)/cursed/"

clean:
	rm -f libmedia_shim.so libmedia_shim.dylib $(ASAN_SHIM) dump_abi

.PHONY: all shim docs check-asan check-abi check-version install clean
