set shell := ["bash", "-euo", "pipefail", "-c"]

# ビルド出力はこの作業コピーに置く。
brain_build_dir := justfile_directory() / "o" / "brain"
kiosk_dir := justfile_directory() / "examples" / "hello_kiosk"
kiosk_fw := kiosk_dir / "_build" / "brain_dev" / "nerves" / "images" / "hello_kiosk_brain.fw"
# ローカルと CI で同じ Mix archive を使う。
bootstrap_version := "1.17.4"

# 利用できるコマンドを表示する。
default:
    @just --list

# ライセンスと著作権のメタデータを確認する。
check-license: app-clean
    @reuse lint

# このリポジトリで使う Nerves bootstrap をインストールする。
bootstrap:
    @mix archive.install hex nerves_bootstrap "{{bootstrap_version}}" --force

# Nerves bootstrap と System の依存関係を用意する。
local-setup: bootstrap
    @mix deps.get

# System のソース、依存バージョン、ビルド出力の場所を表示する。
local-info:
    @printf 'System source: %s\n' "$PWD"
    @printf 'Build output:  %s\n' "{{brain_build_dir}}"
    @sed -n '/nerves_system_br.*runtime: false/p' mix.exs
    @if test -d "{{brain_build_dir}}/images"; then echo 'Build output: present'; else echo 'Build output: not built'; fi

# 現在のソースと設定で System を増分ビルドする。
local-build: _check-output
    @test -f deps/nerves_system_br/create-build.sh || { echo 'Pinned system dependency is missing; run just local-setup first.' >&2; exit 1; }
    @tools/fetch_boot_assets.sh
    @env -u LD_LIBRARY_PATH bash deps/nerves_system_br/create-build.sh nerves_defconfig "{{brain_build_dir}}"
    @env -u LD_LIBRARY_PATH -u ROOTDIR -u BINDIR -u EMU -u PROGNAME MIX_TARGET=brain MIX_ENV=dev make -C "{{brain_build_dir}}"

# Buildroot のビルド出力ディレクトリでシェルを開く。
local-shell: _check-output
    @test -d "{{brain_build_dir}}" || { echo 'Build output is missing; run just local-build first.' >&2; exit 1; }
    @cd "{{brain_build_dir}}" && exec "${SHELL:-/bin/bash}" -i

# 任意の Nerves アプリでローカル System を選択するシェル設定を表示する。
local-env: _check-output
    @test -f "{{brain_build_dir}}/.config" && test -d "{{brain_build_dir}}/host" && test -d "{{brain_build_dir}}/staging" && test -d "{{brain_build_dir}}/images" || { echo 'Buildroot output is incomplete; run just local-build first.' >&2; exit 1; }
    @for input in rootfs.tar fwup.conf brain-boot/edsh6exe.bin brain-boot/zImage brain-boot/imx28-pwsh6.dtb brain-boot/imx28-pwsh6-peripheral.dtb; do \
        test -s "{{brain_build_dir}}/images/$input" || { echo "System firmware input missing: $input. Run just local-build first." >&2; exit 1; }; \
    done
    @system_dir="{{justfile_directory()}}"; \
    cd "$system_dir"; \
    NERVES_SYSTEM="{{brain_build_dir}}" NERVES_TOOLCHAIN="{{brain_build_dir}}/host" MIX_TARGET=brain mix eval 'NervesSystemBrain.Platform.prepare_local_artifact!()' >/dev/null; \
    printf 'export MIX_TARGET=brain\nsource %q %q\nexport NERVES_TOOLCHAIN=%q\nexport NERVES_SYSTEM=%q\n' "$system_dir/deps/nerves_system_br/scripts/nerves-env-helper.sh" "{{brain_build_dir}}" "{{brain_build_dir}}/host" "$system_dir/.nerves/reusable-system-artifact"

# ローカル System を使い、依存の lock が変わったときだけ取得して firmware を作る。
kiosk-firmware: app-clean
    @brain_env="$(just --justfile "{{justfile_directory()}}/Justfile" local-env)"; \
    cd "{{kiosk_dir}}"; \
    set +u; eval "$brain_env"; set -u; \
    unset MIX_BUILD_PATH; \
    export MIX_ENV=dev MIX_BUILD_ROOT="{{kiosk_dir}}/_build" BRAIN_KIOSK_PWM=1 BRAIN_DEMO_VIDEO="${BRAIN_DEMO_VIDEO:-0}" BRAIN_DEMO_MIDI="${BRAIN_DEMO_MIDI:-0}"; \
    deps_stamp="_build/brain_dev/.deps-lock.sha256"; \
    deps_hash="$(sha256sum mix.lock | awk '{print $1}')"; \
    if [[ ! -d deps/nerves || ! -f "$deps_stamp" || "$(cat "$deps_stamp")" != "$deps_hash" ]]; then \
      mix deps.get; \
      mkdir -p "$(dirname "$deps_stamp")"; \
      sha256sum mix.lock | awk '{print $1}' > "$deps_stamp"; \
    fi; \
    mix firmware

# サンプル firmware を作り、microSD を選んで書き込む（例: just burn /dev/sdX）。
[positional-arguments]
[no-cd]
burn device="":
    @device="${1:-}"; \
    just kiosk-firmware; \
    if [[ -n "$device" ]]; then \
      sudo NERVES_SERIAL_NUMBER="${NERVES_SERIAL_NUMBER:-}" bash "{{justfile_directory()}}/tools/burn_brain_sd.sh" "$device" "{{kiosk_fw}}"; \
    else \
      sudo NERVES_SERIAL_NUMBER="${NERVES_SERIAL_NUMBER:-}" bash "{{justfile_directory()}}/tools/burn_brain_sd.sh" --detect "{{kiosk_fw}}"; \
    fi

