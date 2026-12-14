# mod-live.tcl - "Install Ribbon" on the live system's desktop (a shell module): the installer opens by itself when
# the live session starts, and this card on the desktop opens it again once it has been closed (or brings it to the
# front while it is open). Only on the live system (/etc/ribbon/live); an installed system never draws it.
#
# The card: 120 x 112 at the main display's top-left, 24 px in under the bars. It is a desktop icon, so at rest it is
# only its 52 px accent square with the download glyph and "Install Ribbon" in a small bar-coloured label under it,
# on the wallpaper; no box and no ring around it. The pointer over it lights the whole card in the pill colour; a
# selection box on the desktop that touches it selects it (the pill colour in a 1.5 px accent ring), and a click on
# the empty desktop lets it go. A click opens the installer.
#
# It is a managed window of its own (class RibbonShellLive), which rc.xml's rule keeps on the bottom layer, on every
# workspace, undecorated and where it was put: over the desktop's surface (mod-desk.tcl, mapped before it), under every
# other window. With see-through windows it is the desktop icon above, and the desktop's selection box finds it by
# where it is on the screen; without them it is a box in the bars' look. It never takes the keyboard, as the desktop
# doesn't (rbnalpha::nofocus, when rbnalpha is there).
#
# (0.1.2's first builds put it in the desktop's surface as a child window. Stale blocks of earlier frames seen over it
# in a VM, where the installer lay across it, turned out to be QEMU's virtio-gpu display, with either design; the
# standard VGA showed none. It stayed a window of its own, as 0.1.1's card was on a real PC.)
#
#   live::marker   the file that says this is the live system (RIBBON_LIVE_MARKER for the tests)

namespace eval live {
	variable win .live
	variable w 120
	variable h 112
	variable hot 0
	variable sel 0
	variable marker [expr {[info exists ::env(RIBBON_LIVE_MARKER)] ? $::env(RIBBON_LIVE_MARKER) : "/etc/ribbon/live"}]
	variable launch {ribbon-installer-launch}
}

proc live::look {} {
	variable hot
	array set c [array get ::theme::c]
	list -fill [expr {$hot ? $c(PILL) : $c(BAR)}] -radius 14 -ring [list $c(BORDER) 1] -shadow $c(BAR_SHADOW)
}

proc live::draw {} {
	variable win
	variable w
	variable h
	variable hot
	array set c [array get ::theme::c]
	set bg [expr {$hot ? $c(PILL) : $c(BAR)}]
	set cv $win.c
	$cv delete all
	$cv configure -background $bg
	set s 52
	set x [expr {($w - $s) / 2}]
	rbn::box $cv $x 16 $s $s -fill $c(ACCENT) -radius 14 -on $bg
	set ic 26
	$cv create image [expr {$x + ($s - $ic) / 2}] [expr {16 + ($s - $ic) / 2}] -anchor nw \
		-image [theme::icon download $ic 2 $c(BAR)]
	text::draw $cv [expr {$w / 2.0}] 90 f13m $c(FG) "Install Ribbon" center
}

# Where it goes: the main display's top-left, under the bars (mod-margin's top, 54 px); in the desktop's surface's
# terms too, so its selection box can find it.
proc live::place {} {
	variable win
	variable w
	variable h
	set top [expr {[info exists ::margin::top] ? $::margin::top : 54}]
	lassign [display::rect] X0 Y0
	set x [expr {$X0 + 24}]; set y [expr {$Y0 + $top + 24}]
	if {![rbn::argb]} {
		draw
		rbn::popup $win $x $y $w $h [look]
		return
	}
	paint $x $y
	if {[llength [info commands ::desk::up]] && [desk::up]} {
		set d [desk::host]
		lassign [desk::origin $d] sx sy
		desk::item live $d [expr {$x - $sx}] [expr {$y - $sy}] $w $h live::selected
	}
}

# With see-through windows: the card's boxes for its state, as {LOOK x y w h} in the card. At rest the accent square
# and the label under it; lit, a pill-coloured box with the square on it; selected, that box in an accent ring.
proc live::boxes {} {
	variable w
	variable h
	variable hot
	variable sel
	array set c [array get ::theme::c]
	lassign [rest] tile label
	if {$sel} { return [list [list [list -fill $c(PILL) -radius 14 -ring [list $c(ACCENT) 1.5]] 0 0 $w $h] $tile] }
	if {$hot} { return [list [list [list -fill $c(PILL) -radius 14] 0 0 $w $h] $tile] }
	list $tile $label
}

