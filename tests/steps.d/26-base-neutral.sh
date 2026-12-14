#!/bin/sh
# What was the Void base's, gone (tests/base-neutral.sh): no package-manager wrapper, no `base` directive in make
# install and its record on the target, the kernel hook (boot menu, restart flag) without kernel.d, the console keymap
# from /etc/vconsole.conf. The seam's own parts are in tests/pkg-seam.sh (26-pkg-seam).
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v bash >/dev/null 2>&1 || { echo "  skip base-neutral pieces (no bash)"; exit 0; }
bash tests/base-neutral.sh
