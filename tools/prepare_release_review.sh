#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
# 配布物とは分けて、対応ソースとライセンスを確認するための資料を集める。
set -euo pipefail

cd "$(dirname "$0")/.."
[[ $# == 0 || ( $# == 1 && $1 == --with-sources ) ]] ||
    { echo "Usage: $0 [--with-sources]" >&2; exit 2; }
br=deps/nerves_system_br
state="$br/buildroot/.nerves-br-state"
sdk=o/brain/host/opt/ext-toolchain
[[ -s o/brain/images/rootfs.tar && -s "$state" && -s "$sdk/summary.csv" ]] ||
    { echo 'just local-build を先に実行してください' >&2; exit 1; }

version=$(awk '/^Buildroot: / {print $2; exit}' "$state")
source_tar="$br/buildroot/dl/buildroot-$version.tar.gz"
[[ -s $source_tar ]] || { echo "Buildroot のソースがありません: $source_tar" >&2; exit 1; }

mkdir -p .nerves
out=$(mktemp -d "$PWD/.nerves/review.XXXXXXXX")
echo "確認用ディレクトリ: $out"
# legal-info は指定先を初期化するため、必ず新しいディレクトリ内で生成する。
env -u LD_LIBRARY_PATH -u ROOTDIR -u BINDIR -u EMU -u PROGNAME \
    MIX_TARGET=brain MIX_ENV=dev make -C o/brain LEGAL_INFO_DIR="$out/legal-info" legal-info
(cd "$out/legal-info" && sha256sum --quiet --check legal-info.sha256)

mkdir "$out/buildroot" "$out/bootlin"
cp "$source_tar" "$state" "$out/buildroot/"
cp -R "$br/patches" "$out/buildroot/"
cp "$sdk"/{README.txt,summary.csv,buildroot.config} "$out/bootlin/"
cp -R NOTICE LICENSES boot/README.md "$out/"
if [[ ${1:-} == --with-sources ]]; then
    # 版の異なる SDK に古い収集リストを適用しない。
    echo "a38d7c0484d9d51a5d8d7272b3320d957c89bd8e13ffdffd29a8d2b032f96c66  $sdk/summary.csv" |
        sha256sum --check --quiet
    cp docs/release-sources.tsv "$out/"
    cache="$PWD/.nerves/upstream-review"
    while IFS=$'\t' read -r digest name url; do
        [[ $digest == '#'* ]] && continue
        [[ $digest =~ ^[0-9a-f]{64}$ && $name =~ ^[a-zA-Z0-9_./#+-]+$ &&
            $name != /* && $name != *..* && $url == https://* ]] || exit 1
        file="$cache/$name"
        if [[ ! -s $file ]]; then
            mkdir -p "$(dirname "$file")"
            tmp=$(mktemp "$cache/.download.XXXXXXXX")
            curl -fsSL --proto '=https' --retry 3 --output "$tmp" "$url"
            echo "$digest  $tmp" | sha256sum --check --quiet
            mv "$tmp" "$file"
        fi
        mkdir -p "$out/upstream/$(dirname "$name")"
        cp --reflink=auto "$file" "$out/upstream/$name"
        echo "$digest  $out/upstream/$name" | sha256sum --check --quiet
    done < "$out/release-sources.tsv"
fi
git rev-parse HEAD > "$out/revision"
git status --short > "$out/worktree"
(cd "$out" && find . -type f ! -path ./SHA256SUMS -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS)
echo "公開前に $out/legal-info/README の警告、Bootlin と起動ファイルの対応ソースを確認してください。"
