#!/bin/sh
# Mail's passwords at login: greetd's kit ships its PAM file (recipes/greetd/files/greetd.pam) with gnome-keyring's
# lines in place, as a kit never edits another kit's file (decision 190): "auth optional pam_gnome_keyring.so" after
# the auth lines (unlocks the login keyring with the password typed), "session optional ... auto_start" after the
# session lines, each once and "-" (skipped where gnome-keyring is not installed), and the nopasswdlogin rule ahead
# of the password stack. Needs only sh/grep.
set -u
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok() { echo "  ok   $1"; }
fail() { echo "  FAIL $1"; fails=$((fails + 1)); }
G=recipes/greetd/files/greetd.pam
line() { grep -n -- "$1" "$G" | head -n 1 | cut -d: -f1; }
last() { grep -n -- "$1" "$G" | tail -n 1 | cut -d: -f1; }

a=$(line '^-auth  *optional  *pam_gnome_keyring.so$'); s=$(line '^-session  *optional  *pam_gnome_keyring.so auto_start$')
ai=$(last '^auth '); ac=$(line '^account '); si=$(last '^session ')
if [ -n "$a" ] && [ "$a" -gt "$ai" ] && [ "$a" -lt "$ac" ]; then
	ok "pam: -auth optional pam_gnome_keyring.so after the auth lines, ahead of account"
else fail "pam: the auth line (at ${a:-none}, auth lines end at $ai, account at $ac)"; fi
[ -n "$s" ] && [ "$s" -gt "$si" ] && ok "pam: -session optional pam_gnome_keyring.so auto_start after the session lines" ||
	fail "pam: the session line (at ${s:-none}, session lines end at $si)"
[ "$(grep -c 'pam_gnome_keyring' "$G")" = 2 ] && ok "pam: gnome-keyring's lines are there once each" ||
	fail "pam: pam_gnome_keyring is named $(grep -c 'pam_gnome_keyring' "$G") times"
np=$(line 'ingroup nopasswdlogin'); first=$(line '^auth  *include')
[ -n "$np" ] && [ "$np" -lt "$first" ] && ok "pam: the nopasswdlogin rule comes ahead of the password stack" ||
	fail "pam: nopasswdlogin rule at line ${np:-none}"
# the old route, a ribbon-desktop INSTALL script editing greetd's file on install, is gone with the xbps packages
[ ! -e srcpkgs/ribbon-desktop/INSTALL ] && ok "no INSTALL script edits greetd's PAM file" ||
	fail "srcpkgs/ribbon-desktop/INSTALL is back"

[ "$fails" -eq 0 ]
