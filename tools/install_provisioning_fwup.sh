#!/usr/bin/env bash
# 信頼する fwup を root 管理領域へコピーし、物理 provisioning 用に固定する。
set -euo pipefail
fail() { echo "ERROR: $*" >&2; exit 1; }
[[ $# == 1 ]] || fail 'Usage: sudo install_provisioning_fwup.sh /absolute/path/to/fwup'
[[ $EUID == 0 ]] || fail 'Run as root'
source_path=$(realpath -e -- "$1")
[[ -f $source_path && -x $source_path ]] || fail 'Expected an executable fwup file'
version=$("$source_path" --version) || fail 'Cannot execute selected fwup'
[[ $version == 1.16.0 ]] || fail "Expected fwup 1.16.0, found: $version"

dest_dir=/usr/local/libexec/nerves-system-brain
dest=$dest_dir/fwup
install -d -o root -g root -m 0755 -- "$dest_dir"
tmp=$(mktemp "$dest_dir/.fwup.XXXXXX")
trap 'rm -f -- "$tmp"' EXIT
install -o root -g root -m 0755 -- "$source_path" "$tmp"
[[ $("$tmp" --version) == 1.16.0 ]] || fail 'Staged fwup version changed during installation'
mv -fT -- "$tmp" "$dest"
trap - EXIT
chown root:root -- "$dest"
chmod 0755 -- "$dest"
printf 'Installed trusted provisioning fwup: %s (%s)\n' "$dest" "$version"
