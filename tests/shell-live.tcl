# shell-live.tcl - RIBBON_SHELL_TEST hook (tests/steps.d/47-shell-live.sh): the "Install Ribbon" card on the live
# system's desktop (shell/mod-live.tcl) and the desktop's surface (shell/mod-desk.tcl). With RIBBON_LIVE_MARKER naming
# a file that exists: the card is on screen at the main display's top-left under the bars, 120 x 112; a click with no
# installer open starts the installer's launcher, and with the installer open brings that window forward instead.
# RIBBON_LIVE_MODE=desk (see-through windows): the card is a window of its own over the desktop's surface, plain at
# rest (its square and label only), lit under the pointer, selected by a box dragged on the surface over it and let go
# by a click on the empty desktop; the box is a child window of the surface, of the box's size.
# RIBBON_LIVE_MODE=plain: the card is a box in the bars' look. RIBBON_LIVE_SHOT: a PNG of the screen's corner is written there. RIBBON_LIVE_EXPECT=none: no card.

set failed 0
interp bgerror {} {apply {{msg opts} { puts "  FAIL background error: [dict get $opts -errorinfo]"; exit 1 }}}
after 30000 {puts "  FAIL the live scene took more than 30 s"; exit 1}
proc ok {what} { puts "  ok   $what" }
proc bad {what why} { global failed; incr failed; puts "  FAIL $what: $why" }
proc check {what cond why} { if {[uplevel 1 [list expr $cond]]} { ok $what } else { bad $what [uplevel 1 [list subst $why]] } }

set ran {}
set live::launch {ribbon-installer-launch}
proc apps::run {cmd} { lappend ::ran [list run $cmd] }
proc wm::send {what} { lappend ::ran [list send $what] }
array set wm::tl { 1 {app foot title Terminal state {}} }
set wm::order {1}
wm::changed
set mode [expr {[info exists ::env(RIBBON_LIVE_MODE)] ? $::env(RIBBON_LIVE_MODE) : "plain"}]

proc shot {name} {
	if {[info exists ::env(RIBBON_LIVE_SHOT)]} {
		catch {exec import -window root -crop 420x460+0+0 [file rootname $::env(RIBBON_LIVE_SHOT)]-$name.png}
	}
}

