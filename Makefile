CC ?= cc
UNAME_S := $(shell uname -s)

ifeq ($(UNAME_S),Darwin)
  HOMEBREW_PREFIX ?= $(shell if [ -d /opt/homebrew ]; then echo /opt/homebrew; else echo /usr/local; fi)
  PKG_CONFIG ?= $(shell command -v pkg-config 2>/dev/null || echo $(HOMEBREW_PREFIX)/bin/pkg-config)
  export PKG_CONFIG_PATH := $(HOMEBREW_PREFIX)/lib/pkgconfig:$(HOMEBREW_PREFIX)/opt/ffmpeg/lib/pkgconfig:/opt/homebrew/lib/pkgconfig:/usr/local/lib/pkgconfig:$(PKG_CONFIG_PATH)
  SHIM_TARGET := libmedia_shim.dylib
  SHIM_CFLAGS := -O3 -Wall -Wextra -Werror -dynamiclib -fPIC -install_name @rpath/libmedia_shim.dylib
else
  PKG_CONFIG ?= pkg-config
  SHIM_TARGET := libmedia_shim.so
  SHIM_CFLAGS := -O3 -Wall -Wextra -Werror -shared -fPIC
endif

FFMPEG_CFLAGS := $(shell $(PKG_CONFIG) --cflags libavformat libavcodec libavutil libswscale)
FFMPEG_LIBS := $(shell $(PKG_CONFIG) --libs libavformat libavcodec libavutil libswscale)

all: shim

shim: $(SHIM_TARGET)

$(SHIM_TARGET): csrc/media_shim.c
	$(CC) $(SHIM_CFLAGS) $(FFMPEG_CFLAGS) -o $@ $< $(FFMPEG_LIBS)

clean:
	rm -f libmedia_shim.so libmedia_shim.dylib

.PHONY: all shim clean
