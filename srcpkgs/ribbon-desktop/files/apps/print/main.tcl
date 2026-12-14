# print/main.tcl - Print (ribbon-print FILE ?TITLE?): the small window Notes, the editor and the image viewer open from
# their ⋯ menus (decision 172). It lists the printers CUPS has (lpstat -e), the default one chosen (lpstat -d: the
# account's own default when it has one), the copies, and Print: `lp -d PRINTER -n COPIES -t TITLE -- FILE`, after which
# it says where the file went and closes. With no CUPS, or CUPS with no printer, it says so and offers Settings →
# Printers instead. Drawn with Appearance's ui.tcl in the theme's palette, as Ribbon's other small windows are.
#
# Layout (440 wide): the title at 28 (22 px) and the file's name under it (13 px, muted); the PRINTER block label at 92,
# its rows 40 tall from 114 (five at most; a sixth and more scroll with the wheel), the chosen one checked; a rule, the
# Copies row (48: − N +); the footer's buttons 38 tall, 20 from the foot and the right. Escape is Cancel, Return Print.
#
# Tests: RIBBON_PRINT_SCENE (a script sourced after the first draw; tests/print-scene.tcl); lpstat and lp are whatever
# PATH finds.

if {$tcl_platform(platform) eq "unix"} { encoding system utf-8 }
set appdir [file dirname [file normalize [info script]]]
proc find_dir {name file} {
	global appdir
	foreach d [list [file join $appdir .. .. $name] /usr/lib/ribbon/$name] {
		if {[file exists [file join $d $file]]} { return [file normalize $d] }
	}
	puts stderr "ribbon-print: $name/$file was not found"; exit 1
}
set shelldir [find_dir shell raster.tcl]
set appearancedir [find_dir appearance ui.tcl]
foreach d [list /usr/lib/ribbon [file dirname $shelldir]] { if {$d ni $auto_path} { lappend auto_path $d } }
catch {package require rbnalpha}
foreach f {text raster theme} { source -encoding utf-8 [file join $shelldir $f.tcl] }
namespace eval page {}
source -encoding utf-8 [file join $appearancedir ui.tcl]
# ui.tcl's hooks into the app that hosts it: a press outside a field, and a redraw
proc page::clicked_outside {} {}
proc page::draw {} { prt::draw }

namespace eval prt {
	variable win .p
	variable file ""
	variable title ""
	variable printers {}    ;# {name label} in lpstat's order
	variable sel ""         ;# the printer chosen
	variable copies 1
	variable top 0          ;# the list's scroll, in rows
	variable cups 1         ;# lpstat answered
	variable state ready    ;# ready | sending | sent | failed
	variable said ""        ;# what happened (sent: where; failed: lp's own words)
	variable W 440
	variable SHOWN 5
}

# CUPS's printers: {name label}, and the default. A queue's name with its underscores as spaces is its label.
proc prt::read_cups {} {
	variable printers; variable sel; variable cups
	set printers {}
	if {[catch {exec lpstat -e 2>/dev/null} out]} { set cups 0; return }
	foreach n [split [string trim $out] \n] {
		set n [string trim $n]
		if {$n ne ""} { lappend printers [list $n [string map {_ { }} $n]] }
	}
	set def ""
	if {![catch {exec lpstat -d 2>/dev/null} d]} { regexp {destination:\s*(\S+)} $d -> def }
	set names [lmap p $printers {lindex $p 0}]
	set sel [expr {$def in $names ? $def : [lindex $names 0]}]
}

proc prt::height {} {
	variable printers; variable cups; variable SHOWN
	if {!$cups || ![llength $printers]} { return 196 }
	expr {114 + 40 * min([llength $printers], $SHOWN) + 1 + 48 + 20 + 38 + 20}
}