after 600 {
	update
	if {[info exists ::env(RIBBON_LIVE_EXPECT)] && $::env(RIBBON_LIVE_EXPECT) eq "none"} {
		check "no card on a system that is not live" {![winfo exists $live::win] || ![winfo ismapped $live::win]} {the card is up}
		if {$mode eq "desk"} {
			check "the desktop's surface is there on an installed system too" {[desk::up]} {no surface}
		}
		exit $failed
	}
	set win $live::win
	set c $win.c
	check "the card is on the live system's desktop" {[winfo exists $win] && [winfo ismapped $win]} {no card}
	if {![winfo exists $win]} { exit 1 }
	lassign [display::rect] X0 Y0
	set cx [winfo rootx $c]; set cy [winfo rooty $c]
	check "it is at the main display's top-left, under the bars" {$cx == $X0 + 24 && $cy == $Y0 + 54 + 24} {at $cx,$cy}
	check "it is 120 x 112" {[winfo width $c] == 120 && [winfo height $c] == 112} {[winfo width $c] x [winfo height $c]}

	if {$mode eq "desk"} {
		set d [desk::host]
		lassign [display::rect] - - W H
		check "the desktop has a see-through surface on the main display, between the bars and the dock (labwc's usable area)" \
			{[desk::up] && [winfo rootx $d] == $X0 && [winfo rooty $d] == $Y0 + 54 && [winfo width $d] == $W && [winfo height $d] == $H - 108} \
			{up [desk::up], [winfo rootx $d],[winfo rooty $d] [winfo width $d]x[winfo height $d] on ${W}x$H}
		check "  a window of the shell's own (the dock and Alt+Tab leave it out)" {[wm::own [winfo class $d]]} {class [winfo class $d]}
		# the hints are on Tk's wrapper, the X parent of the toplevel's own window (no window manager here)
		proc hints {t} {
			regexp {Parent window id: (0x[0-9a-f]+)} [exec xwininfo -children -id [winfo id $t]] -> wrapper
			exec xprop -id $wrapper WM_HINTS WM_PROTOCOLS
		}
		proc nokeys {h} { expr {[string match "*input focus: False*" $h] && ![string match "*WM_TAKE_FOCUS*" $h]} }
		if {[auto_execok xprop] ne ""} {
			set hints [hints $d]
			check "  it never takes the keyboard (ICCCM No Input: no input hint, no WM_TAKE_FOCUS)" {[nokeys $hints]} {$hints}
		} else {
			bad "  it never takes the keyboard" "no xprop to read its hints"
		}
		check "  a window manager's close leaves it there" {[wm protocol $d WM_DELETE_WINDOW] ne ""} {no handler}
		set ::panel_closed 0
		rename panel::close panel::close.real
		proc panel::close {} { set ::panel_closed 1 }
		event generate $d <ButtonPress-1> -x 700 -y 500
		event generate $d <ButtonRelease-1> -x 700 -y 500
		update
		rename panel::close {}
		rename panel::close.real panel::close
		check "  a click on it closes an open panel (it is never focused, so nothing else would)" {$::panel_closed} {not closed}
		check "the card is a window of its own (not a child of the surface)" {[winfo toplevel $win] eq $win} {parent [winfo parent $win]}
		check "  over the desktop's surface" {[wm stackorder $win isabove $d]} {[wm stackorder .]}
		check "  a window of the shell's own" {[wm::own [winfo class $win]]} {class [winfo class $win]}
		if {[auto_execok xprop] ne ""} {
			set hints [hints $win]
			check "  it never takes the keyboard either" {[nokeys $hints]} {$hints}
		}
		check "  a window manager's close leaves it there" {[wm protocol $win WM_DELETE_WINDOW] ne ""} {no handler}
		proc cshape {} { lindex $::rbn::shown($::live::win) 3 }
		proc whole {} { expr {[lrange [lindex [live::boxes] 0] 1 end] eq [list 0 0 $::live::w $::live::h]} }
		check "at rest it is the square and its label: no box around it" {[live::boxes] eq [live::rest] && ![whole] && $::live::hot == 0 && $::live::sel == 0} {[live::boxes]}
		set restshape [cshape]
		check "  its canvas is the square's and the label's insides" {$restshape eq [live::shape] && [llength $restshape] == 2} {$restshape}
		check "  all of it takes the pointer" {[lindex $::rbn::shown($win) 4] eq [list [list 0 0 120 112]]} {[lindex $::rbn::shown($win) 4]}
		shot rest
		event generate $win <Enter> -x 60 -y 50
		update
		check "the pointer lights the whole card in the pill colour" {[$c cget -background] eq $::theme::c(PILL) && [whole] && [dict get [lindex [live::boxes] 0 0] -fill] eq $::theme::c(PILL)} {[$c cget -background] [live::boxes]}
		check "  with no ring (lit is not selected)" {![dict exists [lindex [live::boxes] 0 0] -ring]} {[live::boxes]}
		check "  the canvas keeps its shape (only the see-through frame changes)" {[cshape] eq $restshape} {[cshape]}
		# the pointer from the canvas onto the card's see-through part, and back: still over the card
		event generate $c <Leave> -x 5 -y 5 -detail NotifyAncestor
		event generate $win <Enter> -x 5 -y 5 -detail NotifyInferior
		update
		check "  a move off its canvas onto the rest of the card keeps it lit" {$::live::hot} {not lit}
		event generate $win <Leave> -x 60 -y 50 -detail NotifyInferior
		event generate $c <Enter> -x 60 -y 50 -detail NotifyAncestor
		update
		check "  and back onto the canvas" {$::live::hot} {not lit}
		event generate $win <Leave> -x 200 -y 50
		update
		check "the pointer gone, it is plain again" {[live::boxes] eq [live::rest] && [cshape] eq $restshape} {[live::boxes]}
		# a drag on the empty desktop, from below the card to over it
		event generate $d <ButtonPress-1> -x 300 -y 420
		event generate $d <B1-Motion> -x 298 -y 418 -state 256
		update
		check "a press and a move of a pixel or two draw no box" {![winfo ismapped $d.box]} {box shown}
		event generate $d <B1-Motion> -x 200 -y 300 -state 256
		update
		check "a drag draws the box, from the press to the pointer" \
			{[winfo ismapped $d.box] && [winfo x $d.box] == 200 && [winfo y $d.box] == 300 && [winfo width $d.box] == 101 && [winfo height $d.box] == 121} \
			{[winfo ismapped $d.box] [winfo x $d.box],[winfo y $d.box] [winfo width $d.box]x[winfo height $d.box]}
		check "  a box that touches no item selects nothing" {[desk::selected] eq "" && !$::live::sel} {[desk::selected]}
		event generate $d <B1-Motion> -x 60 -y 120 -state 256
		update
		check "a box over the card selects it" {[desk::selected] eq "live" && $::live::sel} {[desk::selected]}
		check "  selected: the pill colour in an accent ring" {[dict get [lindex [live::boxes] 0 0] -ring] eq [list $::theme::c(ACCENT) 1.5]} {[live::boxes]}
		check "  and the canvas still has the shape it has at rest" {[cshape] eq $restshape} {[cshape]}
		check "  the box is the surface's, under the card" {[winfo parent $d.box] eq $d && [wm stackorder $win isabove $d]} {[winfo parent $d.box] [wm stackorder .]}
		check "  its look is the accent, see-through, in a ring of it" {[dict get [desk::look] -alpha] < 0.5 && [dict get [desk::look] -ring] eq [list $::theme::c(ACCENT) 1]} {[desk::look]}
		shot drag
		event generate $d <ButtonRelease-1> -x 60 -y 120
		update
		check "let go, the box goes and the card stays selected" {![winfo ismapped $d.box] && [desk::selected] eq "live"} {[winfo ismapped $d.box] [desk::selected]}
		event generate $d <ButtonPress-1> -x 700 -y 500
		event generate $d <ButtonRelease-1> -x 700 -y 500
		update
		check "a click on the empty desktop lets it go" {[desk::selected] eq "" && !$::live::sel && [live::boxes] eq [live::rest]} {[desk::selected]}
	} else {
		check "its window is the shell's own (the dock and Alt+Tab leave it out)" {[wm::own [winfo class $win]]} {class [winfo class $win]}
		event generate $win <Enter> -x 60 -y 50
		update
		check "the pointer lights it in the pill colour" {[$c cget -background] eq $::theme::c(PILL)} {[$c cget -background]}
		shot plain
	}
	event generate $c <ButtonRelease-1> -x 60 -y 50
	check "a click opens the installer" {[lindex $::ran end] eq {run ribbon-installer-launch}} {ran: $::ran}
	array set wm::tl { 3 {app RibbonInstaller title {Install Ribbon} state {}} }
	set wm::order {1 3}
	event generate $c <ButtonRelease-1> -x 60 -y 50
	check "with the installer open, a click brings it forward" {[lindex $::ran end] eq {send {activate 3}}} {ran: $::ran}
	exit $failed
}
