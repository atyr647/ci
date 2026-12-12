# page-about.tcl - Settings → About (board Settings-A11-About): the strip (Ribbon's mark, its name, the version and
# whether updates wait, Copy details), This computer (Name, Model, Processor, Memory, Graphics) and System (Kernel,
# Desktop, Disk, Firmware, Installed). The logic is about.tcl; a row it has no value for is not drawn.
#
# Layout (window coordinates; the page runs from 270 to 1060): the strip is 84 tall at 119, its 52 px tile at 286,
# the 38 px ghost button ending 20 from its right edge. Under it two columns 379 wide (270 and 681), a block label
# at 227, then 38 px rows from 249: the label (muted) at the column's left, the value 132 further, a rule under every
# row but the last.
#
# Graphics driver (decision 169): on a computer with an NVIDIA card, the System column's sixth row, a dropdown of the
# four drivers; a choice asks first (a sheet: what is installed, that it is used after a restart), then installs it
# through pkexec ribbon-gpu-helper. Health then starts a row lower and shows a row fewer.
#
# Health (under the columns, a block label at 466 and a card from 488): ribbon-doctor's findings at the last check
# (about::health; the ribbon-health service checks at every boot). Its head row (48) says whether problems were found
# and when, with Check again (pkexec, no password at the machine) at its right; then a row (36) for each problem and
# each warning, problems first, three at most and a fourth saying how many more; the first line of each.
#
# The name: a click on it or its pencil makes it a field in place (letters, digits and hyphens are all it takes);
# Return saves it through about::set_name (pkexec, the helper), Escape or a click elsewhere puts the name back. The
# name shown stays the computer's own: it changes when the helper has changed it. Copy details puts about::details on
# the clipboard.

source -encoding utf-8 [file join [file dirname [file normalize [info script]]] about.tcl]

settings::page about -title About -icon info -group 4 -order 5 -draw settings::draw_about \
	-rows {Version {Copy details} {Restore defaults} Reset {This computer} Name Model Processor Memory Graphics System Kernel Desktop Disk Firmware Installed {Graphics driver} Health Problems {Check again}}

namespace eval abp {
	variable started 0
	variable edit 0        ;# the name is a field
	variable drawn -1      ;# ui::drawno when the page was last drawn
}

# Ribbon's mark, 26 px: the board's two shapes in the board's two colours.
proc abp::mark {x y} {
	foreach {d colour} {{M3 4l9 16V4z} #F2C14E {M12 4v16l9-16z} #E8457C} {
		set i [raster::icon $d 26 0.01 [ui::col $colour] {} 0 0 1]
		$::ui::cv create image [expr {round($x)}] [expr {round($y)}] -image $i -anchor nw -tags page
	}
}

# A column: its label, then its rows.
proc abp::rows {x0 title rows busy} {
	array set c [array get ::ui::c]
	if {![llength $rows]} return
	sctl::label $x0 227 $title
	set y 249
	set left [llength $rows]
	foreach r $rows {
		lassign $r label value
		ui::text $x0 [expr {$y + 11}] $label i13 $c(muted)
		if {$label eq "Name"} { abp::name [expr {$x0 + 132}] $y $value $busy } else {
			ui::text [expr {$x0 + 132}] [expr {$y + 11}] [sctl::clip $value 247] i13 $c(fg) w 0 {} 1
		}
		if {[incr left -1]} { ui::hline $x0 [expr {$x0 + 379}] [expr {$y + 37}] $c(border) }
		incr y 38
	}
}

# The name's value at X on the row at Y: the name and its pencil, or the field.
proc abp::name {x y host busy} {
	variable edit
	array set c [array get ::ui::c]
	if {$edit} {
		ui::field about-name [expr {$x - 10}] [expr {$y + 4}] 257 -h 30 -font i13 -pad 10 -radius 8 -max 63 \
			-onchange abp::edit_typed -onenter abp::edit_save
		return
	}
	set w [ui::text $x [expr {$y + 11}] [sctl::clip $host 223] i13 $c(fg) w 0 {} 1]
	ui::icon edit 14 $c(muted) [expr {$x + $w + 10}] [expr {$y + 12}] 1.9
	# while the helper is asked, the name is not edited again
	if {$busy} return
	sctl::hit [expr {$x - 4}] [expr {$y + 3}] [expr {$w + 36}] 32 abp::edit_start
	ui::focusable about-edit button [expr {$x + $w + 6}] [expr {$y + 8}] 22 22 6 {abp::edit_start; page::draw}
}

