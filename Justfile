set shell := ["bash", "-euo", "pipefail", "-c"]

nerves_systems_dir := env_var_or_default("NERVES_SYSTEMS_DIR", home_directory() / "nerves_systems")
brain_build_dir := env_var_or_default("NERVES_SYSTEM_BRAIN_BUILD_DIR", nerves_systems_dir / "o" / "brain")
export NERVES_SYSTEMS_DIR := nerves_systems_dir
export NERVES_SYSTEM_BRAIN_BUILD_DIR := brain_build_dir

# Check file-level licensing and copyright metadata.
check-license: app-clean
    @reuse lint

# Prepare the shared output root, install Nerves bootstrap, and fetch pinned Mix dependencies.
local-setup:
    @mkdir -p "$NERVES_SYSTEM_BRAIN_BUILD_DIR"
    @mix archive.install hex nerves_bootstrap 1.17.4 --force
    @mix deps.get

# Show the source, pinned Buildroot dependency, and selected output directory.
local-info:
    @printf 'System source: %s\n' "$PWD"
    @printf 'Build output:  %s\n' "$NERVES_SYSTEM_BRAIN_BUILD_DIR"
    @sed -n '/nerves_system_br.*runtime: false/p' mix.exs
    @if test -d "$NERVES_SYSTEM_BRAIN_BUILD_DIR/images"; then echo 'Build output: present'; else echo 'Build output: not built'; fi

# Configure and incrementally build from this working tree using the pinned nerves_system_br dependency.
local-build:
    @case "$NERVES_SYSTEM_BRAIN_BUILD_DIR" in */o/brain|o/brain) ;; *) echo 'Build output must be a brain-specific o/brain directory.' >&2; exit 1 ;; esac
    @test -f deps/nerves_system_br/create-build.sh || { echo 'Pinned system dependency is missing; run just local-setup first.' >&2; exit 1; }
    @env -u LD_LIBRARY_PATH bash deps/nerves_system_br/create-build.sh nerves_defconfig "$NERVES_SYSTEM_BRAIN_BUILD_DIR"
    @env -u LD_LIBRARY_PATH -u ROOTDIR -u BINDIR -u EMU -u PROGNAME MIX_TARGET=brain MIX_ENV=dev make -C "$NERVES_SYSTEM_BRAIN_BUILD_DIR"

# Open a shell in this system's Buildroot output directory for direct make commands.
local-shell:
    @test -d "$NERVES_SYSTEM_BRAIN_BUILD_DIR" || { echo 'Build output is missing; run just local-build first.' >&2; exit 1; }
    @cd "$NERVES_SYSTEM_BRAIN_BUILD_DIR" && exec "${SHELL:-/bin/bash}" -i

# Stage the local System artifact and print commands to select it in an application shell.
local-env:
    @test -f "$NERVES_SYSTEM_BRAIN_BUILD_DIR/.config" && test -d "$NERVES_SYSTEM_BRAIN_BUILD_DIR/host" && test -d "$NERVES_SYSTEM_BRAIN_BUILD_DIR/staging" && test -d "$NERVES_SYSTEM_BRAIN_BUILD_DIR/images" || { echo 'Buildroot output is incomplete; run just local-build first.' >&2; exit 1; }
    @system_dir="$(git rev-parse --show-toplevel)"; \
    cd "$system_dir"; \
    NERVES_SYSTEM="$NERVES_SYSTEM_BRAIN_BUILD_DIR" NERVES_TOOLCHAIN="$NERVES_SYSTEM_BRAIN_BUILD_DIR/host" NERVES_SYSTEM_BRAIN_BUILD_DIR="$NERVES_SYSTEM_BRAIN_BUILD_DIR" MIX_TARGET=brain mix eval 'NervesSystemBrain.Platform.prepare_local_artifact!()' >/dev/null; \
    printf 'export NERVES_SYSTEMS_DIR=%q\nexport NERVES_SYSTEM_BRAIN_BUILD_DIR=%q\nexport MIX_TARGET=brain\nsource %q %q\nexport NERVES_TOOLCHAIN=%q\nexport NERVES_SYSTEM=%q\nexport BRAIN_BOOT_DIR=%q\n' "$NERVES_SYSTEMS_DIR" "$NERVES_SYSTEM_BRAIN_BUILD_DIR" "$system_dir/deps/nerves_system_br/scripts/nerves-env-helper.sh" "$NERVES_SYSTEM_BRAIN_BUILD_DIR" "$NERVES_SYSTEM_BRAIN_BUILD_DIR/host" "$system_dir/.nerves/reusable-system-artifact" "$system_dir/.nerves/reusable-system-artifact/boot"

