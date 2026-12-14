# installer-robust.tcl - what a real PC can throw at the pages (RIBBON_INSTALLER_SCENE=this file;
# tests/steps.d/91-installer-pages.sh):
#   - "Where to install" with a disk whose card fails to draw (0.1.2 on the second real PC: one disk listed, no
#     Continue): every disk is still listed and pickable, the "How" choices and Continue are there, and the failure
#     is logged (page::fault: stderr, which the live session keeps in installer.log for the stick's report);
#   - any page whose drawing fails keeps Continue and Back;
#   - the window's own minimise and close buttons, top right (labwc gives the installer no title bar), and its top
#     edge to move it by;
#   - the probe's answer kept beside the log, without the network's name.
set here [file dirname [file normalize [info script]]]
set ::env(RIBBON_INSTALLER_FAKE) [file join $here installer-fake-backend.sh]
proc bgerror {msg} { puts "  FAIL background error: $msg\n$::errorInfo"; exit 1 }
set ::fails 0
proc check {what cond} { if {[uplevel 1 [list expr $cond]]} { puts "  ok   $what" } else { puts "  FAIL $what"; incr ::fails } }
proc ids {pat} { lsearch -all -inline -glob [lmap f $::ui::focusables { lindex $f 0 }] $pat }
proc show {p} { page::go $p; update; page::draw_now; update }
proc click {x y} { update; ui::press [expr {$x + $ui::ox}] [expr {$y + $ui::oy}]; ui::release [expr {$x + $ui::ox}] [expr {$y + $ui::oy}]; update }
# the faults the pages log, counted (and still written)
set ::faults {}
if {[llength [info commands page::fault]]} {
	rename page::fault page::fault.real
	proc page::fault {what} { lappend ::faults $what; page::fault.real $what }
}

# the probe as backend.tcl hands it over (kept beside the log on the way)
set kept [file join $::env(XDG_RUNTIME_DIR) probe-kept.txt]
set ::env(RIBBON_INSTALLER_PROBE_KEEP) $kept
set probe [exec {*}[backend::cmd probe]]
set backend::onprobe page::probed
backend::probe_done $probe 0 ""
check "the probe's answer is kept beside the installer's log" {[file exists $kept] && [string match "*Samsung 990 PRO*" [read [set f [open $kept]]][close $f]]}
set f [open $kept]; set k [read $f]; close $f
check "  without the network's name" {![string match *Hearth* $k] && [dict get [dict get $k machine] net name] eq "-"}
check "  and it reads back as the probe" {[llength [dict get $k disks]] == [llength [dict get $probe disks]]}

# a second disk whose card fails to draw: the probe says something of it the card did not expect
set disks [dict get $probe disks]
set bad [lindex $disks 0]
dict set bad dev /dev/sdz
dict set bad os {{kind windows part /dev/sdz3}}
dict set probe disks [linsert $disks 1 $bad]
page::probed $probe
foreach p {welcome keyboard disk} { show $p }
set n [llength [page::disks]]
check "every disk has its card, the odd one too ($n)" {[llength [ids disk-*]] == $n}
check "the \"How\" choices are there" {[llength [ids mode-*]] >= 2}
check "Continue and Back are there" {[llength [ids continue]] == 1 && [llength [ids back]] == 1}
check "the card that failed is logged" {[lsearch -glob $::faults "*disk card of /dev/sdz*"] >= 0}
page::pick_disk /dev/sdz
show disk
check "the odd disk can be picked" {$page::S(disk) eq "/dev/sdz" && [llength [ids continue]] == 1}

# any page whose drawing fails keeps its buttons
rename page::draw_setup page::draw_setup.real
proc page::draw_setup {} { page::head "Disk set-up" "x"; error "something the page did not expect" }
set ::faults {}
show setup
check "a page that fails to draw keeps Continue and Back" {[llength [ids continue]] == 1 && [llength [ids back]] == 1}
check "  and its failure is logged" {[lsearch -glob $::faults "*setup page*"] >= 0}
rename page::draw_setup {}
rename page::draw_setup.real page::draw_setup

# the window's own buttons and its top edge
set ::did {}
proc app::minimize {} { lappend ::did minimize }
proc app::close_window {} { lappend ::did close }
proc app::drag_start {x y} { lappend ::did drag }
show welcome
click [expr {1100 - 14 - 64 + 16}] 24
check "the minimise button, top right" {[lindex $::did end] eq "minimize"}
click [expr {1100 - 14 - 32 + 16}] 24
check "the close button next to it (Alt+F4's: it asks first while installing)" {[lindex $::did end] eq "close"}
click 600 10
check "the window's top edge moves it" {[lindex $::did end] eq "drag"}
click 100 10
check "  the rail's top edge too" {[lindex $::did end] eq "drag"}
show progress
click [expr {1100 - 14 - 32 + 16}] 24
check "the close button is there while installing" {[lindex $::did end] eq "close" && [llength $::did] == 5}

exit $::fails
