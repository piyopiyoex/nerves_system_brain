# KIOSK-specific native helpers.
# LovyanGFX/NIF is owned by the lovyangfx_elixir dependency.

.DEFAULT_GOAL := all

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
CDC_ACM_PRIV_MODULE = $(PRIV_DIR)/kmod/cdc-acm.ko
HID_CP2112_MODULE = $(BRAIN_KMOD_DIR)/hid-cp2112.ko
HID_CP2112_PRIV_MODULE = $(PRIV_DIR)/kmod/hid-cp2112.ko
TARGET_BINS += $(ENV4READ_BIN)
TARGET_MODULES += $(CDC_ACM_PRIV_MODULE) $(HID_CP2112_PRIV_MODULE)
endif

.PHONY: all clean FORCE

all: $(DEVMEM_BIN) $(LDMOD_BIN) $(INPUT_SWITCHES_BIN) $(PSWATCH_BIN) $(TARGET_BINS) $(TARGET_MODULES)

$(INPUT_SWITCHES_BIN): $(INPUT_SWITCHES_SRC) FORCE
	@mkdir -p $(dir $@)
	$(CC) $(CPPFLAGS) $(CFLAGS) -Os -Wall -Wextra $< -o $@ $(LDFLAGS)

$(DEVMEM_BIN): $(DEVMEM_SRC)
	@mkdir -p $(dir $(DEVMEM_BIN))
	$(CC) -Os -static $(DEVMEM_SRC) -o $(DEVMEM_BIN)

$(LDMOD_BIN): $(LDMOD_SRC)
	@mkdir -p $(dir $(LDMOD_BIN))
	$(CC) -Os -static $(LDMOD_SRC) -o $(LDMOD_BIN)

$(CAMERA_VIEWER_BIN): $(CAMERA_VIEWER_SRC)
	@mkdir -p $(dir $(CAMERA_VIEWER_BIN))
	$(CC) $(CPPFLAGS) $(CAMERA_VIEWER_CPPFLAGS) $(CFLAGS) -Os -Wall -Wextra \
		$(CAMERA_VIEWER_SRC) -o $(CAMERA_VIEWER_BIN) \
		$(LDFLAGS) $(CAMERA_VIEWER_LDFLAGS) -ljpeg

$(ENV4READ_BIN): $(ENV4READ_SRC)
	@mkdir -p $(dir $@)
	$(CC) -Os -static -Wall -Wextra $< -o $@

$(PSWATCH_BIN): $(PSWATCH_SRC)
	@mkdir -p $(dir $@)
	$(CC) -Os -static -Wall -Wextra $< -o $@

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

clean:
	$(RM) $(DEVMEM_BIN) $(LDMOD_BIN) $(CAMERA_VIEWER_BIN) $(INPUT_SWITCHES_BIN) $(ENV4READ_BIN) $(PSWATCH_BIN) $(CDC_ACM_PRIV_MODULE) $(HID_CP2112_PRIV_MODULE)

FORCE:
