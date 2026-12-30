#!/bin/sh

set -eu

: "${TARGET_DIR:?Buildroot TARGET_DIR is required}"
: "${HOST_DIR:?Buildroot HOST_DIR is required}"
: "${NERVES_DEFCONFIG_DIR:?Buildroot NERVES_DEFCONFIG_DIR is required}"
: "${BINARIES_DIR:?Buildroot BINARIES_DIR is required}"

# nerves_system_br は作業ディレクトリ名を使うため、配布する System 名に固定する。
sed -i 's/^NERVES_SYSTEM_NAME=.*/NERVES_SYSTEM_NAME=nerves_system_brain/' "$TARGET_DIR/usr/lib/os-release"

# Install the PW-SH6 RTC helper on the rootfs so it is available before p4 mounts.
mkdir -p "${TARGET_DIR}/usr/bin"
"${HOST_DIR}/bin/arm-linux-gcc" -Os -Wall -Wextra \
    "${NERVES_DEFCONFIG_DIR}/src/brain_rtc.c" -o "${TARGET_DIR}/usr/bin/brain-rtc"
"${HOST_DIR}/bin/arm-linux-gcc" -Os -Wall -Wextra \
    "${NERVES_DEFCONFIG_DIR}/src/brain_fsync_dir.c" -o "${TARGET_DIR}/usr/bin/brain-fsync-dir"

# BlueZ の pairing key は /var/lib/bluetooth に保存される。A/B rootfs は read-only で、
# p4 は erlinit 開始後に mount するため、実際の保存先を p4 に移す。
mkdir -p "${TARGET_DIR}/var/lib"
rm -rf "${TARGET_DIR}/var/lib/bluetooth"
ln -s /data/bluetooth "${TARGET_DIR}/var/lib/bluetooth"

# Build the runtime operations archive used by Nerves.Runtime.FwupOps.
mkdir -p "${TARGET_DIR}/usr/share/fwup"
NERVES_SYSTEM="${NERVES_DEFCONFIG_DIR}" "${HOST_DIR}/usr/bin/fwup" \
    -c \
    -f "${NERVES_DEFCONFIG_DIR}/fwup-ops.conf" \
    -o "${TARGET_DIR}/usr/share/fwup/ops.fw"
ln -sf ops.fw "${TARGET_DIR}/usr/share/fwup/revert.fw"

# Keep burn-time provisioning includes next to the generated fwup.conf in the
# portable System artifact.
rm -rf "${BINARIES_DIR}/fwup_include"
cp -R "${NERVES_DEFCONFIG_DIR}/fwup_include" "${BINARIES_DIR}/fwup_include"

# 標準 System archive が取り込む images に書き込み用のファイルを揃える。
boot_dir="${BINARIES_DIR}/brain-boot"
mkdir -p "$boot_dir"
for asset in edsh6exe.bin zImage imx28-pwsh6.dtb imx28-pwsh6-peripheral.dtb \
    uEnv.a.txt uEnv.b.txt uEnv.auto-a.txt uEnv.auto-b.txt; do
    source="${NERVES_DEFCONFIG_DIR}/boot/$asset"
    if [ ! -s "$source" ]; then
        printf 'Missing boot asset: %s (run tools/fetch_boot_assets.sh)\n' "$source" >&2
        exit 1
    fi
    install -m 0644 "$source" "$boot_dir/$asset"
done
install -m 0644 "${NERVES_DEFCONFIG_DIR}/fwup.conf" "${BINARIES_DIR}/fwup.conf"
