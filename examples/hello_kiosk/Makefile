# KIOSK-specific native helpers.
# LovyanGFX/NIF is owned by the lovyangfx_elixir dependency.

.DEFAULT_GOAL := all

MIX_APP_PATH ?= .
ifeq ($(strip $(MIX_APP_PATH)),)
$(error MIX_APP_PATH must not be empty)
endif
PRIV_DIR         = $(MIX_APP_PATH)/priv
DEVMEM_SRC       = src/devmem.c
DEVMEM_BIN       = $(PRIV_DIR)/bin/devmem
LDMOD_SRC        = src/ldmod.c
LDMOD_BIN        = $(PRIV_DIR)/bin/ldmod
INPUT_SWITCHES_SRC = src/input_switches.c
INPUT_SWITCHES_BIN = $(PRIV_DIR)/bin/input_switches
CAMERA_VIEWER_SRC = src/camera_viewer.c
CAMERA_VIEWER_BIN = $(PRIV_DIR)/bin/camera_viewer
ENV4READ_SRC = src/env4read.c
ENV4READ_BIN = $(PRIV_DIR)/bin/env4read
PSWATCH_SRC = src/pswatch.c
PSWATCH_BIN = $(PRIV_DIR)/bin/pswatch
KBDOFF_SRC = src/kbdoff.c
KBDOFF_BIN = $(PRIV_DIR)/bin/kbdoff
MICFFT_BIN = $(PRIV_DIR)/bin/micfft
PXPLAY_SRC = src/pxplay.c
PXPLAY_BIN = $(PRIV_DIR)/bin/pxplay
VPLAY_SRC = src/vplay.c
VPLAY_BIN = $(PRIV_DIR)/bin/vplay
FFMPEG_BIN = $(PRIV_DIR)/bin/ffmpeg
CDC_ACM_PRIV_MODULE = $(PRIV_DIR)/kmod/cdc-acm.ko
HID_CP2112_PRIV_MODULE = $(PRIV_DIR)/kmod/hid-cp2112.ko
STRRES_PRIV_MODULE = $(PRIV_DIR)/kmod/strres.ko
MIDI_ASSET_DIR = assets/midi
MIDI_PRIV_DIR = $(PRIV_DIR)/audio/midi
MIDI_PRIV_WAV = $(MIDI_PRIV_DIR)/waltz_pd.wav
MIDI_PRIV_ETF = $(MIDI_PRIV_DIR)/waltz_pd.etf
LOVYANGFX_TJPGD_DIR = deps/lovyangfx_elixir/c_src/vendor/lovyangfx/src/lgfx/utility

# GNU make defines CC=cc / CXX=g++ by default, so select the target compilers
# explicitly when the legacy release path supplies CROSSCOMPILE. Command-line CC/CXX
# values still take precedence when an explicit override is needed.
ifneq ($(strip $(CROSSCOMPILE)),)
CC := $(CROSSCOMPILE)-gcc
endif

# Nerves places Buildroot headers/libs in the system staging sysroot. The camera
# helper needs libjpeg from there. Keep host builds independent of libjpeg so
# `mix test` remains lightweight; the camera helper is a Brain-target artifact.
CAMERA_VIEWER_CPPFLAGS += -D_POSIX_C_SOURCE=200809L

ifneq ($(strip $(NERVES_SDK_SYSROOT)),)
CAMERA_VIEWER_CPPFLAGS += -I$(NERVES_SDK_SYSROOT)/usr/include
CAMERA_VIEWER_LDFLAGS  += -L$(NERVES_SDK_SYSROOT)/usr/lib \
                          -Wl,-rpath-link,$(NERVES_SDK_SYSROOT)/usr/lib
TARGET_BINS += $(CAMERA_VIEWER_BIN)
endif

ifneq ($(strip $(BRAIN_KMOD_DIR)),)
CDC_ACM_MODULE = $(BRAIN_KMOD_DIR)/cdc-acm.ko
HID_CP2112_MODULE = $(BRAIN_KMOD_DIR)/hid-cp2112.ko
TARGET_BINS += $(ENV4READ_BIN)
TARGET_MODULES += $(CDC_ACM_PRIV_MODULE) $(HID_CP2112_PRIV_MODULE)
endif

