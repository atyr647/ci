# rbnalpha.tcl - checks for the rbnalpha Tk extension (tests/run.sh):
# its C picture equals raster.tcl's to the bit, its blur is a Gaussian, and
# the rbn:: windows and widgets work (under Xvfb: no compositor, so this
# checks the X side only). Prints "ok ..." / "FAIL ..."; exits 1 on a FAIL.
set here [file dirname [file normalize [info script]]]
set files [file join $here .. srcpkgs ribbon-desktop files]
lappend auto_path $files
package require rbnalpha
source -encoding utf-8 [file join $files shell raster.tcl]
set tmp [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] rbnalpha-test-[pid]]
file mkdir $tmp
rbn::init $tmp
set fails 0
proc check {what ok} {
	if {$ok} { puts "  ok   rbnalpha: $what" } else { puts "  FAIL rbnalpha: $what"; incr ::fails }
}
check "the C library is loaded" [rbn::native]

# the same pixels as raster.tcl's pure-Tcl rrect
rename ::rbnalpha::rrect ::rbnalpha::rrect_c
raster::init $tmp/tcl
set same 1
foreach spec {
	{89 38 -fill #1D1C1B -radius 12 -ring {#3B3835 1} -shadow {6 20 0.35 #000000}}
	{60 46 -fill #1D1C1B -radius {12 12 0 0} -ring {#3B3835 1 tlr}}
	{104 108 -fill #2A2826 -radius 10 -ring {#FF7A59 1.5}}
	{2 15 -fill #FF7A59 -radius 1 -offset {0 0.5}}
} {
	lassign [raster::rrect {*}$spec] a
	set b [image create photo]
	rbnalpha::rrect_c $b {*}$spec
	if {[$a data -format png] ne [$b data -format png]} { set same 0 }
}
rename ::rbnalpha::rrect_c ::rbnalpha::rrect
check "rrect draws raster.tcl's pixels, bit for bit" $same

# blur: a flat picture stays flat, a step becomes a smooth ramp
set p [image create photo -width 400 -height 100]
$p put #204060 -to 0 0 200 100
$p put #e0c0a0 -to 200 0 400 100
set q [image create photo]
set ms [expr {[lindex [time {rbn::blur $p $q 12 -dim 50} 1] 0] / 1000.0}]
lassign [$q get 5 50] r0 g0 b0
lassign [$q get 199 50] r1
lassign [$q get 230 50] r2
check "blur keeps a flat area and dims it (-dim 50: #204060 -> [format #%02x%02x%02x $r0 $g0 $b0])" \
	[expr {abs($r0 - 16) <= 1 && abs($g0 - 32) <= 1 && abs($b0 - 48) <= 1}]
check "blur makes a step a ramp ($r0 < $r1 < $r2, [format %.1f $ms] ms)" [expr {$r0 < $r1 && $r1 < $r2 && [image width $q] == 400}]

# windows: an ARGB popup with its shadow, its canvas cut to the box
if {[rbn::argb]} {
	set cv [rbn::surface .t -fill #1D1C1B]
	rbn::box $cv 10 10 100 30 -fill #36302C -radius 8 -on #1D1C1B
	rbn::popup .t 200 200 240 160 [list -fill #1D1C1B -radius 12 -ring {#3B3835 1} -shadow {18 40 0.45 #000000}]
	update
	check "a popup's window holds its box and shadow ([winfo width .t] x [winfo height .t])" \
		[expr {[winfo width .t] == 240 + 2 * 60 && [winfo height .t] == 160 + 42 + 78 && [winfo depth .t] == 32 && [winfo depth $cv] != 32}]
	check "its canvas sits on the box ([winfo x $cv],[winfo y $cv])" [expr {[winfo x $cv] == 60 && [winfo y $cv] == 42}]
	set st [rbnalpha::stats]
	rbn::popup .t 200 200 240 160 [list -fill #1D1C1B -radius 12 -ring {#3B3835 1} -shadow {18 40 0.45 #000000}]
	set cv2 [rbn::surface .u -fill #1D1C1B]
	rbn::popup .u 600 200 240 160 [list -fill #1D1C1B -radius 12 -ring {#3B3835 1} -shadow {18 40 0.45 #000000}]
	update
	set st2 [rbnalpha::stats]
	check "two popups of one look and size share one frame (frames [dict get $st2 frames], reused [dict get $st2 reused])" \
		[expr {[dict get $st2 frames] == [dict get $st frames] && [dict get $st2 reused] > [dict get $st reused]}]
	# a newly shown window's input region is set again and again while it is shown, not once at 40 ms (decision 199:
	# Xwayland and the compositor each wait for the other until something commits the surface; a new region does).
	# The waits are cut short here (the shell's: 0.04, 0.29, 1, 3, 10 s, then every 30 s).
	set ::sets {}
	rename ::rbnalpha::input ::rbnalpha::input_c
	proc ::rbnalpha::input {w args} { if {$w eq ".v"} { lappend ::sets [clock milliseconds] }; ::rbnalpha::input_c $w {*}$args }
	proc pending {} { llength [lmap id [after info] { if {[string match {*Reinput .v*} [lindex [after info $id] 0]]} { set id } else continue }] }
	set saved [expr {[info exists rbn::reinput_ms] ? $rbn::reinput_ms : ""}]
	set rbn::reinput_ms {20 20 20 60}
	rbn::surface .v -fill #1D1C1B
	set t0 [clock milliseconds]
	rbn::popup .v 200 500 240 120 [list -fill #1D1C1B -radius 12 -ring {#3B3835 1}]
	after 800 {set ::tick 1}; vwait ::tick
	set late [llength [lmap t $::sets { if {$t - $t0 >= 400} { set t } else continue }]]
	check "a shown window's input region is set again, and goes on being set ([llength $::sets] times, $late after 0.4 s)" \
		[expr {[llength $::sets] >= 8 && $late >= 4 && [pending] == 1}]
	# shown again: still one chain; hidden: it ends
	rbn::hide .v; update
	rbn::popup .v 200 500 240 120 [list -fill #1D1C1B -radius 12 -ring {#3B3835 1}]
	check "shown again, one is pending ([pending])" [expr {[pending] == 1}]
	rbn::hide .v; update
	after 150 {set ::tick 1}; vwait ::tick
	check "hidden, none is pending ([pending])" [expr {[pending] == 0}]
	# the first re-set before the map has come back (a lagging display: 12 Dec, the installed system's bar never
	# shown, its window not yet mapped at the first re-set): the chain goes on; the state asked for counts, not the
	# map seen. Xvfb maps at once, so here the map is not seen because rbn's winfo says so.
	rbn::surface .w -fill #1D1C1B
	proc ::rbn::winfo {args} { if {[lindex $args 0] eq "ismapped"} { return 0 }; ::winfo {*}$args }
	rbn::popup .w 600 500 240 120 [list -fill #1D1C1B -radius 12 -ring {#3B3835 1}]
	after 150 {set ::tick 1}; vwait ::tick
	set chained [llength [lmap id [after info] { if {[string match {*Reinput .w*} [lindex [after info $id] 0]]} { set id } else continue }]]
	rename ::rbn::winfo {}
	check "set again before the map is seen, the chain goes on ($chained pending)" [expr {$chained == 1}]
	rbn::hide .w; update
	after 100 {set ::tick 1}; vwait ::tick
	check "and ends when hidden" [expr {[llength [lmap id [after info] { if {[string match {*Reinput .w*} [lindex [after info $id] 0]]} { set id } else continue }]] == 0}]
	if {$saved ne ""} { set rbn::reinput_ms $saved }
	check "the shell's waits end in one every 30 s ($saved)" [expr {[lindex $saved end] == 30000 && [lindex $saved 0] == 40}]
	rename ::rbnalpha::input {}
	rename ::rbnalpha::input_c ::rbnalpha::input
} else {
	puts "  skip rbnalpha: windows (no 32-bit visual)"
}
file delete -force $tmp
exit [expr {$fails > 0}]