# サンプル firmware を一時イメージに書き込み、起動用 MBR を検証する。
kiosk-check:
    @bash "{{justfile_directory()}}/tools/burn_brain_sd.sh" --check-image "{{kiosk_fw}}"

# 別の firmware を Linux ホストで PW-SH6 の microSD に書き込む。
[positional-arguments]
[no-cd]
burn-sd device firmware:
    @sudo NERVES_SERIAL_NUMBER="${NERVES_SERIAL_NUMBER:-}" bash "{{justfile_directory()}}/tools/burn_brain_sd.sh" "$1" "$2"

# この作業コピーの System ビルド出力を削除する。
local-clean: _check-output
    @dir="{{brain_build_dir}}"; \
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

# Kiosk アプリを host 用に format する。
app-format: app-clean
    @cd examples/hello_kiosk && MIX_TARGET=host mix format

# host 用の format とテストを実行する。
app-check: app-clean
    @cd examples/hello_kiosk; \
      unset NERVES_SYSTEM NERVES_TOOLCHAIN CROSSCOMPILE CC CXX NERVES_SDK_SYSROOT CFLAGS CPPFLAGS LDFLAGS BRAIN_DEMO_VIDEO BRAIN_DEMO_MIDI; \
      export MIX_TARGET=host; \
      mix deps.get; \
      mix format --check-formatted; \
      mix test

# 共有 source tree に生成された native helper だけを削除する。
app-clean:
    @rm -f examples/hello_kiosk/priv/bin/devmem examples/hello_kiosk/priv/bin/ldmod examples/hello_kiosk/priv/bin/camera_viewer examples/hello_kiosk/priv/bin/input_switches examples/hello_kiosk/priv/bin/env4read examples/hello_kiosk/priv/bin/pswatch examples/hello_kiosk/priv/bin/kbdoff examples/hello_kiosk/priv/bin/micfft examples/hello_kiosk/priv/bin/pxplay examples/hello_kiosk/priv/bin/vplay examples/hello_kiosk/priv/bin/ffmpeg examples/hello_kiosk/priv/kmod/cdc-acm.ko examples/hello_kiosk/priv/kmod/hid-cp2112.ko examples/hello_kiosk/priv/kmod/strres.ko examples/hello_kiosk/priv/audio/midi/waltz_pd.wav examples/hello_kiosk/priv/audio/midi/waltz_pd.etf

# 実験用 kernel、HOST/NCM DTB、同一 kernel 用 module を作る。
boot-build output:
    @CROSS_COMPILE="{{brain_build_dir}}/host/opt/ext-toolchain/bin/arm-buildroot-linux-gnueabi-" tools/build_boot_assets.sh "{{output}}"

# PW-SH5 / PW-SH6 / PW-SH7 の実験 kernel / HOST・NCM DTB / module bundle を作る。
[positional-arguments]
boot-model-build model output:
    @CROSS_COMPILE="{{brain_build_dir}}/host/opt/ext-toolchain/bin/arm-buildroot-linux-gnueabi-" tools/build_boot_assets.sh "$1" "$2"

# 固定 buildbrain release から指定 PW-SH の通常 boot bundle を作る。
[positional-arguments]
model-boot-build model output:
    @tools/fetch_model_boot_assets.sh "$1" "$2"

# 実験用 Kiosk firmware を作る。
firmware: kiosk-firmware

# A/B OTA では共有 boot assets を更新できないため、別の boot bundle 指定を拒否する。
upload-preflight:
    @if [[ -n "${BRAIN_BOOT_DIR:-}" ]]; then echo "Use a separately provisioned SD card for custom boot assets" >&2; exit 1; fi
    @if [[ -n "${BRAIN_KMOD_DIR:-}" ]]; then for module in cdc-acm.ko hid-cp2112.ko; do if [[ ! -s "${BRAIN_KMOD_DIR}/$module" ]]; then echo "BRAIN_KMOD_DIR must contain a non-empty $module" >&2; exit 1; fi; done; fi
    @if [[ "${BRAIN_STR:-0}" == "1" ]]; then if [[ -z "${BRAIN_KMOD_DIR:-}" || ! -s "${BRAIN_KMOD_DIR}/strres.ko" ]]; then echo "BRAIN_STR=1 requires BRAIN_KMOD_DIR/strres.ko" >&2; exit 1; fi; fi

# ローカル System と PWM 対応 firmware を使って実機へ upload する。
[positional-arguments]
[no-cd]
upload host="172.31.85.213": upload-preflight firmware
    @brain_env="$(just --justfile "{{justfile_directory()}}/Justfile" local-env)"; \
      cd "{{kiosk_dir}}"; \
      set +u; eval "$brain_env"; set -u; \
      export BRAIN_KIOSK_PWM=1; \
      mix upload "{{host}}"

# PW-SH6 の Nerves IEx console を開く。
console host="172.31.85.213":
    @ssh "{{host}}"

[private]
_check-output:
    @test ! -L o && test ! -L "{{brain_build_dir}}" || { echo "Refusing symlinked build output" >&2; exit 1; }

# USB 接続した端末の時計とホストの差を確認する。
[positional-arguments]
clock-status host="172.31.85.213":
    @bash tools/brain_clock.sh status "$1"

# NTP 未同期で RTC 書き込みが無効な端末の Linux 時計をホストに合わせる。
[positional-arguments]
clock-sync-linux host="172.31.85.213":
    @bash tools/brain_clock.sh sync-linux "$1"

# USB の再接続後も PC の時刻に合わせる。Ctrl+C で終了する。
[positional-arguments]
clock-watch host="172.31.85.213":
    @bash tools/brain_clock.sh watch "$1"
