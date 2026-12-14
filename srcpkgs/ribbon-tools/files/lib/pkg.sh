#!/bin/bash
# /usr/lib/ribbon/pkg.sh - the one place Ribbon's tools talk to the base's
# package manager (bash). Sourced by common.sh, so every tool has it; run as
# a command it answers the installer's questions (pkg.tcl):
#
#   pkg.sh backend | map [ID...] | installed | missing ID... | locales | keymap [KEYMAP]
#
# The tools name packages by Ribbon's own neutral ids (mesa, firmware-amd,
# broadcom-wl, steam, ...). A backend's name map, pkg-names.<backend> next to
# this file, turns an id into its package names; an id the map does not have
# is the package's own name (the kit backend has no map: ids are kit names).
#
# The one backend is kit: the system's packages are system kits (docs/SYSTEM-
# UPDATES.md), put in by kitd. Without kit there is no package manager:
# installs fail with a message, nothing is removed. RIBBON_PKG_BACKEND picks
# kit or none by hand; any other value is none.
#
# Ribbon's own packages put down by make install (build/install/install.sh)
# are known on any root by the record that install leaves on the system,
# /var/lib/ribbon/installed/PACKAGE.files: an id that pkg-names.ribbon names
# (installer -> ribbon-installer) with such a record is installed, and is
# removed by it, whatever the backend.
#
#   pkg_backend                  kit | none
#   pkg_name_map ID...           the backend's package names, one per line
#   pkg_query ID...              0: all installed, 1: not, 2: cannot tell
#   pkg_missing ID...            the ids that are not installed, one per line
#   pkg_install ID...            install (kit grab; kitd --root on a target)
#   pkg_remove ID...             remove those installed (kit toss)
#   pkg_locale_enable LOCALE     make LOCALE available (glibc's localedef)
#   pkg_locales                  the locales this system can generate
#   pkg_cache_dir                downloaded packages Ribbon may delete (empty:
#                                none; kitd removes the kits it fetched itself)
#   pkg_clean_cache              delete the downloaded packages
#   pkg_online_host              a host whose name resolving means "online"
#                                (the first of kit's repositories and mirrors)
#   pkg_console_keymap [KEYMAP]  the console keymap, in /etc/vconsole.conf.
#                                Without KEYMAP: print it (us when nothing says)
#
# Everything acts on RIBBON_ROOT when it is set (the installer's target):
# commands run chrooted there, files are read from there.

RIBBON_PKG_DIR=${RIBBON_PKG_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}
RIBBON_RECORDS=${RIBBON_RECORDS:-/var/lib/ribbon/installed}

_pkg_root() { printf '%s' "${RIBBON_ROOT:-}"; }

_pkg_run() { # command in the target root (as common.sh's in_root)
	if [ -n "${RIBBON_ROOT:-}" ]; then chroot "$RIBBON_ROOT" "$@"; else "$@"; fi
}

_pkg_has() { # a program in the target root
	if [ -n "${RIBBON_ROOT:-}" ]; then
		[ -x "$RIBBON_ROOT/usr/bin/$1" ] || [ -x "$RIBBON_ROOT/usr/sbin/$1" ] || [ -x "$RIBBON_ROOT/bin/$1" ]
	else
		command -v "$1" >/dev/null 2>&1
	fi
}

_pkg_say() { printf 'pkg: %s\n' "$*" >&2; }

# ---- Ribbon's own packages by make install's record -------------------------
_pkg_record() { # ID: the record of the Ribbon package ID names (pkg-names.ribbon), when it is on this root
	local p f
	p=$(awk -v id="$1" 'sub(/#.*/, "") >= 0 && $1 == id { print $2; exit }' "$RIBBON_PKG_DIR/pkg-names.ribbon" 2>/dev/null)
	[ -n "$p" ] || return 1
	f=$(_pkg_root)$RIBBON_RECORDS/$p.files
	[ -f "$f" ] || return 1
	printf '%s\n' "$f"
}

_pkg_unrecorded() { # ID...: those without a record, one per line
	local id
	for id; do _pkg_record "$id" >/dev/null || printf '%s\n' "$id"; done
}

