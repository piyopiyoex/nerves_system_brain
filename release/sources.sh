#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 nerves_system_brain contributors
# SPDX-License-Identifier: Apache-2.0
# 内部確認資料から対応ソースの候補を作る。配布可否の判断は含まない。
set -euo pipefail
[[ $# == 1 ]] || { echo "Usage: $0 REVIEW_DIR" >&2; exit 2; }
review=$(realpath "$1")
cd "$(dirname "$0")/.."
revision=$(git rev-parse HEAD)
[[ $(cat "$review/revision") == "$revision" && ! -s $review/worktree && -z $(git status --porcelain) ]] ||
    { echo '同じコミットの変更のない作業コピーと確認資料が必要です' >&2; exit 1; }
cmp docs/release-sources.tsv "$review/release-sources.tsv"
(cd "$review" && sha256sum --quiet --check SHA256SUMS)
awk -F '\t' '!/^#/ {print $1 "  upstream/" $2}' docs/release-sources.tsv |
    (cd "$review" && sha256sum --quiet --check -)

mkdir -p .nerves
work=$(mktemp -d "$PWD/.nerves/sources.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
name="nerves_system_brain-$(cat VERSION)-sources"
src="$work/$name"
mkdir -p "$src/system" "$src/legal-info"
git archive "$revision" -- .tool-versions Config.in Justfile LICENSES NOTICE README.md REUSE.toml VERSION \
    boot busybox.fragment fwup.conf fwup-ops.conf fwup_include lib mix.exs mix.lock nerves_defconfig \
    post-build.sh rootfs_overlay src toolchain tools | tar -xf - -C "$src/system"
cp -a --reflink=auto "$review"/{revision,release-sources.tsv,upstream,bootlin,buildroot} "$src/"
# 外部 SDK のバイナリとローカルパス入りの設定を除き、変更後の内容で照合値を作り直す。
tar -C "$review/legal-info" --exclude='sources/toolchain-external-bootlin-*' -cf - \
    README licenses host-licenses sources host-sources manifest.csv host-manifest.csv |
    tar -C "$src/legal-info" -xf -
(cd "$src" && find . -type f ! -path ./SHA256SUMS -print0 | LC_ALL=C sort -z | xargs -0 sha256sum > SHA256SUMS)
tar -C "$work" --owner=0 --group=0 --numeric-owner -cf - "$name" | gzip -1 > "$work/$name.tar.gz"
out=$(mktemp -d "$PWD/.nerves/source-candidate.$(git rev-parse --short HEAD).XXXXXXXX")
mv "$work/$name.tar.gz" "$out/"
(cd "$out" && sha256sum "$name.tar.gz" > sources.SHA256SUMS)
echo "対応ソース候補: $out"