proc abp::edit_start {} {
	variable edit 1
	ui::fset about-name [lindex [split [dict get [about::model] hostname] .] 0]
	set ::ui::focus about-name
	set ::ui::caret 1
	# the keys are the field's, not the rail's search
	if {[info exists ::settings::searching]} { set ::settings::searching 0 }
}
# Only what a name can hold stays in the field.
proc abp::edit_typed {} {
	set t [ui::fval about-name]
	regsub -all {[^A-Za-z0-9-]} $t "" ok
	if {$ok eq $t} return
	set cur [expr {max(0, $::ui::fld(about-name,cur) - ([string length $t] - [string length $ok]))}]
	ui::fset about-name $ok
	set ::ui::fld(about-name,cur) $cur
}
# Return: a name that cannot be one keeps the field open; the computer's own name again changes nothing. The field
# holds only the first label of a name such as box.example.com, so that label unchanged changes nothing either
# (the helper would otherwise set the short name in place of the full one).
proc abp::edit_save {} {
	variable edit
	set name [ui::fval about-name]
	if {![about::valid_name $name]} return
	set edit 0
	set ::ui::focus ""
	set host [dict get [about::model] hostname]
	if {$name ne $host && $name ne [lindex [split $host .] 0]} { about::set_name $name }
}

# The Health block, its label at TOP.
proc abp::health {{top 466}} {
	array set c [array get ::ui::c]
	set h [about::health]
	sctl::label 270 $top Health
	set items [dict get $h items]
	set n [llength $items]
	# rows that fit above the window's foot (the card ends by 700)
	set fit [expr {max(1, int((700 - ($top + 22) - 48) / 36))}]
	set shown [expr {$n > $fit ? $fit - 1 : $n}]
	set rows [expr {$shown + ($n > $fit)}]
	set y [expr {$top + 22}]
	ui::box 270 $y 790 [expr {48 + 36 * $rows}] -fill $c(field) -radius 12 -ring [list $c(border) 1]
	set p [dict get $h problems]
	set w [llength [lsearch -all -index 0 $items warn]]
	if {[dict get $h time] == 0} {
		set head "Not checked yet"; set sub "Ribbon checks itself a minute after it starts"
	} else {
		if {$p > 0} { set head "$p problem[expr {$p == 1 ? {} : {s}}] found"
		} elseif {$w > 0} { set head "No problems; $w thing[expr {$w == 1 ? {} : {s}}] to look at"
		} else { set head "No problems found" }
		set sub "Checked [about::when [dict get $h time]]"
	}
	if {[dict get $h busy]} { set sub "Checking…" } elseif {[dict get $h error] ne ""} { set sub "[dict get $h error]" }
	if {$p == 0 && $w == 0 && [dict get $h time] != 0} { ui::icon check 16 $c(accent) 288 [expr {$y + 16}] 2.4 }
	set tx [expr {$p == 0 && $w == 0 && [dict get $h time] != 0 ? 314 : 288}]
	set bw [ui::button_w {Check again} ghost]
	ui::text $tx [ui::lh $y i13 48] [sctl::clip "$head · $sub" [expr {1040 - $bw - 16 - $tx}]] i13 $c(fg) w 0 {} 1
	if {![dict get $h busy]} { ui::button about-check [expr {1040 - $bw}] [expr {$y + 5}] {Check again} ghost about::check_again }
	incr y 48
	foreach it [lrange $items 0 [expr {$shown - 1}]] {
		lassign $it level text
		ui::hline 270 1060 $y $c(border)
		ui::box 288 [expr {$y + 14}] 8 8 -fill [expr {$level eq "error" ? $c(accent) : $c(muted)}] -radius 4
		set first [lindex [split $text \n] 0]
		ui::text 308 [ui::lh $y i13 36] [sctl::clip $first 732] i13 [expr {$level eq "error" ? $c(fg) : $c(muted)}] w 0 {} 1
		incr y 36
	}
	if {$n > $fit} {
		ui::hline 270 1060 $y $c(border)
		ui::text 308 [ui::lh $y i13 36] "[expr {$n - $shown}] more · sudo ribbon-doctor lists them all" i13 $c(muted) w 0 {} 1
	}
}

