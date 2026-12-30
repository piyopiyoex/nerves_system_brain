#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
# ビルド済みの System から配布候補を作り、利用者側の手順で firmware を検証する。
set -euo pipefail

cd "$(dirname "$0")/.."
root=$PWD
app=examples/hello_kiosk
[[ $# -le 1 ]] || { echo "Usage: $0 [--isolated|--stage]" >&2; exit 2; }
case "${1:-}" in
    --isolated|--stage) command -v bwrap >/dev/null || { echo 'bubblewrap が必要です' >&2; exit 1; } ;;
    '') ;;
    *) echo "Usage: $0 [--isolated|--stage]" >&2; exit 2 ;;
esac
if [[ ${1:-} == --stage ]]; then
    revision=$(git rev-parse HEAD)
    [[ -z $(git status --porcelain) ]] || { echo '配布候補は変更のない作業コピーで作成してください' >&2; exit 1; }
    [[ $(cat VERSION) == "$(cat toolchain/VERSION)" ]] || { echo 'System と toolchain の版が異なります' >&2; exit 1; }
    metadata=$(tar -xOf o/brain/images/rootfs.tar ./usr/lib/os-release)
    if ! grep -Fxq 'NERVES_SYSTEM_NAME=nerves_system_brain' <<< "$metadata" ||
        ! grep -Fxq "NERVES_SYSTEM_VERSION=$(cat VERSION)" <<< "$metadata"; then
        echo 'rootfs の System 名または版が異なります。just local-build で再生成してください' >&2
        exit 1
    fi
    tools/fetch_boot_assets.sh
    for asset in edsh6exe.bin zImage imx28-pwsh6{,-peripheral}.dtb uEnv.{a,b,auto-a,auto-b}.txt; do
        cmp "boot/$asset" "o/brain/images/brain-boot/$asset"
    done
fi
if [[ -n ${1:-} && ! -s $app/deps/lovyangfx_elixir/c_src/vendor/lovyangfx/src/LovyanGFX.hpp ]]; then
    echo 'オフライン検査の前に just kiosk-firmware で LovyanGFX のソースを取得してください' >&2
    exit 1
fi
[[ $(uname -sm) == 'Linux x86_64' ]] || { echo 'Linux x86_64 が必要です' >&2; exit 1; }
[[ -s o/brain/images/rootfs.tar && -d $app/deps/nerves ]] ||
    { echo 'just local-build と just kiosk-firmware を先に実行してください' >&2; exit 1; }

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
export MIX_TARGET=brain MIX_ENV=dev MIX_BUILD_ROOT="$work/build"
export NERVES_DL_DIR="$work/dl" NERVES_ARTIFACTS_DIR="$work/artifacts"
unset NERVES_SYSTEM NERVES_TOOLCHAIN NERVES_SDK_IMAGES NERVES_SDK_SYSROOT CROSSCOMPILE
unset BRAIN_MODEL BRAIN_BOOT_DIR BRAIN_SELECTORS_DIR
export XZ_OPT=${XZ_OPT:--T2 -1}

# Nerves が利用者側で要求するファイル名を採用する。
names() {
    (cd "$1/$app" && mix nerves.artifact.details) |
        awk '$1 ~ /^nerves_(system|toolchain)_brain-.*\.tar\.(gz|xz)$/ {print $1}' | sort
}

names "$root" > "$work/expected"
[[ $(wc -l < "$work/expected") == 2 ]]
mkdir "$work/src"
git ls-files -z | tar -cf - --null -T - | tar -xf - -C "$work/src"
if [[ -n ${1:-} ]]; then
    cp -a "$root/$app/deps" "$work/src/$app/deps"
else
    ln -s "$root/$app/deps" "$work/src/$app/deps"
fi
export MIX_BUILD_ROOT="$work/consumer"
names "$work/src" > "$work/actual"
diff -u "$work/expected" "$work/actual"

