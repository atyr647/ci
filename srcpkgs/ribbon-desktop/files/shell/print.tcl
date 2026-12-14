# print.tcl - print::open FILE TITLE / print::text TEXT TITLE: the Print window (apps/print, ribbon-print) for an app's ⋯
# menu (decision 172). A text that is not a file yet (a buffer, a note) is written to a file of its own in
# $XDG_RUNTIME_DIR/ribbon-print first, which only this account can read and which logging out clears.
# Tests: RIBBON_PRINT_CMD in place of ribbon-print.
namespace eval print {}
proc print::cmd {} { expr {[info exists ::env(RIBBON_PRINT_CMD)] && $::env(RIBBON_PRINT_CMD) ne "" ? $::env(RIBBON_PRINT_CMD) : "ribbon-print"} }
proc print::open {file title} {
	if {[catch {exec [print::cmd] $file $title &} err]} { puts stderr "print: $err"; return 0 }
	return 1
}
proc print::text {text title} {
	set rt [expr {[info exists ::env(XDG_RUNTIME_DIR)] && $::env(XDG_RUNTIME_DIR) ne "" ? $::env(XDG_RUNTIME_DIR) : "/tmp"}]
	set dir [file join $rt ribbon-print]
	if {[catch {file mkdir $dir; file attributes $dir -permissions 0700}]} { return 0 }
	set f [file join $dir "[pid]-[clock milliseconds].txt"]
	if {[catch {::open $f {WRONLY CREAT EXCL} 0600} fh]} { return 0 }
	fconfigure $fh -encoding utf-8 -translation lf
	puts -nonewline $fh $text
	close $fh
	print::open $f $title
}
