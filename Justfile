set shell := ["bash", "-euo", "pipefail", "-c"]

nerves_systems_dir := env_var_or_default("NERVES_SYSTEMS_DIR", home_directory() / "nerves_systems")
brain_build_dir := env_var_or_default("NERVES_SYSTEM_BRAIN_BUILD_DIR", nerves_systems_dir / "o" / "brain")
export NERVES_SYSTEMS_DIR := nerves_systems_dir
export NERVES_SYSTEM_BRAIN_BUILD_DIR := brain_build_dir

# Check file-level licensing and copyright metadata.
check-license:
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

# 実 firmware から検証済みの新規 raw image を生成する。
image firmware output:
    @tools/check_provisioning.sh {{quote(firmware)}} {{quote(output)}}

# SD または raw image の MBR / BPB を読み取り専用で調べる。
inspect-sd source:
    @tools/inspect_sd.sh {{quote(source)}}

# 実容量に合わせた image を生成する。
image-capacity firmware output bytes:
    @tools/check_provisioning.sh {{quote(firmware)}} {{quote(output)}} {{quote(bytes)}}

# ホスト側の静的検査と provisioning 回帰試験を実行する。
check:
    @tools/check.sh
    @tools/check_fwup.sh
    @tools/check_provisioning_args.sh
    @tools/check_fat_classification.sh
    @tools/check_sd_safety.sh
    @tools/check_image_publication.sh
    @tools/check_sd_diagnostics.sh
    @tools/check_provisioning_fwup.sh

# 物理 provisioning 用 fwup 1.16.0 を root 管理領域へ登録する。
install-provisioning-fwup fwup:
    @sudo tools/install_provisioning_fwup.sh {{quote(fwup)}}

# 予備 USB SD に直接書き込み、重要領域を検証する。
provision-sd firmware device report:
    @sudo tools/provision_sd.sh {{quote(firmware)}} {{quote(device)}} {{quote(report)}}

# SD と検証済み image の重要領域を読み取り専用で比較する。
diagnose-sd source reference:
    @python3 tools/diagnose_sd.py {{quote(source)}} {{quote(reference)}}

# 実 SD の診断結果を標準出力へ出す。書き込みは行わない。
diagnose-device device reference:
    @sudo python3 tools/diagnose_sd.py {{quote(device)}} {{quote(reference)}}

# 任意のセクタ境界領域を追加で比較する。
diagnose-device-region device reference offset length:
    @sudo python3 tools/diagnose_sd.py --region {{quote(offset)}} {{quote(length)}} {{quote(device)}} {{quote(reference)}}

# firmware の内容と SD の意味的な差異を読み取り専用で調べる。
diagnose-semantic source reference firmware:
    @python3 tools/diagnose_sd.py --firmware {{quote(firmware)}} {{quote(source)}} {{quote(reference)}}

diagnose-device-semantic device reference firmware:
    @sudo python3 tools/diagnose_sd.py --firmware {{quote(firmware)}} {{quote(device)}} {{quote(reference)}}
