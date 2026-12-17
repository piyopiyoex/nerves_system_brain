#!/bin/sh

set -eu

: "${TARGET_DIR:?Buildroot TARGET_DIR is required}"
: "${HOST_DIR:?Buildroot HOST_DIR is required}"
: "${NERVES_DEFCONFIG_DIR:?Buildroot NERVES_DEFCONFIG_DIR is required}"
: "${BINARIES_DIR:?Buildroot BINARIES_DIR is required}"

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