# The boxes at rest: the square, and the label under it (as wide as its text, and 10 px more each side).
proc live::rest {} {
	variable w
	array set c [array get ::theme::c]
	set lw [expr {int(ceil([text::width f13m "Install Ribbon"])) + 20}]
	list [list [list -fill $c(ACCENT) -radius 14] 34 16 52 52] \
		[list [list -fill $c(BAR) -radius 11] [expr {($w - $lw) / 2}] 79 $lw 22]
}

# The card at screen X Y: the see-through boxes of its state under its canvas (the glyph and the words: Tk can't draw
# them see-through), whose shape is the insides of the square and the label in every state, and all of it takes the
# pointer (so the pointer over the gap between them is over the card still).
proc live::paint {x y} {
	variable win
	variable w
	variable h
	variable hot
	variable sel
	array set c [array get ::theme::c]
	rbn::show $win $x $y $w $h -frames [boxes] -shape [shape] -input [list [list 0 0 $w $h]] -raise 0
	set cv $win.c
	$cv delete all
	# the label's part of the canvas: the bar colour at rest, the card's pill colour when lit (so it is one with it)
	$cv configure -background [expr {$hot || $sel ? $c(PILL) : $c(BAR)}]
	set s 52
	set x [expr {($w - $s) / 2}]
	# the square's part: the accent (the frame under it draws the square's soft rounded edge)
	$cv create rectangle $x 16 [expr {$x + $s}] [expr {16 + $s}] -fill $c(ACCENT) -outline ""
	set ic 26
	$cv create image [expr {$x + ($s - $ic) / 2}] [expr {16 + ($s - $ic) / 2}] -anchor nw \
		-image [theme::icon download $ic 2 $c(BAR)]
	text::draw $cv [expr {$w / 2.0}] 90 f13m $c(FG) "Install Ribbon" center
}

# the canvas's shape: the insides of the boxes at rest
proc live::shape {} { rbn::insides [lmap b [rest] { lreplace $b 0 0 [rbn::look [lindex $b 0]] }] }

proc live::hover {on} {
	variable hot
	if {$on == $hot} return
	set hot $on
	place
}

# desk::item's call: selected by a box on the desktop, or let go
proc live::selected {on} {
	variable sel
	if {$on == $sel} return
	set sel $on
	place
}

# Open the installer, or bring it forward when it is open already (its launcher would only start nothing then).
proc live::open {} {
	variable launch
	foreach id [wm::windows] {
		if {[string match -nocase *ribbon*installer* [wm::get $id app]]} { wm::send "activate $id"; return }
	}
	apps::run $launch
}

proc live::init {} {
	variable win
	variable marker
	if {![file exists $marker]} return
	if {![winfo exists $win]} {
		rbn::surface $win -class RibbonShellLive -managed 1 -fill $::theme::c(BAR)
		wm title $win "Install Ribbon"
		wm protocol $win WM_DELETE_WINDOW {# the card stays while this is the live system}
		# the pointer over the card: the toplevel's own crossings (its bind tag sees its canvas's too, and a move
		# between the two is no crossing of the card)
		bind $win <Enter> {if {"%W" eq [winfo toplevel %W] && "%d" ne "NotifyInferior"} {live::hover 1}}
		bind $win <Leave> {if {"%W" eq [winfo toplevel %W] && "%d" ne "NotifyInferior"} {live::hover 0}}
		bind $win <ButtonRelease-1> {live::open}
		# never the keyboard's (Tk writes the hints as it maps the window, so they are changed after that)
		bind $win <Map> {if {"%W" eq [winfo toplevel %W]} { catch {rbnalpha::nofocus %W} }}
	}
	place
}

# the main display changed: the card goes with it
trace add execution display::take leave {apply {args { if {[winfo exists $::live::win]} { catch live::place } }}}
display::on_change {if {[winfo exists $::live::win]} { catch live::place }}
# after the desktop's surfaces are up (mod-desk.tcl places them at idle too, and was read first)
after idle {after idle live::init}
