# text-access.tcl - shell/text.tcl's text::access (Settings → Accessibility as Ribbon's own apps and the shell take
# it) with no display: tclsh8.6 tests/text-access.tcl ROOT (ROOT: ribbon-desktop/files). Exits 1 on any failure.
set D [lindex $argv 0]
set fails 0
proc check {what cond} { global fails; if {[uplevel #0 [list expr $cond]]} { puts "  ok   $what" } else { puts "  FAIL $what"; incr fails } }
set T [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] text-access-[pid]]
file mkdir [file join $T ribbon]
set ::env(XDG_CONFIG_HOME) $T
source -encoding utf-8 [file join $D shell text.tcl]
proc spit {text} {
	# as access.tcl writes: a new file renamed over the old one
	set f [file join $::T ribbon access.conf]
	set h [open $f.new w]; puts -nonewline $h $text; close $h; file rename -force $f.new $f
}
check "no access.conf: neither" {[text::access] eq {contrast 0 motion 0} && ![text::reduce_motion] && ![text::high_contrast]}
spit "TEXT_SCALE=150\nHIGH_CONTRAST=yes\nREDUCE_MOTION=\"yes\"\n"
check "HIGH_CONTRAST=yes and a quoted REDUCE_MOTION=\"yes\": both" {[text::high_contrast] && [text::reduce_motion]}
spit "TEXT_SCALE=150\nHIGH_CONTRAST=no\nREDUCE_MOTION=yes\n"
check "a change in the same second is seen (the file is a new one)" {![text::high_contrast] && [text::reduce_motion]}
spit "HIGH_CONTRAST=maybe\nREDUCE_MOTION=yes; rm -rf /\n"
check "values that are not yes or no: neither" {![text::high_contrast] && ![text::reduce_motion]}
file delete [file join $T ribbon access.conf]
check "the file gone: neither" {![text::high_contrast] && ![text::reduce_motion]}
# text::parse reads a font collection as its first font: a TrueType file found here, wrapped as a one-font .ttc
# (the 16-byte ttcf header, table offsets moved by 16), reads the same as the file
set ttf ""
foreach dir {/usr/share/fonts} { catch { set ttf [lindex [lsort [exec find $dir -name *.ttf -size -2M]] 0] } }
if {$ttf ne ""} {
	set h [open $ttf rb]; set raw [read $h]; close $h
	binary scan $raw @4Su n
	set out [binary format a4IIIa12 ttcf 0x00010000 1 16 [string range $raw 0 11]]
	for {set i 0} {$i < $n} {incr i} {
		binary scan $raw @[expr {12 + 16 * $i}]a8IuIu head off len
		append out $head [binary format II [expr {$off + 16}] $len]
	}
	append out [string range $raw [expr {12 + 16 * $n}] end]
	set h [open [file join $T one.ttc] wb]; puts -nonewline $h $out; close $h
	set a [text::parse $ttf]
	check "a .ttc reads as its first font ([file tail $ttf])" {![catch {text::parse [file join $::T one.ttc]} ::b] && \
		[dict get $::b upem] == [dict get $::a upem] && [dict get $::b cmap] eq [dict get $::a cmap] && [dict get $::b hmtx] eq [dict get $::a hmtx]}
} else {
	puts "  skip a .ttc reads as its first font (no .ttf under /usr/share/fonts)"
}
file delete -force $T
if {$fails} { puts "text::access: $fails failed"; exit 1 }
puts "text::access: all passed"
