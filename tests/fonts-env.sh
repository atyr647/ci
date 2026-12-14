# fonts-env.sh - sourced (from the source tree's root) before a test starts wish: Ribbon's font names
# (shell/fonts.conf: "Ribbon Inter 600", "Ribbon Space Grotesk 700", "Ribbon Mono", ...) for the whole run.
# shell/text.tcl points FONTCONFIG_FILE at them itself when the system lacks
# /etc/fonts/conf.d/30-ribbon-fonts.conf, but that only takes effect if fontconfig hasn't read its
# configuration yet: Tk 8.6 reads it at the first font a script opens, Tk 9 already while wish starts, before
# the script runs, so under Tk 9 every Ribbon family fell back to the default face. Here text.tcl writes the
# same file and this shell exports it, so wish has it from its first line. tests/run.sh sources this; to
# run one step by hand under Tk 9: . tests/fonts-env.sh; sh tests/steps.d/STEP.sh
# shellcheck shell=sh disable=SC2016
if [ ! -e /etc/fonts/conf.d/30-ribbon-fonts.conf ] && [ -z "${RIBBON_FONTS_CONF:-}" ] && command -v tclsh8.6 >/dev/null 2>&1; then
	_rf=$(printf '%s\n' 'source -encoding utf-8 srcpkgs/ribbon-desktop/files/shell/text.tcl' \
		'if {[info exists env(RIBBON_FONTS_CONF)]} { puts $env(RIBBON_FONTS_CONF) }' | tclsh8.6 2>/dev/null)
	if [ -n "$_rf" ] && [ -f "$_rf" ]; then
		RIBBON_FONTS_CONF=$_rf; FONTCONFIG_FILE=$_rf; export RIBBON_FONTS_CONF FONTCONFIG_FILE
	fi
	unset _rf
fi