# What the record lists goes: its files and links, then the directories it made that are empty now, deepest
# first, then the record itself. PAM lines it put into a file of the base stay (said).
_pkg_record_remove() { # RECORD
	local rec=$1 r p desktop=
	r=$(_pkg_root)
	while read -r k p; do
		case "$p" in /*) ;; *) continue ;; esac
		case "$p" in */../*|*/..) continue ;; esac
		case "$k" in
			f|l)
				if [ -L "$r$p" ] || [ -f "$r$p" ]; then rm -f -- "$r$p" || return 1; fi
				case "$p" in /usr/share/applications/*.desktop) desktop=1 ;; esac ;;
		esac
	done < "$rec"
	sed -n 's/^d \(\/.*\)/\1/p' "$rec" | awk '{ print length($0) " " $0 }' | sort -rn | cut -d' ' -f2- |
		while IFS= read -r p; do
			case "$p" in */../*|*/..) continue ;; esac
			rmdir -- "$r$p" 2>/dev/null || :
		done
	grep -q '^p ' "$rec" && _pkg_say "$(basename "$rec" .files): the lines it added to the base's PAM files stay"
	rm -f -- "$rec"
	rmdir -- "$r$RIBBON_RECORDS" 2>/dev/null || :
	# the applications' MIME cache loses what went, as the base's package manager's trigger would do
	if [ -n "$desktop" ] && _pkg_has update-desktop-database; then
		_pkg_run update-desktop-database -q /usr/share/applications || :
	fi
	return 0
}

pkg_backend() {
	if [ -n "${RIBBON_PKG_BACKEND:-}" ]; then
		case "$RIBBON_PKG_BACKEND" in kit) echo kit ;; *) echo none ;; esac
		return 0
	fi
	if _pkg_has kit; then echo kit; else echo none; fi
}

_pkg_unavailable() { # what a system without a package manager says; $1: installing | removing
	local what=$1; shift
	_pkg_say "this system has no package manager Ribbon can use; not ${what%ing}ed: $*"
	return 1
}

# The kit backend (system kits, docs/SYSTEM-UPDATES.md): the running system's packages are changed through kitd, as root,
# after polkit says yes (plain `kit VERB`: a kit's signed kind sends it to kitd, ribbon-kit's scope.tcl and kitdc.tcl). A
# target root (the installer's) has no bus to ask on: there kitd itself puts the kits in, `kitd --root ROOT VERB` (root
# runs it; no snapshot, no service touched; the /usr view stays mounted at ROOT/usr for the steps that follow).
# RIBBON_KITD names another kitd. An id is the kit's own name (there is no pkg-names.kit).
_pkg_kit_system() { # VERB NAME...
	local r kitd; r=$(_pkg_root)
	if [ -n "$r" ]; then
		kitd=${RIBBON_KITD:-/usr/lib/ribbon/kit/kitd}
		[ -x "$kitd" ] || { _pkg_say "no kitd here to put kits into $r; not done: kit $*"; return 1; }
		"$kitd" --root "$r" "$@"
		return
	fi
	kit "$1" --yes "${@:2}"
}

# The map's lines: ID NAME [NAME...]; # starts a comment.
pkg_name_map() {
	local map id
	map=$RIBBON_PKG_DIR/pkg-names.$(pkg_backend)
	for id; do
		if [ -r "$map" ] && awk -v id="$id" 'sub(/#.*/, "") >= 0 && $1 == id { for (i = 2; i <= NF; i++) print $i; f = 1 } END { exit !f }' "$map"; then
			:
		else
			printf '%s\n' "$id"
		fi
	done | awk 'NF && !seen[$0]++'
}

# The whole map, "ID NAME..." per line (pkg.tcl reads it once).
_pkg_map_all() {
	local map; map=$RIBBON_PKG_DIR/pkg-names.$(pkg_backend)
	[ -r "$map" ] || return 0
	sed 's/#.*//' "$map" | awk 'NF >= 2 { $1 = $1; print }'
}

# Installed package names, one per line: the backend's own list. kit's system kits are kitd's to know, so the
# seam lists none (pkg_query answers "cannot tell" for anything make install's records do not cover).
pkg_installed_names() { return 0; }

