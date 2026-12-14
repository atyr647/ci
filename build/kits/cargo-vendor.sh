#!/bin/sh
# cargo-vendor.sh - inside a recipe's build: the .crate sources kit-build put beside the program's source (from
# build/kits/cargo-crates.sh's lines, each checked against Cargo.lock's sha256) as a vendor directory, and Cargo told
# to take its crates from there alone (offline: no index, no network).
#
#   sh "$RECIPE/cargo-vendor.sh" [CRATES-DIR]       (CRATES-DIR: default .., where kit-build leaves them)
#
# A recipe links it (recipes/greetd/cargo-vendor.sh -> ../../build/kits/cargo-vendor.sh) and then runs
# `cargo build --release --frozen`.
set -eu
from=${1:-..}
mkdir -p vendor .cargo
n=0
for c in "$from"/*.crate; do
	[ -f "$c" ] || continue
	d=vendor/$(basename "$c" .crate)
	mkdir -p "$d"
	tar xzf "$c" -C "$d" --strip-components=1
	# Cargo checks a vendored crate by the sha256 of its .crate (Cargo.lock's), and its files against this list: none
	printf '{"files":{},"package":"%s"}\n' "$(sha256sum "$c" | cut -d' ' -f1)" > "$d/.cargo-checksum.json"
	n=$((n + 1))
done
cat > .cargo/config.toml <<CFG
[source.crates-io]
replace-with = "vendored"

[source.vendored]
directory = "vendor"

[net]
offline = true
CFG
echo "cargo-vendor: $n crates in vendor/"
