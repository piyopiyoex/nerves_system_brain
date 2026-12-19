#!/usr/bin/env bash
# SPDX-FileCopyrightText: NONE
# SPDX-License-Identifier: CC0-1.0
# Read-only source inspection; writes only to a new diagnostic directory.
set -uo pipefail
umask 077
repo=$(git rev-parse --show-toplevel) || exit 1
cd "$repo" || exit 1
[[ -f nerves_defconfig && -f lib/nerves_system_brain/platform.ex ]] || { echo 'Run inside nerves_system_brain'; exit 1; }
build=${NERVES_SYSTEM_BRAIN_BUILD_DIR:-${NERVES_SYSTEMS_DIR:-$HOME/nerves_systems}/o/brain}
artifact=$repo/.nerves/reusable-system-artifact
fw=${1:-$repo/examples/hello_kiosk/_build/brain_dev/nerves/images/hello_kiosk_brain.fw}
assets=${2:-$repo/o/pwsh6-fresh-baseline}
mkdir -p o/provisioning-debug || exit 1
out=$(mktemp -d "$repo/o/provisioning-debug/run.XXXXXXXX") || exit 1
exec > >(tee "$out/report.txt") 2>&1
fail=0; skip=0
section(){ printf '\n========== %s ==========\n' "$*"; }
check(){ local label=$1; shift; if "$@"; then echo "PASS: $label"; else echo "FAIL: $label"; fail=$((fail+1)); fi; }
missing(){ echo "SKIP: $*"; skip=$((skip+1)); }
have(){ command -v "$1" >/dev/null 2>&1; }
section 'Environment'
printf 'Repository: %s\nBuild: %s\nArtifact: %s\nFirmware: %s\nAssets: %s\nOutput: %s\n' "$repo" "$build" "$artifact" "$fw" "$assets" "$out"
cat /etc/os-release; uname -a; git rev-parse HEAD; git status --short
for cmd in fwup mkfs.fat fsck.fat mcopy mdir sfdisk fdisk blkid e2fsck debugfs fw_printenv python3 unzip sha256sum fakeroot gcc make erl elixir mix just mise; do
 if have "$cmd"; then printf 'FOUND %s: %s\n' "$cmd" "$(command -v "$cmd")"; else echo "MISSING: $cmd"; fi
done
for cmd in fwup elixir mix just; do if have "$cmd"; then "$cmd" --version; fi; done
if have mise; then mise current; fi
for key in MIX_TARGET MIX_ENV NERVES_SYSTEM NERVES_TOOLCHAIN NERVES_SYSTEM_BRAIN_BUILD_DIR BRAIN_BOOT_DIR NERVES_SYSTEMS_DIR; do printf '%s=%s\n' "$key" "${!key-<unset>}"; done
if have lsusb; then lsusb; lsusb -t; fi
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINTS,MODEL
section 'Source and upstream assembly'
for f in .tool-versions mix.lock lib/nerves_system_brain/platform.ex deps/nerves_system_br/mksystem.sh post-build.sh nerves_defconfig fwup.conf fwup_include/provisioning.conf; do
 echo "--- $f"; if [[ -f $f ]]; then cat "$f"; else missing "$f"; fi
done
if have just; then for task in local-setup local-build local-env firmware; do just --show "$task"; done; fi
section 'Buildroot and reusable artifact'
for d in "$build/images" "$artifact" "$artifact/images" "$artifact/scripts" "$artifact/boot" "$build/images/fwup_include"; do ls -lah "$d" || missing "$d"; done
for f in .config images/rootfs.squashfs images/rootfs.ext4 images/rootfs.tar images/fwup_include/provisioning.conf; do check "Buildroot $f" test -s "$build/$f"; done
if [[ -f $build/.config ]]; then grep -E '^BR2_ROOTFS_POST_|^BR2_TARGET_ROOTFS_|^BR2_PACKAGE_ERLANG' "$build/.config"; fi
check 'artifact fwup.conf matches source' cmp -s fwup.conf "$artifact/images/fwup.conf"
check 'artifact rootfs matches Buildroot' cmp -s "$build/images/rootfs.squashfs" "$artifact/images/rootfs.squashfs"
section 'Firmware archive'
if [[ ! -s $fw ]] || ! have fwup || ! have unzip; then echo 'Cannot inspect firmware: missing file or tool'; exit 1; fi
check 'fwup archive verification' fwup -V -i "$fw"
check 'ZIP integrity' unzip -tq "$fw"
unzip -l "$fw"; fwup -l -i "$fw"
mkdir "$out/resources" "$out/boot"
resources=(edsh6exe.bin zImage imx28-pwsh6.dtb imx28-pwsh6-host.dtb imx28-pwsh6-peripheral.dtb uEnv.a.txt uEnv.b.txt uEnv.auto-a.txt uEnv.auto-b.txt)
for name in "${resources[@]}"; do
 entry=$name; [[ $name == uEnv* ]] && entry=${name,,}; entry=${entry/uenv.auto-/uenv-auto-}; entry=${entry/uenv./uenv-}
 # Extract separately so status messages never contaminate binary data.
 if ! unzip -p "$fw" "data/brain-$entry" > "$out/resources/$name"; then echo "FAIL: extract $name"; fail=$((fail+1)); continue; fi
 ref=$assets/$name
 [[ $name == uEnv* ]] && ref=$repo/boot/$name
 [[ $name == imx28-pwsh6-host.dtb ]] && ref=$assets/imx28-pwsh6.dtb
 if [[ -f $ref ]]; then check "firmware $name matches reference" cmp -s "$ref" "$out/resources/$name"; else missing "reference $ref"; fi
 sha256sum "$out/resources/$name"
