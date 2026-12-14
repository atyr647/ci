#!/bin/sh
# base-files' stage (recipes/base-files/recipe), run into a scratch folder: the links the system's own tools read.
# /etc/mtab: snapper opens only /etc/mtab (Snapper.cc, detectFstype), so without it postinstall's btrfs snapshot
# setup failed on every install (12 Dec: "setmntent failed", no root config, no "Fresh install" snapshot).
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v bash >/dev/null 2>&1 || { echo "  skip base-files' stage (no bash)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir "$T/dest"
if ! RECIPE=$PWD/recipes/base-files DESTDIR=$T/dest bash -c '. "$RECIPE/recipe" && set -e && stage' > "$T/log" 2>&1; then
	sed 's/^/    /' "$T/log"; echo "  FAIL base-files' stage did not run"; exit 1
fi
rc=0
link() {
	if [ "$(readlink "$T/dest/$1")" = "$2" ]; then echo "  ok   base-files: /$1 -> $2"
	else echo "  FAIL base-files: /$1 is '$(readlink "$T/dest/$1" 2>&1)', not a link to $2"; rc=1; fi
}
link etc/mtab ../proc/self/mounts
link etc/os-release ../usr/lib/os-release
link var/run ../run
link var/lock ../run/lock
# the link resolves to a mount table the way the installed system sees it (/ is the stage's root)
mkdir -p "$T/dest/proc/self" && printf '/dev/vda2 / btrfs rw 0 0\n' > "$T/dest/proc/self/mounts"
if grep -q ' / btrfs ' "$T/dest/etc/mtab" 2>/dev/null; then echo "  ok   base-files: /etc/mtab reads as the mount table"
else echo "  FAIL base-files: /etc/mtab does not lead to /proc/self/mounts"; rc=1; fi
exit $rc