pkg_query() {
	local rest
	mapfile -t rest < <(_pkg_unrecorded "$@")
	[ ${#rest[@]} -gt 0 ] || return 0   # all of them Ribbon's own, by their records
	return 2
}

pkg_missing() { # what no record covers counts as missing: no backend lists what is installed
	_pkg_unrecorded "$@"
}

pkg_install() {
	[ $# -gt 0 ] || return 0
	case "$(pkg_backend)" in
		kit)
			local kn; mapfile -t kn < <(pkg_name_map "$@")
			_pkg_kit_system grab "${kn[@]}" ;;
		*) _pkg_unavailable installing "$@" ;;
	esac
}

pkg_remove() {
	[ $# -gt 0 ] || return 0
	local id rec rest=()
	for id; do
		if rec=$(_pkg_record "$id"); then _pkg_record_remove "$rec" || return 1; else rest+=("$id"); fi
	done
	[ ${#rest[@]} -gt 0 ] || return 0
	set -- "${rest[@]}"
	case "$(pkg_backend)" in
		kit)
			# kit toss of a kit that is not installed says so and succeeds; an essential one is refused
			local kt; mapfile -t kt < <(pkg_name_map "$@")
			_pkg_kit_system toss "${kt[@]}" ;;
		*) _pkg_unavailable removing "$@" ;;
	esac
}

# Locales: glibc's localedef makes them, from the list in glibc's SUPPORTED.
pkg_locales() {
	local r; r=$(_pkg_root)
	if [ -r "$r/usr/share/i18n/SUPPORTED" ]; then
		# "LOCALE CHARSET" (Debian's), or glibc's own form "LOCALE/CHARSET \" under SUPPORTED-LOCALES=\ (Arch's)
		awk '!/^#/ && NF && $1 !~ /=/ { n = $1; sub(/\/.*/, "", n); if (n != "\\") print n }' "$r/usr/share/i18n/SUPPORTED"
	fi
}

pkg_locale_enable() {
	local loc=$1 r; r=$(_pkg_root)
	local lang=${loc%%.*} cs=UTF-8
	case "$loc" in *.*) cs=${loc#*.}; cs=${cs%%@*} ;; esac
	case "$loc" in *@*) lang=$lang@${loc#*@} ;; esac
	_pkg_has localedef || { _pkg_say "no localedef to make $loc"; return 1; }
	# where a system of kits keeps its compiled locales (its glibc's complocaledir; /usr is read-only there)
	[ "$(pkg_backend)" = kit ] && mkdir -p "$r/var/lib/locale"
	_pkg_run localedef -i "$lang" -c -f "$cs" "$loc"
}

pkg_cache_dir() { :; }
pkg_clean_cache() { return 0; }

pkg_online_host() { # (tests: RIBBON_KIT_REPOS in place of ROOT/etc/kit/repos.d)
	case "$(pkg_backend)" in
		kit)
			cat "${RIBBON_KIT_REPOS:-$(_pkg_root)/etc/kit/repos.d}"/*.conf 2>/dev/null |
				sed -n 's#^[[:space:]]*\(url\|mirror\)[[:space:]]*=[[:space:]]*https\{0,1\}://\([^/:[:space:]]*\).*#\2#p' | head -n1 ;;
		*) : ;;
	esac
}

# KEY=VALUE files (vconsole.conf): VALUE of the last KEY line, without quotes
_pkg_conf_get() { # FILE KEY
	sed -n "s/^[[:space:]]*$2=[\"']\{0,1\}\([^\"'[:space:]]*\).*/\1/p" "$1" 2>/dev/null | tail -n1
}
_pkg_conf_set() { # FILE KEY VALUE QUOTE: KEY's line (a commented one too) becomes KEY=VALUE, or is added
	local f=$1 k=$2 v=$3 q=$4
	if [ -f "$f" ] && grep -q "^#\{0,1\}[[:space:]]*$k=" "$f"; then
		awk -v k="$k" -v line="$k=$q$v$q" '
			!done && $0 ~ "^#?[ \t]*" k "=" { print line; done = 1; next }
			$0 ~ "^[ \t]*" k "=" { next }
			{ print }' "$f" > "$f.ribbon-new" && cat "$f.ribbon-new" > "$f"
		rm -f "$f.ribbon-new"
	else
		printf '%s=%s%s%s\n' "$k" "$q" "$v" "$q" >> "$f"
	fi
}

pkg_console_keymap() {
	local r v; r=$(_pkg_root)
	if [ $# -eq 0 ]; then
		v=$(_pkg_conf_get "$r/etc/vconsole.conf" KEYMAP)
		printf '%s\n' "${v:-us}"
		return 0
	fi
	case "$1" in ''|*[!A-Za-z0-9._-]*) _pkg_say "not a console keymap: $1"; return 1 ;; esac
	mkdir -p "$r/etc" && _pkg_conf_set "$r/etc/vconsole.conf" KEYMAP "$1" ''
}

# Run as a command: the questions pkg.tcl asks.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
	case "${1:-}" in
		backend) pkg_backend ;;
		map) shift; if [ $# -eq 0 ]; then _pkg_map_all; else pkg_name_map "$@"; fi ;;
		installed) pkg_installed_names ;;
		missing) shift; pkg_missing "$@" ;;
		locales) pkg_locales ;;
		keymap) shift; pkg_console_keymap "$@" ;;
		*) echo "usage: $0 backend | map [ID...] | installed | missing ID... | locales | keymap [KEYMAP]" >&2; exit 2 ;;
	esac
fi
