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
	{40 30 -fill #FF7A59 -alpha 0.18 -radius 4 -ring {#FF7A59 1}}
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

# rbn::box's options for Appearance's controls (-inset -shadow -fill "" -clear -under): the canvas
# items hold the pixels raster::box and the inset ring give in a photo. The items are read back
# into a photo (rectangles put, pieces copied: pre-blended, so opaque or clear) and compared.
canvas .k -width 400 -height 200
proc items_photo {cv w h bg} {
	set p [image create photo -width $w -height $h]
	if {[string match #* $bg]} { $p put $bg -to 0 0 $w $h } else { $p copy $bg }
	foreach i [$cv find all] {
		lassign [$cv coords $i] x0 y0 x1 y1
		set x0 [expr {round($x0)}]; set y0 [expr {round($y0)}]
		switch [$cv type $i] {
			rectangle { $p put [$cv itemcget $i -fill] -to $x0 $y0 [expr {round($x1)}] [expr {round($y1)}] }
			image { $p copy [$cv itemcget $i -image] -to $x0 $y0 -compositingrule overlay }
		}
	}
	return $p
}
proc photo_way {w h bg x y bw bh opts} {
	set p [image create photo -width $w -height $h]
	if {[string match #* $bg]} { $p put $bg -to 0 0 $w $h } else { $p copy $bg }
	set inset [expr {[dict exists $opts -inset] ? [dict get $opts -inset] : ""}]
	set opts [dict remove $opts -inset -clear]
	if {[dict get $opts -fill] ne ""} { raster::box $p $x $y $bw $bh {*}$opts }
	if {$inset ne ""} {
		lassign $inset ic iw ia
		if {$ia eq ""} { set ia 1 }
		raster::blit $p [rbn::inset_picture $bw $bh [dict get $opts -radius] $ic $iw $ia] 0 0 $bw $bh $x $y
	}
	return $p
}
# an underlay that is not one colour: a ramp
set ramp [image create photo -width 400 -height 200]
for {set i 0} {$i < 400} {incr i 8} { $ramp put [format #%02x%02x%02x [expr {20 + $i / 4}] 40 [expr {120 - $i / 4}]] -to $i 0 [expr {$i + 8}] 200 }
set same {}
foreach {bg x y bw bh opts} [list \
	#1D1C1B 20 20 160 38 {-fill #36302C -radius 10 -inset {#3B3835 1}} \
	#1D1C1B 20 20 90 38 {-fill #36302C -radius 10 -inset {#3B3835 1}} \
	#1D1C1B 20 20 160 38 {-fill #36302C -radius 10 -inset {#FF7A59 1.5}} \
	#1D1C1B 20 20 120 38 {-fill "" -radius 10 -inset {#3B3835 1}} \
	#1D1C1B 20 20 60 38 {-fill "" -radius 10 -inset {#3B3835 1}} \
	#2A2826 30 30 140 32 {-fill #36302C -radius 8 -shadow {1 2 0.3}} \
	#2A2826 30 30 70 32 {-fill #36302C -radius 8 -shadow {1 2 0.3}} \
	#FF7A59 20 20 38 22 {-fill #1A0F0B -radius 11 -clear 1} \
	$ramp 40 40 200 60 {-fill #36302C -radius 12 -shadow {1 3 0.35}} \
	$ramp 40 40 200 60 {-fill #36302C -radius 12 -inset {#3B3835 1}} \
	$ramp 40 40 200 60 {-fill "" -radius 12 -inset {#3B3835 1}} \
] {
	.k delete all
	set under [expr {[string match #* $bg] ? [list -on $bg] : [list -under [list $bg $x $y]]}]
	rbn::box .k $x $y $bw $bh {*}$opts {*}$under
	set a [items_photo .k 400 200 $bg]
	set b [photo_way 400 200 $bg $x $y $bw $bh $opts]
	if {[$a data] ne [$b data]} { lappend same "$bw x $bh $opts" }
	image delete $a $b
}
check "rbn::box -inset, -shadow, -fill \"\", -clear and -under: the photo drawing's pixels[expr {[llength $same] ? " (not: [join $same {; }])" : ""}]" \
	[expr {![llength $same]}]
destroy .k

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