proc prt::draw {} {
	variable W; variable file; variable printers; variable sel; variable copies; variable cups; variable state
	variable said; variable top; variable SHOWN
	set ::ui::H [height]
	ui::begin [list print $W $::ui::H] {ui::box 0 0 $::prt::W $::ui::H -fill $::ui::c(bar) -radius 0}
	array set c [array get ::ui::c]
	ui::text 24 18 Print sg22 $c(fg) w -0.44
	ui::text 24 52 [prt::clip $::prt::title [expr {$W - 48}]] i13 $c(muted)
	set H $::ui::H
	if {!$cups || ![llength $printers]} {
		ui::text 24 96 [expr {$cups ? "There is no printer yet." : "Printing is not set up on this computer."}] i13 $c(fg)
		ui::text 24 118 "Settings → Printers adds one." i13 $c(muted)
		set bw [ui::button_w Printers… primary]
		ui::button prt-settings [expr {$W - 20 - $bw}] [expr {$H - 58}] Printers… primary prt::settings
		set cw [ui::button_w Cancel ghost]
		ui::button prt-cancel [expr {$W - 20 - $bw - 12 - $cw}] [expr {$H - 58}] Cancel ghost prt::cancel
		ui::finish
		return
	}
	ui::text 24 [ui::lh 92 i11s 16] PRINTER i11s $c(muted) w 1.32
	set y 114
	set n [llength $printers]
	foreach p [lrange $printers $top [expr {$top + $SHOWN - 1}]] {
		lassign $p name label
		set on [expr {$name eq $sel}]
		if {$on} { ui::box 16 $y [expr {$W - 32}] 40 -fill $c(field) -radius 8 }
		ui::text 28 [ui::lh $y [expr {$on ? "i13s" : "i13"}] 40] [prt::clip $label [expr {$W - 100}]] [expr {$on ? "i13s" : "i13"}] $c(fg)
		if {$on} { ui::icon check 14 $c(accent) [expr {$W - 28 - 14}] [expr {$y + 13}] 2.4 }
		ui::hit 16 $y [expr {$W - 32}] 40 [list apply {{n x y} { prt::choose $n }} $name]
		incr y 40
	}
	if {$n > $SHOWN} { ui::wheel 16 114 [expr {$W - 32}] [expr {40 * $SHOWN}] prt::scroll }
	ui::hline 24 [expr {$W - 24}] $y $c(border)
	incr y 1
	ui::text 24 [ui::lh $y i13 48] Copies i13 $c(fg)
	set cx [expr {$W - 24 - 112}]
	ui::box $cx [expr {$y + 8}] 112 32 -fill $c(field) -radius 8
	ui::text [expr {$cx + 18}] [ui::lh [expr {$y + 8}] i14 32] − i14 [expr {$copies > 1 ? $c(fg) : $c(muted)}] center
	ui::text [expr {$cx + 56}] [ui::lh [expr {$y + 8}] i13s 32] $copies i13s $c(fg) center 0 {} 1
	ui::text [expr {$cx + 94}] [ui::lh [expr {$y + 8}] i14 32] + i14 [expr {$copies < 99 ? $c(fg) : $c(muted)}] center
	ui::hit $cx [expr {$y + 8}] 36 32 [list apply {{x y} { prt::step -1 }}]
	ui::hit [expr {$cx + 76}] [expr {$y + 8}] 36 32 [list apply {{x y} { prt::step 1 }}]
	# the footer: what happened on the left, the buttons on the right
	set by [expr {$H - 58}]
	set pw [ui::button_w Print primary]
	set cw [ui::button_w Cancel ghost]
	switch -- $state {
		sending { ui::text 24 [ui::lh $by i13 38] Sending… i13 $c(muted) }
		sent - failed { ui::text 24 [ui::lh $by i13 38] [prt::clip $said [expr {$W - 24 - $pw - 12 - $cw - 32}]] i13 $c(muted) }
	}
	if {$state ni {sending sent}} {
		ui::button prt-print [expr {$W - 20 - $pw}] $by Print primary prt::print
		ui::button prt-cancel [expr {$W - 20 - $pw - 12 - $cw}] $by Cancel ghost prt::cancel
	}
	ui::finish
}

proc prt::clip {text w {f i13}} {
	if {[ui::measure $f $text] <= $w} { return $text }
	while {$text ne "" && [ui::measure $f "$text…"] > $w} { set text [string range $text 0 end-1] }
	return "$text…"
}
proc prt::choose {name} { variable sel $name; variable state; if {$state eq "failed"} { set state ready }; prt::draw }
proc prt::step {d} { variable copies; set copies [expr {max(1, min(99, $copies + $d))}]; prt::draw }
proc prt::scroll {d} {
	variable top; variable printers; variable SHOWN
	set top [expr {max(0, min([llength $printers] - $SHOWN, $top + $d))}]
	prt::draw
}
proc prt::cancel {} { exit 0 }
proc prt::settings {} { catch {exec ribbon-settings printers &}; exit 0 }

