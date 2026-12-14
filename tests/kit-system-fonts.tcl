# system.tcl's font cache (FontsChanged, FontCache; decision 191): a system change that brings, changes or drops a kit
# holding fonts makes the system's font cache again, forced, for the root (fontconfig would trust the old caches: every
# kit is built with one fixed time); one that touches no fonts runs nothing.  A stand-in fc-cache logs its words.
# No Mk4tcl, root or mounts.
set top [file dirname [file dirname [file normalize [info script]]]]
set work [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] kit-fonts-[pid]]
file mkdir $work/home $work/usr/bin $work/usr/lib
set ::env(HOME) $work/home
source -encoding utf-8 $top/srcpkgs/ribbon-kit/files/lib/core.tcl
::kit::init
::kit::need system
set ::kit::P(root) $work
set ::env(KIT_USR) $work/usr
set said {}
proc ::kit::note {m} { lappend ::said $m }
set fails 0
proc ok {what cond {detail ""}} { global fails; if {[uplevel 1 [list expr $cond]]} { puts "  ok   $what" } else { puts "  FAIL $what $detail"; incr fails } }
# each kit's entries, by root (as Paths gives them: TYPE<tab>PATH under /usr)
set paths [dict create \
    r-noto1 [list "d\tshare" "d\tshare/fonts" "d\tshare/fonts/noto" "f\tshare/fonts/noto/NotoSans-Regular.ttf"] \
    r-noto2 [list "d\tshare" "d\tshare/fonts" "d\tshare/fonts/noto" "f\tshare/fonts/noto/NotoSans-Regular.ttf"] \
    r-type1 [list "d\tshare/X11/fonts/Type1" "f\tshare/X11/fonts/Type1/a.pfb"] \
    r-foot1 [list "d\tbin" "f\tbin/foot" "d\tshare/fontsx" "f\tshare/doc/fonts/README"] \
    r-foot2 [list "d\tbin" "f\tbin/foot" "f\tshare/doc/foot/fonts.txt"]]
proc ::kit::system::Paths {root} { return [dict get $::paths $root] }
ok "the same kits: no font change" {![::kit::system::FontsChanged {{noto 1 r-noto1} {foot 1 r-foot1}} {{noto 1 r-noto1} {foot 1 r-foot1}}]}
ok "a kit without fonts changed: no font change (share/fontsx and a README under doc are no fonts)" \
    {![::kit::system::FontsChanged {{noto 1 r-noto1} {foot 1 r-foot1}} {{noto 1 r-noto1} {foot 2 r-foot2}}]}
ok "a font kit changed: a font change" {[::kit::system::FontsChanged {{noto 1 r-noto1}} {{noto 2 r-noto2}}]}
ok "a font kit came (the first view: none before)" {[::kit::system::FontsChanged {} {{noto 1 r-noto1}}]}
ok "a font kit went" {[::kit::system::FontsChanged {{noto 1 r-noto1} {foot 1 r-foot1}} {{foot 1 r-foot1}}]}
ok "fonts under share/X11/fonts count too" {[::kit::system::FontsChanged {} {{type1 1 r-type1}}]}

set f [open $work/fc w]; puts $f "#!/bin/sh\necho \"\$*\" >> $work/log"; close $f; file attributes $work/fc -permissions 0755
proc logged {} { global work; if {[catch {set fh [open $work/log]}]} { return {} }; set d [string trim [read $fh]]; close $fh; file delete $work/log; return [split $d \n] }
set ::env(KIT_FC_CACHE) $work/fc
::kit::system::FontCache
set got [logged]
ok "for a root: fc-cache --sysroot=ROOT --system-only --force" {$got eq [list "--sysroot=$work --system-only --force"]} $got
set ::kit::P(root) /
::kit::system::FontCache
ok "for the running system (root /): no --sysroot" {[logged] eq {{--system-only --force}}}
set ::kit::P(root) $work
ok "  nothing said when it worked" {$said eq {}} $said
set f [open $work/fc w]; puts $f "#!/bin/sh\necho 'Fontconfig error: out of space' >&2; exit 1"; close $f
::kit::system::FontCache
ok "fc-cache failing: said with its last words, nothing raised" {[llength $said] == 1 && [string match "*font cache was not made again: Fontconfig error: out of space" [lindex $said 0]]} $said
set said {}
unset ::env(KIT_FC_CACHE)
::kit::system::FontCache
ok "a view without fc-cache: nothing run, nothing said" {$said eq {}} $said
ok "afterSwitch makes it once the view and the defaults are down, before it stops for a root that is not running" \
    {[string match {*mount::activate*kit-defaults*FontsChanged $have $want*FontCache*if {$offline} return*} [string map {"\n" " "} [info body ::kit::system::afterSwitch]]]}
file delete -force $work
if {$fails} { exit 1 }
puts "all kit-system font cache checks passed"
