#!/bin/sh
# cargo-crates.sh - a Rust program's crates as recipe sources, from its Cargo.lock.
#
#   build/kits/cargo-crates.sh CARGO.LOCK
#
# Prints two blocks to paste into the recipe, each line tab-indented: the crates' URLs on static.crates.io (the
# source="..." lines) and their sha256s (the sha256="..." lines), in the same order. Each checksum is the one
# Cargo.lock records, so a crate is held to the lock of a source that is itself checked. A package with no
# checksum (the program's own, or one from git) is left out; one from git is reported, as it has no release file.
# The recipe's build unpacks each .crate into a vendor directory (see recipes/greetd).
set -eu
[ $# -eq 1 ] && [ -f "$1" ] || { echo "usage: cargo-crates.sh CARGO.LOCK" >&2; exit 2; }
awk '
function flush() {
	if (name != "" && src ~ /^"registry\+https:\/\/github.com\/rust-lang\/crates.io-index"$/ && sum != "") {
		n++; url[n] = "https://static.crates.io/crates/" name "/" name "-" ver ".crate"; hash[n] = sum
	} else if (name != "" && src ~ /^"git\+/) {
		print "cargo-crates: " name " " ver " comes from git: no release file to check" > "/dev/stderr"; bad = 1
	}
	name = ""; ver = ""; src = ""; sum = ""
}
/^\[\[package\]\]/ { flush(); next }
/^name = /     { name = $3; gsub(/"/, "", name) }
/^version = /  { ver = $3; gsub(/"/, "", ver) }
/^source = /   { src = $3 }
/^checksum = / { sum = $3; gsub(/"/, "", sum) }
END {
	flush()
	for (i = 1; i <= n; i++) print "\t" url[i]
	print ""
	for (i = 1; i <= n; i++) print "\t" hash[i]
	exit bad
}' "$1"