# Print: lp in the background (a slow scheduler does not freeze the window); its answer says where the file went.
proc prt::print {} {
	variable state; variable sel; variable copies; variable file; variable title; variable said
	if {$state eq "sending" || $sel eq ""} return
	set state sending
	prt::draw
	if {[catch {open "|[list lp -d $sel -n $copies -t $title -- $file] 2>@1" r} ch]} {
		set state failed; set said "lp did not start"; prt::draw; return
	}
	fconfigure $ch -blocking 0
	set ::prt::out ""
	fileevent $ch readable [list prt::lp_read $ch]
}
proc prt::lp_read {ch} {
	variable state; variable said; variable sel; variable printers
	append ::prt::out [read $ch]
	if {![eof $ch]} return
	fconfigure $ch -blocking 1
	if {[catch {close $ch}]} {
		set l [lindex [split [string trim $::prt::out] \n] end]
		regsub {^lp: } $l {} l
		set state failed; set said [expr {$l eq "" ? "It was not printed" : $l}]
	} else {
		set label [lindex [lsearch -inline -index 0 $printers $sel] 1]
		set state sent; set said "Sent to $label"
		after 1200 prt::cancel
	}
	prt::draw
}

proc prt::key {sym} {
	switch -- $sym {
		Escape { prt::cancel }
		Return - KP_Enter { if {$::prt::cups && [llength $::prt::printers]} { prt::print } else { prt::settings } }
		Up { prt::move -1 }
		Down { prt::move 1 }
	}
}
proc prt::move {d} {
	variable printers; variable sel; variable top; variable SHOWN
	set names [lmap p $printers {lindex $p 0}]
	set i [lsearch -exact $names $sel]
	set i [expr {max(0, min([llength $names] - 1, $i + $d))}]
	set sel [lindex $names $i]
	if {$i < $top} { set top $i } elseif {$i >= $top + $SHOWN} { set top [expr {$i - $SHOWN + 1}] }
	prt::draw
}

proc prt::main {argv} {
	variable win; variable file; variable title; variable W
	lassign $argv file title
	if {$file eq "" || ![file readable $file]} { puts stderr "usage: ribbon-print FILE ?TITLE? (FILE must be readable)"; exit 2 }
	if {$title eq ""} { set title [file tail $file] }
	theme::load
	array set p [array get ::theme::c]
	ui::colours [dict create BAR $p(BAR) FIELD $p(FIELD) PILL $p(PILL) BORDER $p(BORDER) FG $p(FG) MUTED $p(MUTED) \
		ACCENT $p(ACCENT) ON_ACCENT $p(ON_ACCENT) DESK_TOP $p(DESK_TOP) DESK_BOTTOM $p(DESK_BOTTOM) \
		DESK_STRIPE $p(DESK_STRIPE) DESK_STRIPE_ALPHA $p(DESK_STRIPE_ALPHA)]
	set home [expr {[info exists ::env(HOME)] ? $::env(HOME) : "/tmp"}]
	raster::init [file join [expr {[info exists ::env(XDG_CACHE_HOME)] ? $::env(XDG_CACHE_HOME) : "$home/.cache"}] ribbon print]
	ui::fonts
	read_cups
	wm withdraw .
	toplevel $win -class RibbonPrint
	wm title $win Print
	wm resizable $win 0 0
	set H [height]
	set ::ui::W $W; set ::ui::H $H
	set ::ui::behind ""; set ::ui::bx 0; set ::ui::by 0; set ::ui::ox 0; set ::ui::oy 0
	canvas $win.c -width $W -height $H -highlightthickness 0 -borderwidth 0 -background $::ui::c(bar)
	pack $win.c
	set ::ui::cv $win.c
	bind $win.c <ButtonPress-1> {ui::press %x %y}
	bind $win.c <ButtonRelease-1> {ui::release %x %y}
	bind $win.c <Button-4> {ui::scroll %x %y -1}
	bind $win.c <Button-5> {ui::scroll %x %y 1}
	bind $win <KeyPress> {prt::key %K}
	wm protocol $win WM_DELETE_WINDOW prt::cancel
	prt::draw
	focus -force $win.c
	if {[info exists ::env(RIBBON_PRINT_SCENE)]} { after 300 [list source -encoding utf-8 $::env(RIBBON_PRINT_SCENE)] }
}

prt::main $argv
