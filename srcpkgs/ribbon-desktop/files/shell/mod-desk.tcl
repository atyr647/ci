# mod-desk.tcl - the desktop itself (a shell module): what lies under every window on each display. A click on the
# wallpaper lands here, not on labwc's root. A left-button drag draws a selection box (the accent, see-through, with a
# 1 px ring of it), and the box selects the desktop's items it touches (the live system's "Install Ribbon" card, a
# window of its own over the surface); a click on the empty desktop clears the selection. The right button's menu and the wheel's workspaces stay labwc's:
# rc.xml runs them for this window's class (RibbonShellDesk), as it does on the root.
#
# One surface per display (display::outputs; the whole screen when they are not known): a managed ARGB window of the
# display's size (on the main display, the room between the bars and the dock) whose own pixels are all clear, which
# rc.xml keeps under every window, on every workspace, never raised, out of the task list and Alt+Tab. It never takes
# the keyboard (rbnalpha::nofocus). The box is a child window of the box's size, so a drag repaints the box alone. An
# item is a window of its own over the surface, and tells the surface where it is. Without see-through windows
# (no rbnalpha, no 32-bit visual) there are no surfaces: clicks reach labwc's root as before.
#
#   desk::up                       1 when the surfaces are there
#   desk::host                     the main display's surface, which items go in ("" when there is none)
#   desk::origin SURFACE           where SURFACE is on the screen: {x y}
#   desk::item ID SURF X Y W H CMD the item ID covers X Y, W x H in the surface SURF; CMD runs with 1 or 0 appended
#                                  when the item is selected or no longer is
#   desk::selected                 the selected items' IDs
#   desk::clear                    select nothing

namespace eval desk {
	variable wins {}        ;# the surfaces, one per display
	variable geo            ;# surface -> {name x y w h}
	array set geo {}
	variable items          ;# id -> {surface x y w h cmd}
	array set items {}
	variable sel {}         ;# the selected items' IDs
	variable press {}       ;# {surface x y} from a left press on a surface
	variable box {}         ;# {surface x y w h}: the box as drawn
	variable pending ""     ;# the next drawing of the box (after idle)
	variable slop 4         ;# the movement that makes a press a drag, in pixels
}

proc desk::up {} { variable wins; expr {[llength $wins] > 0} }

# The box's look: the accent, 16% over the wallpaper, in a 1 px ring of it.
proc desk::look {} {
	set a $::theme::c(ACCENT)
	list -fill $a -alpha 0.16 -radius 3 -ring [list $a 1]
}

# The displays as {name x y w h}: wlr-randr's, else the main rectangle.
proc desk::outputs {} {
	set outs {}
	foreach o [display::outputs] { lappend outs [lrange $o 0 4] }
	if {![llength $outs]} { set outs [list [list main {*}[display::rect]]] }
	return $outs
}

proc desk::host {} {
	variable wins
	variable geo
	set main [display::main]
	foreach w $wins { if {[lindex $geo($w) 0] eq $main} { return $w } }
	lindex $wins 0
}