# The System column's Graphics driver row (on an NVIDIA computer), at Y: the dropdown, or what is happening.
proc abp::driver_row {x0 y} {
	array set c [array get ::ui::c]
	ui::hline $x0 [expr {$x0 + 379}] [expr {$y - 1}] $c(border)
	ui::text $x0 [expr {$y + 11}] {Graphics driver} i13 $c(muted)
	if {$::about::gbusy} {
		ui::text [expr {$x0 + 132}] [expr {$y + 11}] Installing… i13 $c(muted)
		return
	}
	if {$::about::gdone ne ""} {
		set label [lindex [lsearch -inline -index 0 [about::gpu_drivers] $::about::gdone] 1]
		ui::text [expr {$x0 + 132}] [expr {$y + 11}] [sctl::clip "$label · restart to use it" 247] i13 $c(fg)
		return
	}
	set cur [about::gpu_driver]
	sctl::dropdown about-gpu [expr {$x0 + 132 - 12}] [expr {$y - 5}] 259 [about::gpu_drivers] $cur abp::driver_pick
}
# A driver picked: the same one changes nothing; another asks first.
proc abp::driver_pick {d} {
	variable pick
	if {$d eq [about::gpu_driver]} return
	set pick $d
	sctl::sheet_open gpu
}
# Restore defaults: the sheet's parts, none ticked at first
proc abp::reset_open {} {
	variable ticks {}
	sctl::sheet_open reset
}
proc abp::reset_tick {p} {
	variable ticks
	if {$p in $ticks} { set ticks [lsearch -all -inline -not -exact $ticks $p] } else { lappend ticks $p }
}
proc abp::reset_sheet {} {
	variable ticks
	array set c [array get ::ui::c]
	set parts [about::reset_parts]
	set h [expr {88 + 16 + 48 * [llength $parts] + 16 + 72}]
	lassign [sctl::sheet 560 $h refresh {Restore Ribbon's defaults} {What you changed is kept in a backup first}] sx sy
	set y [expr {$sy + 104}]
	foreach it $parts {
		lassign $it p label sub
		set on [expr {$p in $ticks}]
		ui::check [expr {$sx + 28}] [expr {$y + 15}] $on
		ui::text [expr {$sx + 60}] [expr {$y + 5}] $label i13m $c(fg)
		ui::text [expr {$sx + 60}] [expr {$y + 25}] [sctl::clip $sub 470 i12] i12 $c(muted)
		sctl::hit [expr {$sx + 20}] $y 520 48 [list abp::reset_tick $p]
		incr y 48
	}
	set bw [ui::button_w Restore primary]
	if {[llength $ticks]} {
		ui::button about-reset-ok [expr {$sx + 560 - 28 - $bw}] [expr {$sy + $h - 55}] Restore primary \
			{sctl::sheet_close; about::reset $::abp::ticks}
	} else {
		ui::box [expr {$sx + 560 - 28 - $bw}] [expr {$sy + $h - 55}] $bw 38 -fill $c(pill) -radius 10
		ui::text [expr {$sx + 560 - 28 - $bw / 2.0}] [expr {$sy + $h - 55 + 10.5}] Restore i14s $c(muted) n
	}
	set cw [ui::button_w Cancel ghost]
	ui::button about-reset-cancel [expr {$sx + 560 - 28 - $bw - 12 - $cw}] [expr {$sy + $h - 55}] Cancel ghost sctl::sheet_close
}
proc abp::sheet {name} {
	if {$name eq "reset"} { abp::reset_sheet; return }
	variable pick
	array set c [array get ::ui::c]
	set label [lindex [lsearch -inline -index 0 [about::gpu_drivers] $pick] 1]
	lassign [sctl::sheet 520 240 info {Change the graphics driver?} $label] sx sy
	ui::text [expr {$sx + 28}] [expr {$sy + 100}] "Ribbon installs it now and uses it after a restart." i13 $c(fg)
	ui::text [expr {$sx + 28}] [expr {$sy + 122}] "If it does not start, the boot menu has the previous system." i13 $c(muted)
	set bw [ui::button_w Install primary]
	ui::button about-gpu-ok [expr {$sx + 520 - 28 - $bw}] [expr {$sy + 240 - 55}] Install primary \
		{sctl::sheet_close; about::set_driver $::abp::pick}
	set cw [ui::button_w Cancel ghost]
	ui::button about-gpu-cancel [expr {$sx + 520 - 28 - $bw - 12 - $cw}] [expr {$sy + 240 - 55}] Cancel ghost sctl::sheet_close
}

proc abp::copy {} {
	clipboard clear
	clipboard append -- [about::details]
}

# The first draw starts the reads; later ones ask for the free space again. A change draws the page while it is shown.
proc abp::begin {} {
	variable started
	if {$started} { about::refresh; return }
	set started 1
	set ::about::onchange abp::changed
	about::start
}
proc abp::changed {} { if {$::settings::sel eq "about"} { page::draw } }

proc settings::draw_about {} {
	array set c [array get ::ui::c]
	abp::begin
	# the field closes when the keyboard left it (Escape, a click elsewhere) or another page was shown meanwhile
	if {$::abp::edit && ($::ui::focus ne "about-name" || $::ui::drawno != $::abp::drawn + 1)} { set ::abp::edit 0 }
	set ::abp::drawn $::ui::drawno
	set m [about::model]
	ui::text 270 34 About sg28 $c(fg) w -0.56
	ui::text 270 [ui::lh 76 i14 21] [sctl::clip [dict get $m subtitle] 790 i14] i14 $c(muted) w 0 {} 1
	# the strip
	ui::box 270 119 790 84 -fill $c(field) -radius 12 -ring [list $c(border) 1]
	ui::box 286 135 52 52 -fill $c(pill) -radius 14
	abp::mark 299 148
	set bw [ui::button_w {Copy details} ghost copy]
	set rw [ui::button_w {Restore defaults…} ghost]
	set room [expr {1040 - $bw - 12 - $rw - 16 - 354}]
	ui::text 354 137.5 [sctl::clip [dict get $m name] $room sg22] sg22 $c(fg)
	ui::text 354 168.5 [sctl::clip [dict get $m status] $room] i13 $c(muted) w 0 {} 1
	ui::button about-copy [expr {1040 - $bw}] 142 {Copy details} ghost abp::copy copy
	if {!$::about::rbusy} { ui::button about-reset [expr {1040 - $bw - 12 - $rw}] 142 {Restore defaults…} ghost abp::reset_open }
	abp::rows 270 {This computer} [dict get $m computer] [dict get $m busy]
	abp::rows 681 System [dict get $m system] 0
	set extra 0
	if {[about::nvidia]} {
		abp::driver_row 681 [expr {249 + 38 * [llength [dict get $m system]]}]
		set extra [expr {[llength [dict get $m system]] >= 5 ? 38 : 0}]
	}
	abp::health [expr {466 + $extra}]
	# a driver change that did not happen, or what Restore defaults did, on the Health label's line
	if {$::about::rbusy} { set note "Restoring…" } elseif {$::about::rsaid ne ""} { set note $::about::rsaid } elseif {$::about::gerror ne ""} { set note "Graphics driver: $::about::gerror" } else { set note "" }
	if {$note ne ""} { ui::text 1060 [expr {466 + $extra - 2}] [sctl::clip $note 560 i12] i12 $c(muted) e }
	sctl::overlay abp::sheet
}
