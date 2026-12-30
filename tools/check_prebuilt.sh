#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
# ビルド済みの System から配布候補を作り、利用者側の手順で firmware を検証する。
set -euo pipefail

cd "$(dirname "$0")/.."
root=$PWD
app=examples/hello_kiosk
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
ln -s "$root/$app/deps" "$work/src/$app/deps"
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

(cd "$work/src/$app" && mix firmware)
sdk="$NERVES_ARTIFACTS_DIR/nerves_toolchain_brain-$(cat toolchain/VERSION)"
[[ -z $(find "$sdk" -type l -lname '/*' -print -quit) ]]
[[ $("$sdk/bin/arm-linux-gcc" -print-sysroot) == "$sdk/"* ]]
echo 'int main(void) { return 0; }' | "$sdk/bin/arm-linux-gcc" -x c - -o "$work/c"
printf '#include <vector>\nint main() { return std::vector<int>().size(); }\n' |
    "$sdk/bin/arm-linux-g++" -x c++ - -o "$work/cpp"
tools/burn_brain_sd.sh --check-image "$MIX_BUILD_ROOT/brain_dev/nerves/images/hello_kiosk_brain.fw"
