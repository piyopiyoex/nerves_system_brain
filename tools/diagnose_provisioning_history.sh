#!/usr/bin/env bash
# SPDX-FileCopyrightText: NONE
# SPDX-License-Identifier: CC0-1.0
set -euo pipefail
export LC_ALL=C GIT_PAGER=cat
root=$(git rev-parse --show-toplevel)
cd "$root"
out=$(mktemp -d "$root/o/provisioning-history.XXXXXXXX" 2>/dev/null || { mkdir -p "$root/o"; mktemp -d "$root/o/provisioning-history.XXXXXXXX"; })
exec > >(tee "$out/report.txt") 2>&1
section() { printf '\n========== %s ==========\n' "$*"; }
run() { printf '\n$'; printf ' %q' "$@"; printf '\n'; if "$@"; then :; else printf 'NOTE: command exited %s\n' "$?"; fi; }
paths=(sd/ boot/ fwup.conf fwup-ops.conf fwup_include/ tools/rel2fw.sh tools/fetch_boot_assets.sh tools/package_edsh6exe.sh lib/nerves_system_brain/platform.ex Justfile post-build.sh nerves_defconfig mix.exs mix.lock .tool-versions)
commits=(ad1bbb3 181ea47 080fa63 b8bf3bf 6e95be4 59aa59f 7229fde f18078c 3dfdd9d d6c0fdb)
section 'Repository and environment'
run git rev-parse HEAD
run git status --short
run git log -40 --oneline --decorate
run git rev-parse --is-shallow-repository
run cat /etc/os-release
run uname -a
for tool in fwup mkfs.fat mcopy sfdisk dd elixir mix erl just mise; do run command -v "$tool"; done
run fwup --version
run elixir --version
run mise current
run cat .tool-versions
for key in MIX_TARGET MIX_ENV NERVES_SYSTEM NERVES_TOOLCHAIN NERVES_SYSTEM_BRAIN_BUILD_DIR NERVES_SYSTEMS_DIR BRAIN_BOOT_DIR; do printf '%s=%s\n' "$key" "${!key-<unset>}"; done
section 'Provisioning history'
run git log --all --oneline -- "${paths[@]}"
run git log --all --diff-filter=D --summary -- '*.sh'
run git log --all --oneline -G 'fat_mkfs|edsh6exe|populate_sd|deploy_release|bootorder|BRAIN_BOOT_DIR' -- '*.sh' '*.conf' '*.md' 'Justfile' '*.txt'
section 'Historical commit inspection'
for rev in "${commits[@]}"; do
  if ! git cat-file -e "$rev^{commit}" 2>/dev/null; then echo "SKIP: unavailable commit $rev"; continue; fi
  run git show --stat --oneline "$rev"
  git show --format=fuller --no-ext-diff --no-renames "$rev" -- "${paths[@]}" > "$out/$rev.patch"
  printf 'Relevant diff: %s\n' "$out/$rev.patch"
done
section 'Pre-migration provisioning'
if git cat-file -e 'ad1bbb3^' 2>/dev/null; then
  base=$(git rev-parse 'ad1bbb3^')
  run git ls-tree -r --name-only "$base" -- sd/ boot/ tools/ docs/ .github/
  git diff --no-ext-diff --no-renames "$base" HEAD -- "${paths[@]}" > "$out/pre-migration-to-head.patch"
  for p in sd/populate_sd.sh sd/deploy_release.sh fwup.conf boot/README.md boot/uEnv.txt README.md Justfile; do
    if git cat-file -e "$base:$p" 2>/dev/null; then
      printf '\n--- %s:%s ---\n' "$base" "$p"
      git show "$base:$p"
    fi
  done
  run git grep -n -I -E 'populate_sd|deploy_release|edsh6exe|mkfs\.|mix burn|mix upload|reset button|uEnv\.txt' "$base" -- '*.md' '*.sh' 'Justfile'
else echo 'SKIP: pre-migration commit unavailable'; fi
section 'Current documented setup and provisioning'
run git grep -n -I -E 'populate_sd|deploy_release|edsh6exe|mkfs\.|mix burn|mix upload|BRAIN_BOOT_DIR|fwup.*complete' HEAD -- '*.md' '*.sh' 'Justfile'
for task in local-setup local-build local-env firmware burn upload; do run just --show "$task"; done
section 'Current boot asset fingerprints'
for dir in boot o/pwsh6-fresh-baseline .nerves/reusable-system-artifact/boot; do
  printf '\n--- %s ---\n' "$dir"
  for name in edsh6exe.bin zImage imx28-pwsh6.dtb imx28-pwsh6-peripheral.dtb uEnv.a.txt uEnv.auto-a.txt; do
    if [[ -f "$dir/$name" ]]; then run sha256sum "$dir/$name"; else printf 'MISSING: %s/%s\n' "$dir" "$name"; fi
  done
done
section 'Historical boot asset fingerprints (Git blobs, no checkout)'
for rev in 'ad1bbb3^' ad1bbb3 181ea47 080fa63 7229fde f18078c HEAD; do
  for name in edsh6exe.bin zImage imx28-pwsh6.dtb imx28-pwsh6-peripheral.dtb; do
    if git cat-file -e "$rev:boot/$name" 2>/dev/null; then
      printf '%s boot/%s: ' "$rev" "$name"
      git show "$rev:boot/$name" | sha256sum
    fi
  done
done
section 'Current firmware task definitions'
fw=examples/hello_kiosk/_build/brain_dev/nerves/images/hello_kiosk_brain.fw
if [[ -f "$fw" ]]; then
  run fwup -l -i "$fw"
  if unzip -p "$fw" meta.conf > "$out/firmware-meta.conf"; then echo 'Extracted firmware-meta.conf'; else echo 'NOTE: could not extract firmware metadata'; fi
else echo 'SKIP: firmware unavailable'; fi
section 'Summary'
printf 'Report and historical diffs: %s\n' "$out"
printf 'No checkout, build, package installation or physical media operation performed.\n'
printf 'Historical bootability and differences from the other machine remain unverified.\n'
