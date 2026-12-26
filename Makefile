CC ?= cc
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

$(SHIM_TARGET): csrc/media_shim.c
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

clean:
	rm -f libmedia_shim.so libmedia_shim.dylib

.PHONY: all shim clean
