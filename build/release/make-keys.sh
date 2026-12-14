#!/bin/sh
# make-keys.sh DIR - Ribbon's release keys, once (docs/KIT-TRUST.md §5, "once"; decision 209):
#   DIR/ribbon-root.key, .pub    the root: password-encrypted; signs the key list only. It leaves this machine for the
#                                owner's keeping (two copies, apart) with DIR/root-password.txt, and is then deleted here
#   DIR/ribbon-system-YEAR.*     signs system kits    (unencrypted, as KIT-TRUST's online keys are; kept where the
#   DIR/ribbon-index-YEAR.*      signs the index       publishing runs: the private R2 bucket, docs/UPDATES.md, and
#   DIR/ribbon-app-YEAR.*        signs app kits        the index key also as the refresh Worker's secret)
#   DIR/trusted-keys, .minisig   the root-signed list of those keys, repository org.ribbon.main: what every Ribbon
#                                system trusts (srcpkgs/ribbon-kit/files/etc/kit/)
# The password is random (40 characters) and is never printed: it is written to DIR/root-password.txt.
# Lifetimes: the online keys and the list's signature last KEYS_FOR (2y), not KIT-TRUST's 180 days and yearly re-signing:
# one owner, and a lapsed list stops every update (decision 209). Renew before then: docs/UPDATES.md, "Renewing the keys".
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
die() { echo "make-keys: $*" >&2; exit 1; }
[ $# -eq 1 ] || die "usage: make-keys.sh DIR"
D=$1; KT=$ROOT/kit/kittrust; FOR=${KEYS_FOR:-2y}; Y=$(date -u +%Y)
TCLSH=$(command -v tclsh || command -v tclsh8.6) || die "no tclsh"
command -v minisign >/dev/null || die "no minisign"
umask 077
mkdir -p "$D"
{ [ ! -e "$D/ribbon-root.key" ] && [ ! -e "$D/trusted-keys" ]; } || die "$D already holds keys; nothing was changed"
k() { "$TCLSH" "$KT/kitkey" "$@"; }
pw=$(head -c 48 /dev/urandom | base64 | tr -dc 'A-Za-z0-9' | cut -c1-40)
[ ${#pw} -eq 40 ] || die "could not make a password"
printf '%s\n' "$pw" > "$D/root-password.txt"
printf '%s\n%s\n' "$pw" "$pw" | k gen -root -dir "$D" ribbon-root >/dev/null 2>&1 || die "the root key was not made"
for r in system index app; do k gen -nopass -dir "$D" "ribbon-$r-$Y" < /dev/null >/dev/null 2>&1 || die "the $r key was not made"; done
L=$D/trusted-keys
k init -repository org.ribbon.main -root "$D/ribbon-root.pub" "$L" >/dev/null
k add -role system -for "$FOR" -name "Ribbon system $Y" "$L" "$D/ribbon-system-$Y.pub" >/dev/null
k add -role index -for "$FOR" -name "Ribbon index $Y" "$L" "$D/ribbon-index-$Y.pub" >/dev/null
k add -role app -for "$FOR" -name "Ribbon apps $Y" "$L" "$D/ribbon-app-$Y.pub" >/dev/null
printf '%s\n' "$pw" | k sign -key "$D/ribbon-root.key" -expires "$FOR" "$L" >/dev/null 2>&1 || die "the root could not sign the key list"
k check "$L" >/dev/null || die "the signed key list does not check"
# the root's password works, and a wrong one does not (the key is really encrypted)
echo x > "$D/.t"
printf '%s\n' "$pw" | minisign -S -s "$D/ribbon-root.key" -m "$D/.t" -x "$D/.t.sig" >/dev/null 2>&1 || die "the root key does not open with its password"
if printf 'wrong\n' | minisign -S -s "$D/ribbon-root.key" -m "$D/.t" -x "$D/.t.sig2" >/dev/null 2>&1; then die "the root key opens without its password"; fi
rm -f "$D/.t" "$D/.t.sig" "$D/.t.sig2"
echo "make-keys: $D: root $(sed -n 2p "$D/ribbon-root.pub" | cut -c1-12)…, system, index and app keys for $FOR; trusted-keys signed"
k show "$L"
