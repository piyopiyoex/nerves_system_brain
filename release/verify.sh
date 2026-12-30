#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
# 空のキャッシュから GitHub Releases と同じパスで配布候補を取得する。
set -euo pipefail
usage() { echo "Usage: $0 CANDIDATE_DIR [--draft SOURCE_DIR|--published]" >&2; exit 2; }
case "$#:${2:-}" in 1:|2:--published|3:--draft) ;; *) usage ;; esac
mode=${2:---local}
candidate=$(realpath "$1")
if [[ $mode == --draft ]]; then sources=$(realpath "$3"); fi
cd "$(dirname "$0")/.."
root=$PWD
version=$(cat VERSION)
repo=piyopiyoex/nerves_system_brain
tag="v$version"
[[ $version == "$(cat toolchain/VERSION)" ]] || { echo "版が一致しません" >&2; exit 1; }
if [[ $mode == --draft ]]; then
    [[ -z $(git status --porcelain) ]] || { echo "作業コピーに変更があります" >&2; exit 1; }
    revision=$(git rev-parse HEAD)
    [[ -f $candidate/revision && $(cat "$candidate/revision") == "$revision" ]] ||
        { echo '配布候補のコミットが異なります。対象のコミットで --stage を再実行してください' >&2; exit 1; }
    remote=$(gh api "repos/$repo/commits/$tag" --jq .sha)
    [[ $remote == "$revision" ]] || { echo "$tag が HEAD を指していません" >&2; exit 1; }
fi
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
dest="$work/www/$repo/releases/download/$tag"
mkdir -p "$dest"
cp "$candidate"/nerves_system_brain-portable-"$version"-*.tar.gz \
   "$candidate"/nerves_toolchain_brain-linux_x86_64-"$version"-*.tar.xz "$dest/"
(cd "$dest" && sha256sum -- *.tar.gz *.tar.xz) > "$work/SHA256SUMS"
diff -u "$candidate/SHA256SUMS" "$work/SHA256SUMS"
[[ $(wc -l < "$work/SHA256SUMS") == 2 ]]
if [[ $mode == --draft ]]; then
    name="nerves_system_brain-$version-sources"
    cp "$sources/$name.tar.gz" "$work/"
    (cd "$work" && sha256sum "$name.tar.gz") > "$work/sources.SHA256SUMS"
    diff -u "$sources/sources.SHA256SUMS" "$work/sources.SHA256SUMS"
    [[ $(tar -xOzf "$work/$name.tar.gz" "$name/revision") == "$revision" ]] ||
        { echo "対応ソースのコミットが異なります" >&2; exit 1; }
fi

unset NERVES_SYSTEM NERVES_TOOLCHAIN NERVES_SDK_IMAGES NERVES_SDK_SYSROOT CROSSCOMPILE MIX_BUILD_PATH
unset BRAIN_MODEL BRAIN_BOOT_DIR BRAIN_SELECTORS_DIR
unset BRAIN_KMOD_DIR BRAIN_STR BRAIN_HWRECOG BRAIN_KKCONV BRAIN_DEMO_SOURCE BRAIN_DEMO_VIDEO BRAIN_DEMO_MIDI
export MIX_TARGET=brain MIX_ENV=dev MIX_BUILD_ROOT="$work/build"
export NERVES_DL_DIR="$work/dl" NERVES_ARTIFACTS_DIR="$work/artifacts"
cd examples/hello_kiosk
mix nerves.artifact.details
if [[ $mode == --published ]]; then
    mix nerves.artifact.get
else
    (
        unset GH_TOKEN GITHUB_TOKEN HTTP_PROXY HTTPS_PROXY http_proxy https_proxy
        ERL_LIBS="$MIX_BUILD_ROOT/brain_dev/lib" elixir -r "$root/release/verify_download.exs" \
            -S mix nerves.artifact.rehearse "$work/www"
    )
fi
for file in "$dest"/*; do
    cmp "$file" "$work"/dl/*/"${file##*/}"
done
# HTTP サーバーの停止後も取得済みの成果物だけでビルドできることを確認する。
mix firmware
"$root/tools/burn_brain_sd.sh" --check-image "$MIX_BUILD_ROOT/brain_dev/nerves/images/hello_kiosk_brain.fw"

if [[ $mode == --draft ]]; then
    # 検査済みのコピーだけを添付する。タグ作成と公開は行わない。
    gh release create "$tag" "$dest"/*.tar.gz "$dest"/*.tar.xz \
        "$work/SHA256SUMS" "$work/$name.tar.gz" "$work/sources.SHA256SUMS" \
        --repo "$repo" --verify-tag --draft --prerelease \
        --title "$tag" --notes "PW-SH6 用 Nerves System と Linux x86_64 用ツールチェーン。公開前に対応ソース、ライセンス、実機の検証結果を確認してください。"
fi