# 既存の Buildroot 出力を使うのはアーカイブ作成時だけ。
MIX_BUILD_ROOT="$work/producer" NERVES_SYSTEM="$root/o/brain" NERVES_TOOLCHAIN="$root/o/brain/host" \
    BRAIN_ARCHIVES="$work/expected" mix eval '
    [system, toolchain] = File.read!(System.fetch_env!("BRAIN_ARCHIVES")) |> String.split()
    for {app, module, path, name} <- [
      {:nerves_system_brain, NervesSystemBrain.Platform, File.cwd!(), system},
      {:nerves_toolchain_brain, NervesToolchainBrain, Path.expand("toolchain"), toolchain}
    ] do
      version = Path.join(path, "VERSION") |> File.read!() |> String.trim()
      package = %{app: app, path: path, version: version}
      dir = Nerves.Paths.download_dir(app, version)
      {:ok, file} = module.archive(package, nil, path: dir, name: name)
      IO.puts("#{name} (#{File.stat!(file).size} bytes)")
    end'

if [[ -n ${1:-} ]]; then
    # 利用者側ではビルド元の絶対パスとネットワークを使えないようにする。
    mkdir "$work/home"
    bwrap --unshare-net --die-with-parent --ro-bind / / --dev /dev --proc /proc \
        --tmpfs "$root" --bind "$work" "$work" --chdir "$work/src/$app" \
        --setenv MIX_HOME "${MIX_HOME:-$HOME/.mix}" \
        --setenv HOME "$work/home" --setenv TMPDIR "$work" \
        --setenv MIX_BUILD_ROOT "$work/offline" mix firmware
    export MIX_BUILD_ROOT="$work/offline"
else
    (cd "$work/src/$app" && mix firmware)
fi
sdk="$NERVES_ARTIFACTS_DIR/nerves_toolchain_brain-$(cat toolchain/VERSION)"
[[ -z $(find "$sdk" -type l -lname '/*' -print -quit) ]]
[[ $("$sdk/bin/arm-linux-gcc" -print-sysroot) == "$sdk/"* ]]
echo 'int main(void) { return 0; }' | "$sdk/bin/arm-linux-gcc" -x c - -o "$work/c"
printf '#include <vector>\nint main() { return std::vector<int>().size(); }\n' |
    "$sdk/bin/arm-linux-g++" -x c++ - -o "$work/cpp"
tools/burn_brain_sd.sh --check-image "$MIX_BUILD_ROOT/brain_dev/nerves/images/hello_kiosk_brain.fw"

if [[ ${1:-} == --stage ]]; then
    system="$NERVES_ARTIFACTS_DIR/nerves_system_brain-$(cat VERSION)"
    [[ -s $system/NOTICE && -d $system/LICENSES && ! -e $system/.config && ! -e $system/legal-info ]]
    for notice in NOTICE LICENSES/LicenseRef-{Atheros-Firmware,Atheros-Open-HTC-Firmware,Realtek-WiFi-Firmware}.txt; do
        cmp "$notice" "$system/$notice"
    done
    for file in rootfs_overlay/lib/firmware/{htc_9271.fw,ath9k_htc/htc_9271-1.4.0.fw,rtl_bt/rtl8761bu_{config,fw}.bin}; do
        tar -xOf o/brain/images/rootfs.tar "./${file#rootfs_overlay/}" | cmp "$file" -
    done
    [[ $(git rev-parse HEAD) == "$revision" && -z $(git status --porcelain) ]] ||
        { echo '検査中に作業コピーが変更されました' >&2; exit 1; }
    out=$(mktemp -d "$root/.nerves/candidate.$(git rev-parse --short HEAD).XXXXXXXX")
    while read -r name; do
        cp "$NERVES_DL_DIR"/*/"$name" "$out/"
    done < "$work/expected"
    (cd "$out" && sha256sum -- *.tar.gz *.tar.xz > SHA256SUMS && sha256sum --check SHA256SUMS)
    echo "$revision" > "$out/revision"
    echo "配布候補: $out"
fi