# Remove only this system's recognizable Buildroot output.
local-clean:
    @dir="$NERVES_SYSTEM_BRAIN_BUILD_DIR"; \
    case "$dir" in */o/brain|o/brain) ;; *) echo "Refusing cleanup outside a brain-specific o/brain path: $dir" >&2; exit 1 ;; esac; \
    if [[ "$dir" == "/" || "$dir" == "$PWD" || "$dir" == "$HOME" ]]; then echo "Refusing unsafe cleanup path: $dir" >&2; exit 1; fi; \
    if [[ -e "$dir" ]]; then \
      if [[ ! -d "$dir" ]]; then echo "Refusing to remove non-directory: $dir" >&2; exit 1; fi; \
      if [[ -z "$(find "$dir" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then \
        rmdir -- "$dir"; \
      elif [[ -f "$dir/.config" && -f "$dir/Makefile" ]]; then \
        printf 'Removing Brain Buildroot output: %s\n' "$dir"; \
        rm -rf -- "$dir"; \
      else \
        echo "Refusing to remove non-Buildroot directory: $dir" >&2; exit 1; \
      fi; \
    else \
      echo "No Brain Buildroot output at $dir"; \
    fi

# Format the KIOSK application.
app-format:
    @cd examples/hello_kiosk && MIX_TARGET=host mix format

# Run host-side formatting checks and tests.
app-check: app-clean
    @cd examples/hello_kiosk; \
      unset NERVES_SYSTEM NERVES_TOOLCHAIN CROSSCOMPILE CC CXX NERVES_SDK_SYSROOT CFLAGS CPPFLAGS LDFLAGS; \
      export MIX_TARGET=host; \
      mix deps.get; \
      mix format --check-formatted; \
      mix test

# Remove only generated native helpers from the shared source priv directory.
app-clean:
    @rm -f examples/hello_kiosk/priv/bin/devmem examples/hello_kiosk/priv/bin/camera_viewer examples/hello_kiosk/priv/bin/input_switches

# Build the experimental kernel and both DTBs into a new directory.
boot-build output:
    @CROSS_COMPILE="$NERVES_SYSTEM_BRAIN_BUILD_DIR/host/opt/ext-toolchain/bin/arm-buildroot-linux-gnueabi-" tools/build_boot_assets.sh "{{output}}"

# Build firmware using the local System and toolchain.
firmware: app-clean
    @boot_override="${BRAIN_BOOT_DIR:-}"; \
      local_env="$(just local-env)"; \
      set +u; eval "$local_env"; set -u; \
      if [[ -n "$boot_override" ]]; then export BRAIN_BOOT_DIR="$(realpath "$boot_override")"; fi; \
      export BRAIN_KIOSK_PWM=1; \
      cd examples/hello_kiosk; \
      mix deps.get; \
      mix firmware

# A/B upload cannot install experimental shared boot assets.
upload-preflight:
    @if [[ -n "${BRAIN_BOOT_DIR:-}" ]]; then echo "Use a separately provisioned SD card for custom boot assets" >&2; exit 1; fi

# Build and upload firmware over USB Ethernet.
upload host="172.31.85.213": upload-preflight firmware
    @boot_override="${BRAIN_BOOT_DIR:-}"; \
      local_env="$(just local-env)"; \
      set +u; eval "$local_env"; set -u; \
      if [[ -n "$boot_override" ]]; then export BRAIN_BOOT_DIR="$(realpath "$boot_override")"; fi; \
      export BRAIN_KIOSK_PWM=1; \
      cd examples/hello_kiosk; \
      mix upload "{{host}}"

# Open the Brain IEx console.
console host="172.31.85.213":
    @ssh "{{host}}"