ifeq ($(MAKECMDGOALS),clean)
override BRAIN_STR := 0
override BRAIN_DEMO_VIDEO := 0
endif

ifeq ($(BRAIN_STR),1)
ifeq ($(strip $(BRAIN_KMOD_DIR)),)
$(error BRAIN_STR=1 requires BRAIN_KMOD_DIR with a matching strres.ko)
endif
STRRES_MODULE = $(BRAIN_KMOD_DIR)/strres.ko
TARGET_MODULES += $(STRRES_PRIV_MODULE)
endif

ifeq ($(BRAIN_DEMO_VIDEO),1)
ifeq ($(strip $(NERVES_SDK_SYSROOT)),)
$(error BRAIN_DEMO_VIDEO=1 requires a Brain target build with NERVES_SDK_SYSROOT)
endif
VIDEO_BINS = $(PXPLAY_BIN) $(VPLAY_BIN) $(FFMPEG_BIN)
endif

ifeq ($(BRAIN_DEMO_MIDI),1)
MIDI_ASSETS = $(MIDI_PRIV_WAV) $(MIDI_PRIV_ETF)
ifneq ($(strip $(NERVES_SDK_SYSROOT)),)
VIDEO_BINS += $(PXPLAY_BIN)
endif
endif

COMMON = $(DEVMEM_BIN) $(LDMOD_BIN) $(INPUT_SWITCHES_BIN) $(PSWATCH_BIN) $(KBDOFF_BIN) $(MICFFT_BIN)
OPTIONAL = $(CAMERA_VIEWER_BIN) $(ENV4READ_BIN) $(CDC_ACM_PRIV_MODULE) $(HID_CP2112_PRIV_MODULE) \
           $(STRRES_PRIV_MODULE) $(PXPLAY_BIN) $(VPLAY_BIN) $(FFMPEG_BIN) $(MIDI_PRIV_WAV) $(MIDI_PRIV_ETF)
ENABLED = $(TARGET_BINS) $(TARGET_MODULES) $(VIDEO_BINS) $(MIDI_ASSETS)
DISABLED = $(filter-out $(ENABLED),$(OPTIONAL))

.PHONY: all clean FORCE clean-disabled
all: clean-disabled $(COMMON) $(ENABLED)
clean-disabled:
ifneq ($(strip $(DISABLED)),)
	$(RM) $(DISABLED)
endif

$(MICFFT_BIN): src/micfft.c FORCE
	@mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) -O2 -Wall -Wextra $< -o $@ $(LDFLAGS) -lm

$(INPUT_SWITCHES_BIN): $(INPUT_SWITCHES_SRC) FORCE
	@mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) -Os -Wall -Wextra $< -o $@ $(LDFLAGS)

# ホストと実機で priv を共有するため、更新時刻だけでは CPU の違いを判定できない。
$(DEVMEM_BIN): $(DEVMEM_SRC) FORCE
	@mkdir -p $(dir $(DEVMEM_BIN))
	$(CC) -Os -static $(DEVMEM_SRC) -o $(DEVMEM_BIN)

$(LDMOD_BIN): $(LDMOD_SRC) FORCE
	@mkdir -p $(dir $(LDMOD_BIN))
	$(CC) -Os -static $(LDMOD_SRC) -o $(LDMOD_BIN)

$(CAMERA_VIEWER_BIN): $(CAMERA_VIEWER_SRC) FORCE
	@mkdir -p $(dir $(CAMERA_VIEWER_BIN))
	$(CC) $(CPPFLAGS) $(CAMERA_VIEWER_CPPFLAGS) $(CFLAGS) -Os -Wall -Wextra \
		$(CAMERA_VIEWER_SRC) -o $(CAMERA_VIEWER_BIN) \
		$(LDFLAGS) $(CAMERA_VIEWER_LDFLAGS) -ljpeg

$(ENV4READ_BIN): $(ENV4READ_SRC) FORCE
	@mkdir -p $(dir $@)
	$(CC) -Os -static -Wall -Wextra $< -o $@

$(PSWATCH_BIN): $(PSWATCH_SRC) FORCE
	@mkdir -p $(dir $@)
	$(CC) -Os -static -Wall -Wextra $< -o $@

