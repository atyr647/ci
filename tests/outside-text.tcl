# outside-text.tcl - text Ribbon didn't write that isn't UTF-8 (a Latin-1 .desktop entry, note, drive label, a
# %-escaped path): read as Tcl 8.6 reads it, on 8.6 and 9 alike, where Tcl 9's strict decoding would fail the read
# (and with it the launcher's whole scan of apps). Run by tests/steps.d/12-tcl9-names.sh: tclsh8.6 tests/outside-text.tcl
set repo [file dirname [file dirname [file normalize [info script]]]]
set D [file join $repo srcpkgs ribbon-desktop files]
set fails 0
proc check {what cond} { global fails; if {[uplevel #0 [list expr $cond]]} { puts "  ok   $what" } else { puts "  FAIL $what"; incr fails } }
set T [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] outside-text-[pid]]
file mkdir $T/data/applications $T/home
proc spit {f bytes} { set h [open $f wb]; puts -nonewline $h $bytes; close $h }

# the launcher: a Latin-1 entry is listed with its e-acute, and the UTF-8 entry after it still is
spit $T/data/applications/a-cafe.desktop "\[Desktop Entry\]\nType=Application\nName=Caf\xe9\nExec=true\n"
spit $T/data/applications/b-tea.desktop "\[Desktop Entry\]\nType=Application\nName=T\xc3\xa9\nExec=true\n"
set env(HOME) $T/home; set env(XDG_DATA_HOME) $T/home/.local/share; set env(XDG_DATA_DIRS) $T/data
namespace eval files {}
source -encoding utf-8 [file join $D shell apps.tcl]
check "the launcher's scan lists a Latin-1 entry and the one after it" {![catch apps::load] && \
	[lsort [lmap a $::apps::list { dict get $a name }]] eq [list "Caf\u00e9" "T\u00e9"]}

# the Inspector: a Latin-1 file's encoding is Unknown and its first line is read as Latin-1
namespace eval facts {}
source -encoding utf-8 [file join $D properties facts.tcl]
spit $T/latin1.txt "na\xefve\n"
check "the Inspector reads a Latin-1 file as Unknown, in Latin-1" {![catch {facts::text_info $::T/latin1.txt} ::d] && \
	[dict get $::d enc] eq "Unknown" && [lindex [dict get $::d head] 0] eq "na\u00efve"}

# Files: a drive label and a %-escaped path in bytes that aren't UTF-8
source -encoding utf-8 [file join $D shell files-drives.tcl]
check "a drive label that isn't UTF-8 is read" {![catch {files::ud_text "DISQUE \xc9T\xc9\0"} ::l] && $::l eq "DISQUE \u00c9T\u00c9"}

file delete -force $T
if {$fails} { puts "outside text: $fails failed"; exit 1 }
puts "outside text: all passed"