# A surface for each display, at its place; those of displays that went away are destroyed.
proc desk::place {} {
	variable wins
	variable geo
	if {![rbn::argb]} return
	set outs [outputs]
	set main [display::main]
	set keep {}
	set i 0
	foreach o $outs {
		lassign $o name x y w h
		if {$name eq $main || [llength $outs] == 1} {
			# the main display's surface lies between the bars and the dock, in labwc's usable area (mod-margin.tcl):
			# labwc would shrink a window of the whole display into it, the bars cover the rest anyway
			set t [expr {[info exists ::margin::top] ? $::margin::top : 54}]
			set b [expr {[info exists ::margin::bottom] ? $::margin::bottom : 54}]
			incr y $t
			set h [expr {$h - $t - $b}]
		}
		set win .desk$i
		if {![winfo exists $win]} {
			rbn::surface $win -class RibbonShellDesk -managed 1
			wm title $win Desktop
			bind $win <ButtonPress-1> [list desk::down %W %x %y]
			bind $win <B1-Motion> [list desk::motion %W %x %y]
			bind $win <ButtonRelease-1> [list desk::up_at %W %x %y]
			frame $win.box -background "" -borderwidth 0 -highlightthickness 0
			# the desktop is not closed (Alt+F4 can't reach it, but a window manager's close would destroy it)
			wm protocol $win WM_DELETE_WINDOW {# the desktop stays}
			# never the keyboard's: the window you were typing in keeps it, and a shortcut for the focused window
			# can't land on the desktop. Tk writes the hints as it maps the window, so they are changed after that.
			bind $win <Map> [list desk::mapped $win %W]
		}
		set geo($win) [list $name $x $y $w $h]
		# nothing of its own to show: all clear, and all of it takes the clicks
		rbn::show $win $x $y $w $h -shape {{0 0 0 0}} -input [list [list 0 0 $w $h]] -raise 0
		# the bottom of the X stack too (labwc keeps it on its bottom layer; an X server with no window manager
		# would leave a window mapped later over the bars)
		lower $win
		lappend keep $win
		incr i
	}
	foreach win $wins { if {$win ni $keep} { destroy $win; unset -nocomplain geo($win) } }
	set wins $keep
}

# Where WIN (a surface) is on the screen: {x y}.
proc desk::origin {win} { variable geo; lrange $geo($win) 1 2 }

# (the surface's bind tag sees its children's Map events too)
proc desk::mapped {win w} { if {$w eq $win} { catch {rbnalpha::nofocus $win} } }

proc desk::item {id surf x y w h cmd} {
	variable items
	set items($id) [list $surf $x $y $w $h $cmd]
}

proc desk::selected {} { variable sel; return $sel }

proc desk::select {ids} {
	variable sel
	variable items
	set was $sel
	set sel {}
	foreach id $ids { if {[info exists items($id)]} { lappend sel $id } }
	foreach id $was { if {$id ni $sel} { catch {uplevel #0 [list {*}[lindex $items($id) 5] 0]} } }
	foreach id $sel { if {$id ni $was} { uplevel #0 [list {*}[lindex $items($id) 5] 1] } }
}

proc desk::clear {} { select {} }

# The pointer on a surface itself (the surface's bind tag sees its box's events too).
proc desk::down {w x y} {
	variable press
	variable wins
	if {$w ni $wins} return
	set press [list $w $x $y]
	# a click on the desktop closes an open panel, as a click into another window does (that one is focused; the
	# desktop never is)
	if {[llength [info commands ::panel::close]]} { catch ::panel::close }
}

proc desk::motion {w x y} {
	variable press
	variable box
	variable slop
	variable pending
	if {![llength $press]} return
	lassign $press pw x0 y0
	if {$w ne $pw} return
	if {![llength $box] && abs($x - $x0) < $slop && abs($y - $y0) < $slop} return
	set box [list $pw [expr {min($x, $x0)}] [expr {min($y, $y0)}] [expr {abs($x - $x0) + 1}] [expr {abs($y - $y0) + 1}]]
	if {$pending eq ""} { set pending [after idle desk::draw] }
}

proc desk::up_at {w x y} {
	variable press
	variable box
	variable pending
	if {![llength $press]} return
	if {[llength $box]} {
		draw
		lassign $box bw
		::place forget $bw.box
	} elseif {$w eq [lindex $press 0]} {
		clear
	}
	set press {}
	set box {}
	if {$pending ne ""} { after cancel $pending; set pending "" }
}

# The box as it is now, and what it touches selected.
proc desk::draw {} {
	variable box
	variable pending
	variable items
	set pending ""
	if {![llength $box]} return
	lassign $box w x y bw bh
	set k [rbn::look [look]]
	::place $w.box -x $x -y $y -width $bw -height $bh
	lower $w.box
	rbnalpha::frame $w.box $bw $bh [rbn::pieces $k 0 0 $bw $bh]
	set hit {}
	foreach id [array names items] {
		lassign $items($id) is ix iy iww ihh
		if {$is eq $w && $ix < $x + $bw && $x < $ix + $iww && $iy < $y + $bh && $y < $iy + $ihh} { lappend hit $id }
	}
	select [lsort $hit]
}

# the displays changed: the surfaces go with them
display::on_change desk::place
after idle desk::place
