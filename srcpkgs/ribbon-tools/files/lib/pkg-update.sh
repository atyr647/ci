#!/bin/bash
# /usr/lib/ribbon/pkg-update.sh - the package-manager seam's update part (bash),
# for ribbon-update. Sourced after pkg.sh (common.sh), whose pkg_backend,
# _pkg_root and _pkg_say it uses; a pkg.sh that already has these functions
# wins (ribbon-update sources this file only when pkg_upgrade is missing).
#
#   pkg_updates             what an update would change, without changing anything
#                           and without root: one line per package, fields split by |
#                             NAME|OLD|NEW|BYTES|ACTION|TAGS
#                           (OLD empty for a new package, BYTES the download,
#                           ACTION install | update, TAGS space-separated: restart).
#                           Exit 0: the list (maybe empty); 1: the check failed;
#                           2: nothing outside kit to list. The system's packages
#                           are system kits, which kit's own list has, so the kit
#                           backend always answers 2.
#   pkg_versions            the installed packages outside kit: NAME VERSION per line
#                           (none: kit's list has the system kits)
#   pkg_upgrade [-y]        the system's update: `kit check --yes` (kitd takes the
#                           snapshot, fetches, verifies and switches the system's
#                           kits; polkit asks)

pkg_updates() { return 2; }

pkg_versions() { return 0; }

pkg_upgrade() {
	case "$(pkg_backend)" in
		kit)
			# a target root has no kitd to ask: nothing to do there
			[ -z "$(_pkg_root)" ] || { _pkg_say "the system's packages are kits: they are updated on the running system"; return 0; }
			kit check --yes ;;
		*) _pkg_say "this system has no package manager Ribbon can use; the system's packages were not updated"; return 0 ;;
	esac
}
