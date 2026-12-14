#!/bin/sh
# The package manager's seam (pkg.sh, pkg-update.sh, pkg.tcl; tests/pkg-seam.sh): kit is its one backend.
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v bash >/dev/null 2>&1 || { echo "  skip package seam (no bash)"; exit 0; }
command -v tclsh8.6 >/dev/null 2>&1 || { echo "  skip package seam (no tclsh8.6)"; exit 0; }
bash tests/pkg-seam.sh
