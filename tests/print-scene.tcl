# print-scene.tcl - apps/print (ribbon-print) under xvfb, sourced after its first draw (RIBBON_PRINT_SCENE): the
# printers lpstat gives with the default chosen, choosing, copies, Print (the lp call), lp's refusal, and the keys.
# lpstat and lp are stand-ins (tests/steps.d/62-print.sh); RESULT gets one line per check.
set fails 0; set lines {}
proc bgerror {msg} { puts stderr "print-scene: $msg\n$::errorInfo"; exit 3 }
proc check {what cond} { global fails lines; if {[uplevel #0 [list expr $cond]]} { lappend lines "ok   $what" } else { lappend lines "FAIL $what"; incr fails } }
proc finish {} { set f [open $::env(PRINT_RESULT) w]; puts $f [join $::lines \n]; close $f; exit [expr {$::fails > 0}] }
proc hit_of {script} { foreach h $ui::hits { if {[string match "*$script*" [lindex $h 4]]} { return [lrange $h 0 1] } }; return {-100 -100} }
proc click {x y} { ui::press $x $y; ui::release $x $y; update }
proc slurp {f} { if {[catch {open $f} fh]} { return "" }; set t [read $fh]; close $fh; set t }
if {$::env(PRINT_CASE) eq "nocups"} {
	check "no CUPS: it says printing is not set up, and offers Settings → Printers" {!$prt::cups && [lindex [hit_of prt::settings] 0] >= 0}
	finish
}
check "the printers lpstat lists, its default chosen (HP DeskJet 2700)" \
	{[lmap p $prt::printers {lindex $p 0}] eq {Office_Laser HP_DeskJet_2700 Brother_HL_L2350} && $prt::sel eq "HP_DeskJet_2700"}
lassign [hit_of Office_Laser] x y
click [expr {$x + 20}] [expr {$y + 10}]
check "a click on a printer chooses it" {$prt::sel eq "Office_Laser"}
lassign [hit_of {prt::step 1}] x y
click [expr {$x + 5}] [expr {$y + 5}]; click [expr {$x + 5}] [expr {$y + 5}]
lassign [hit_of {prt::step -1}] x y
click [expr {$x + 5}] [expr {$y + 5}]
check "+ + − : 2 copies" {$prt::copies == 2}
prt::key Down
check "Down chooses the next printer" {$prt::sel eq "HP_DeskJet_2700"}
# lp refuses: its own words, the window stays
set f [open $::env(LP_MODE) w]; puts $f fail; close $f
prt::key Return
set until [expr {[clock milliseconds] + 4000}]
while {$prt::state eq "sending" && [clock milliseconds] < $until} { after 20 {set ::tick 1}; vwait ::tick }
check "a refusal says why in lp's words, and Print is offered again ($prt::said)" {$prt::state eq "failed" && $prt::said eq "The printer or class does not exist." && [lindex [hit_of prt::print] 0] >= 0}
set f [open $::env(LP_MODE) w]; puts $f ok; close $f
lassign [hit_of prt::print] x y
click [expr {$x + 10}] [expr {$y + 10}]
set until [expr {[clock milliseconds] + 4000}]
while {$prt::state eq "sending" && [clock milliseconds] < $until} { after 20 {set ::tick 1}; vwait ::tick }
check "Print sends the file to the chosen printer with the copies and the title: lp -d PRINTER -n 2 -t TITLE -- FILE" \
	{[string trim [slurp $::env(LP_LOG)]] eq "-d HP_DeskJet_2700 -n 2 -t Shopping list -- $::env(PRINT_FILE)" && $prt::said eq "Sent to HP DeskJet 2700"}
check "  and says where it went, with no buttons left to press" {[lindex [hit_of prt::print] 0] < 0}
if {[info exists ::env(PRINT_SHOT)]} { update; exec import -window [winfo id .p] $::env(PRINT_SHOT) }
finish
