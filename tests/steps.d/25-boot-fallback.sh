#!/bin/sh
# The boot try counter and snapshot fallback: the initramfs hook (dracut 90ribbon-snapshot), ribbon-snapshot's
# arm/pre/mark-good/retry and boot-watch (the ribbon-boot-ok service), on fake roots: tests/test-boot-fallback.sh.
# The real fallback (a QEMU boot with Tcl broken) was the recovery case of the ISO boot test, retired with Void (decision
# 231); a recovery boot of the kit image (build/kits/kit-image.sh) is still to be written.
set -u
cd "$(dirname "$0")/../.." || exit 1
if timeout -k 5 300 bash tests/test-boot-fallback.sh; then
	echo "  ok   boot fallback (tests/test-boot-fallback.sh)"
else
	echo "  FAIL boot fallback (tests/test-boot-fallback.sh)"; exit 1
fi
