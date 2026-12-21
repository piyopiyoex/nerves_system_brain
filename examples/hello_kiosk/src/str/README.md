# PW-SH6 STR module

`strres.ko` restores PW-SH6 Linux after the Sharp bootloader resumes the SoC
from suspend-to-RAM. The source is hardware- and kernel-version-specific. Build
it only through `tools/build_boot_assets.sh`, which uses the repository's pinned
Linux revision and the same compiler as the experimental boot bundle.

The module defaults to `dry_run=1`. The Kiosk loader passes `dry_run=0` only
when `/root/str_enabled` exists, and registers the `mem` suspend operation. The
Kiosk enters STR only after a fresh LRADC read confirms that external 5V is
absent. A missing or unreadable power measurement keeps the existing shallow
standby path.

Do not copy this module to a device with another kernel. A/B firmware upload
does not update the shared kernel or DTB; a matching experimental boot bundle
must already be installed on the SD card. The source is not hardware-verified
by the host build.
