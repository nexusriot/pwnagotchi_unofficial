#!/bin/bash -e

# ---------------------------------------------------------------------------
# Kernel sanity guard for nexmon.
#
# The brcmfmac-nexmon DKMS package in stage3/04-nexmon
# (brcmfmac-nexmon-dkms_6.12.2) only builds against the Linux 6.12 series.
# Newer kernels break the build (6.16+ removed del_timer_sync()/from_timer(),
# 6.18 changed the cfg80211 .set_wiphy_params/.set_tx_power/.get_tx_power op
# signatures). Linux 6.12 is what Raspberry Pi OS *Bookworm* ships; Trixie ships
# 6.18+. The base release is therefore pinned to Bookworm in two places:
#   - Makefile:   pi-gen is checked out at a *-raspios-bookworm-* tag (not master)
#   - config-*:   RELEASE="bookworm"
#
# This script does not change anything; it just fails early and clearly if that
# pinning is ever lost, instead of dying 40 lines deep in a DKMS compile log.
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
        echo "!!! [kernel-check] You are almost certainly building on Trixie instead of Bookworm." >&2
        echo "!!! [kernel-check] Fix:" >&2
        echo "!!!   - Makefile must checkout a pi-gen *bookworm* tag (PIGEN_TAG_32/PIGEN_TAG_64)," >&2
        echo "!!!   - config-* must set RELEASE=\"bookworm\"," >&2
        echo "!!!   then wipe WORK_DIR and rebuild from stage0." >&2
        exit 1
        ;;
esac