done
section 'Fresh regular-file disk image'
img=$out/fresh-install.img
# Match the actual spare card capacity by default; sparse file, no device paths.
size=${BRAIN_DIAG_IMAGE_BYTES:-15978201088}
if [[ ! $size =~ ^[0-9]+$ ]] || (( size < 874512384 || size % 512 != 0 )); then echo 'Invalid image size'; exit 1; fi
truncate -s "$size" "$img" || exit 1
[[ -f $img && ! -L $img ]] || exit 1
if ! fwup -a -i "$fw" -d "$img" -t complete; then echo 'FAIL: complete task'; exit 1; fi
ls -lh "$img"; du -h "$img"; fdisk -l "$img"
if have python3; then
 check 'MBR layout and signatures' python3 - "$img" <<'PY'
import struct,sys,os
p=sys.argv[1]
with open(p,'rb') as f:
 m=f.read(512)
 assert m[510:]==b'\x55\xaa', 'missing MBR signature'
 expected=[(128,12,2048,131072),(0,131,133120,524288),(0,131,657408,524288),(0,131,1181696,os.path.getsize(p)//512-1181696)]
 for i,e in enumerate(expected):
  status,_,typ,_,start,count=struct.unpack_from('<B3sB3sII',m,446+16*i)
  print(i+1,status,hex(typ),start,count)
  assert (status,typ,start,count)==e, (i+1,e)
PY
else missing python3; fi
check 'extract FAT partition' dd if="$img" of="$out/boot.fat" bs=512 skip=2048 count=131072 status=none
if have fsck.fat; then check 'FAT read-only check' fsck.fat -vn "$out/boot.fat"; else missing fsck.fat; fi
if have mcopy && have mdir; then
 mdir -i "$out/boot.fat" ::
 for name in "${resources[@]}" uEnv.txt; do
  check "extract FAT $name" mcopy -i "$out/boot.fat" "::$name" "$out/boot/$name"
  ref=$out/resources/$name; [[ $name == uEnv.txt ]] && ref=$out/resources/uEnv.auto-a.txt
  check "FAT $name matches firmware" cmp -s "$ref" "$out/boot/$name"
 done
 cat "$out/boot/uEnv.txt"
else missing 'mtools: FAT file comparisons'; fi
section 'Rootfs slot A'
check 'extract rootfs resource' bash -c 'unzip -p "$1" data/rootfs.img > "$2"' _ "$fw" "$out/rootfs-resource.img"
check 'extract slot A' dd if="$img" of="$out/rootfs-a.img" bs=512 skip=133120 count=524288 status=none
if [[ -s $out/rootfs-resource.img ]]; then check 'slot A matches firmware payload' cmp -n "$(stat -c %s "$out/rootfs-resource.img")" "$out/rootfs-resource.img" "$out/rootfs-a.img"; fi
if have blkid; then blkid -p "$out/rootfs-a.img"; fi
if have e2fsck; then check 'slot A ext4 read-only check' e2fsck -fn "$out/rootfs-a.img"; else missing e2fsck; fi
if have debugfs; then debugfs -R 'ls -l /' "$out/rootfs-a.img"; debugfs -R 'ls -l /srv/erlang' "$out/rootfs-a.img"; fi
section 'Boot metadata (regular image only)'
if have fw_printenv; then
 printf '%s 0x2000 0x2000\n' "$img" > "$out/fw-env.config"
 printf '%s 0x4000 0x4000\n' "$img" > "$out/boot-state.config"
 check 'firmware metadata readable' fw_printenv -c "$out/fw-env.config" nerves_fw_active brain_app_partition_state
 check 'boot state readable' fw_printenv -c "$out/boot-state.config" brain_boot_state
else missing fw_printenv; fi
section 'USB NCM task'
if check 'usb_ncm on image' fwup -a -i "$fw" -d "$img" -t usb_ncm; then
 if have mcopy; then check 'extract active NCM DTB' mcopy -i "$img@@1048576" ::imx28-pwsh6.dtb "$out/ncm.dtb"; check 'NCM DTB matches peripheral resource' cmp -s "$out/ncm.dtb" "$out/resources/imx28-pwsh6-peripheral.dtb"; fi
fi
section 'Summary'
printf 'Failed checks: %s\nSkipped checks: %s\nReport: %s/report.txt\nImage (NCM if task succeeded): %s\n' "$fail" "$skip" "$out" "$img"
echo 'No physical media written. Hardware boot remains unverified.'
(( fail == 0 && skip == 0 ))