$(KBDOFF_BIN): $(KBDOFF_SRC) FORCE
	@mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) -Os -Wall -Wextra $< -o $@ $(LDFLAGS)

$(PXPLAY_BIN): $(PXPLAY_SRC) FORCE
	@mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) -Os -Wall -Wextra -I$(NERVES_SDK_SYSROOT)/usr/include $< -o $@ $(LDFLAGS)

$(VPLAY_BIN): $(VPLAY_SRC) $(LOVYANGFX_TJPGD_DIR)/lgfx_tjpgd.c $(LOVYANGFX_TJPGD_DIR)/lgfx_tjpgd.h FORCE
	@mkdir -p $(dir $@)
	@test -s "$(LOVYANGFX_TJPGD_DIR)/lgfx_tjpgd.c" || { echo "Missing pinned LovyanGFX TJpgDec source: $(LOVYANGFX_TJPGD_DIR)" >&2; exit 1; }
	$(CC) $(CPPFLAGS) $(CFLAGS) -Os -Wall -Wextra -I$(LOVYANGFX_TJPGD_DIR) $(VPLAY_SRC) $(LOVYANGFX_TJPGD_DIR)/lgfx_tjpgd.c -o $@ $(LDFLAGS)

$(FFMPEG_BIN): scripts/build_ffmpeg.sh
	@mkdir -p $(dir $@)
	CC="$(CC)" AR="$(AR)" RANLIB="$(RANLIB)" STRIP="$(STRIP)" CROSSCOMPILE="$(CROSSCOMPILE)" NERVES_SDK_SYSROOT="$(NERVES_SDK_SYSROOT)" MIX_APP_PATH="$(MIX_APP_PATH)" scripts/build_ffmpeg.sh "$@"

$(MIDI_PRIV_WAV): $(MIDI_ASSET_DIR)/waltz_pd.wav FORCE
	@mkdir -p $(dir $@)
	cp "$<" "$@"

$(MIDI_PRIV_ETF): $(MIDI_ASSET_DIR)/waltz_pd.etf FORCE
	@mkdir -p $(dir $@)
	cp "$<" "$@"

ifneq ($(strip $(BRAIN_KMOD_DIR)),)
$(CDC_ACM_PRIV_MODULE): $(CDC_ACM_MODULE) FORCE
	@test -s "$<" || { echo "Missing CDC-ACM module: $<" >&2; exit 1; }
	@mkdir -p $(dir $@)
	cp "$<" "$@"

$(HID_CP2112_PRIV_MODULE): $(HID_CP2112_MODULE) FORCE
	@test -s "$<" || { echo "Missing CP2112 module: $<" >&2; exit 1; }
	@mkdir -p $(dir $@)
	cp "$<" "$@"
endif

ifeq ($(MAKECMDGOALS),clean)
override BRAIN_STR := 0
override BRAIN_DEMO_VIDEO := 0
endif

ifeq ($(BRAIN_STR),1)
$(STRRES_PRIV_MODULE): $(STRRES_MODULE) FORCE
	@test -s "$<" || { echo "Missing STR module: $<" >&2; exit 1; }
	@mkdir -p $(dir $@)
	cp "$<" "$@"
endif

clean:
	$(RM) $(COMMON) $(OPTIONAL) $(PRIV_DIR)/input_helpers/hwrecog $(PRIV_DIR)/input_helpers/kkconv
	@rmdir $(MIDI_PRIV_DIR) 2>/dev/null || true

FORCE:

# 認識モデルと辞書は端末に別途配置し、指定した実行ファイルだけを取り込む。
.PHONY: input-helpers
all: input-helpers
input-helpers:
	@mkdir -p "$(PRIV_DIR)/input_helpers"
	@if [ -n "$$BRAIN_HWRECOG" ]; then install -m755 "$$BRAIN_HWRECOG" "$(PRIV_DIR)/input_helpers/hwrecog"; else $(RM) "$(PRIV_DIR)/input_helpers/hwrecog"; fi
	@if [ -n "$$BRAIN_KKCONV" ]; then install -m755 "$$BRAIN_KKCONV" "$(PRIV_DIR)/input_helpers/kkconv"; else $(RM) "$(PRIV_DIR)/input_helpers/kkconv"; fi
