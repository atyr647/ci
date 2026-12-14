#!/bin/sh
# the Cloudflare Worker that serves and refreshes the kit repository (build/release/worker): tests/release-worker.sh
cd "$(dirname "$0")/../.." || exit 1
exec sh tests/release-worker.sh
