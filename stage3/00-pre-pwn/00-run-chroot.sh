#!/bin/bash -e

# ---------------------------------------------------------------------------
# Kernel sanity guard for nexmon.
#
# The brcmfmac-nexmon DKMS package in stage3/04-nexmon
# (brcmfmac-nexmon-dkms_6.12.2) only builds against the Linux 6.12 series.
# Newer kernels break the build (6.16+ removed del_timer_sync()/from_timer(),
# 6.18 changed the cfg80211 .set_wiphy_params/.set_tx_power/.get_tx_power op
# signatures). The kernel must therefore stay on 6.12, which is arranged per arch:
#   - 32-bit: Raspberry Pi OS *Bookworm* (Makefile PIGEN_TAG_32 + config RELEASE),
#             whose rpi repo still ships a 6.12 kernel (linux-image-rpi-v7l).
#   - 64-bit: Raspberry Pi OS *Trixie* (PIGEN_TAG_64 + RELEASE="trixie"), but the
#             rpi Trixie repo floated to a 6.18 kernel, so the Makefile 64bit target
#             swaps in Debian's generic arm64 kernel (linux-image-arm64), which on
#             Trixie is 6.12 (Debian 13 LTS).
#
# This script does not change anything; it just fails early and clearly if a 6.12
# kernel did not end up installed (e.g. the rpi 6.18 kernel slipped back in),
# instead of dying 40 lines deep in a DKMS compile log.
# ---------------------------------------------------------------------------

NEXMON_SERIES="6.12"

kver="$(ls -1 /lib/modules 2>/dev/null | sort -V | tail -n1)"
echo "[kernel-check] installed kernel: ${kver:-<none>}"

case "$kver" in
    "${NEXMON_SERIES}".*)
        echo "[kernel-check] OK: kernel is in the nexmon-supported ${NEXMON_SERIES} series."
        ;;
    *)
        echo "!!! [kernel-check] kernel '${kver}' is NOT in the nexmon-supported ${NEXMON_SERIES} series." >&2
        echo "!!! [kernel-check] The wrong kernel got installed. Fix per arch:" >&2
        echo "!!!   32-bit: Makefile PIGEN_TAG_32 must be a *bookworm* tag and" >&2
        echo "!!!           config-32bit RELEASE=\"bookworm\" (rpi 6.12 kernel)." >&2
        echo "!!!   64-bit: Makefile PIGEN_TAG_64 a *trixie* tag, config-64bit" >&2
        echo "!!!           RELEASE=\"trixie\", and the 64bit target must rewrite" >&2
        echo "!!!           stage0/02-firmware/01-packages to linux-image-arm64" >&2
        echo "!!!           (Debian 6.12), not linux-image-rpi-v8 (6.18)." >&2
        echo "!!!   Then wipe WORK_DIR and rebuild from stage0." >&2
        exit 1
        ;;
esac
