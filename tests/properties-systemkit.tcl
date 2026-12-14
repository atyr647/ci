# Properties on a system kit (srcpkgs/ribbon-desktop/files/properties/kitlink.tcl, system_installed, usedby_of,
# system_kit; ribbon-kit's scope.tcl pending): its facts come from the machine's set (kitd's /var/lib/kit, readable
# by everyone, here a fake under KIT_SYSTEM_ROOT): installed for everyone, its services, the kits locked to it
# (versions kept for a rewind left out), the version before it when it takes effect at the restart (this boot's
# record only); a person's own kit of the name comes first, and only a system kit's change goes to kitd.
# Needs tclsh8.6 only: no Mk4tcl, root, bus or display.
set top [file dirname [file dirname [file normalize [info script]]]]
set T [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] props-systemkit-[pid]]
file mkdir $T/home $T/sys/var/lib/kit/store
set ::env(HOME) $T/home
foreach v {XDG_DATA_HOME XDG_CACHE_HOME XDG_CONFIG_HOME KIT_CONF} { unset -nocomplain ::env($v) }
set ::env(KIT_CONF) $T/kit.conf
set ::env(KIT_SYSTEM_ROOT) $T/sys
set ::env(KIT_BOOT_ID_FILE) $T/boot_id
set ::env(KIT_LIB) $top/srcpkgs/ribbon-kit/files/lib
set ::appdir $top/srcpkgs/ribbon-desktop/files/properties
proc spit {p d} { file mkdir [file dirname $p]; set f [open $p w]; fconfigure $f -encoding utf-8; puts -nonewline $f $d; close $f }
spit $T/boot_id "boot-now\n"
set fails 0
proc ok {what cond {detail ""}} { global fails; if {[uplevel 1 [list expr $cond]]} { puts "  ok   $what" } else { puts "  FAIL $what $detail"; incr fails } }

# the machine's set: D-Bus 1.16.2 (1.16.0 kept for a rewind), OpenSSL, and curl, git, NetworkManager locked to them
proc info_ {name short version needs {effects {}}} {
	dict create name $name version $version short $short kind system summary "$short" size 2400000 fields {} needs $needs \
		provides {} perms {} entries {} effects $effects exports {} signer {} installed 1765000000 origin repo
}
set kits {
	org.freedesktop.dbus dbus 1.16.2 r-dbus2 user {} {{service dbus}}
	org.freedesktop.dbus dbus 1.16.0 r-dbus1 prev {} {{service dbus}}
	org.openssl.openssl openssl 3.0.13 r-ssl user {} {}
	se.curl.curl curl 8.11.1 r-curl user {{org.openssl.openssl {>=3.0}}} {}
	org.git-scm.git git 2.47.1 r-git user {{org.openssl.openssl {>=3.0}}} {}
	org.gnome.NetworkManager NetworkManager 1.50.0 r-nm user {{org.openssl.openssl {>=3.0 <3.1}} {org.freedesktop.dbus {}}} {{service NetworkManager}}
	org.gnome.NetworkManager NetworkManager 1.48.0 r-nm0 prev {{org.openssl.openssl {>=3.0}} {org.freedesktop.dbus {}}} {}
}
set active "ribbon-kit-active 1\ntxn\t1-1\n"
foreach {name short version root reason needs effects} $kits {
	append active "kit\t$name\t$version\t$root\t$reason\t0\n"
	spit $T/sys/var/lib/kit/store/$root/info [info_ $name $short $version $needs $effects]
	spit $T/sys/var/lib/kit/store/$root/kit [string repeat x [expr {[string length $name] * 1000}]]
}
foreach u {
	{se.curl.curl 8.11.1 org.openssl.openssl org.openssl.openssl 3.0.13}
	{org.git-scm.git 2.47.1 org.openssl.openssl org.openssl.openssl 3.0.13}
	{org.gnome.NetworkManager 1.50.0 org.openssl.openssl org.openssl.openssl 3.0.13}
	{org.gnome.NetworkManager 1.50.0 org.freedesktop.dbus org.freedesktop.dbus 1.16.2}
	{org.gnome.NetworkManager 1.48.0 org.openssl.openssl org.openssl.openssl 3.0.13}
} { append active "use\t[join $u \t]\n" }
spit $T/sys/var/lib/kit/active $active

namespace eval facts {}
source -encoding utf-8 $top/srcpkgs/ribbon-desktop/files/properties/facts.tcl
source -encoding utf-8 $top/srcpkgs/ribbon-desktop/files/properties/kitlink.tcl
ok "kit's library loads, with its scopes (scope.tcl) and its way to kitd (kitdc.tcl)" {[kitlink::load] && [info commands ::kit::scope::pending] ne "" && [info commands ::kit::kitdc::run] ne ""} $kitlink::why

set K [kitlink::installed openssl]
ok "a system kit by its short name: its facts, from the machine's set" {$K ne "" && [dict get $K name] eq "org.openssl.openssl" && [dict get $K version] eq "3.0.13"}
ok "  installed, for everyone (kind system), from Ribbon kits" {[dict get $K installed] && [dict get $K kitkind] eq "system" && [dict get $K source] eq "Ribbon kits"}
ok "  its .kit's size" {[dict get $K stored] == [string length org.openssl.openssl] * 1000} [dict get $K stored]
ok "  used by: the live kits locked to it, by name (case aside), with what each accepts and its size; the rewind's NetworkManager 1.48.0 left out" \
	{[dict get $K usedby] eq [list {curl 8.11.1 >=3.0 12000} {git 2.47.1 >=3.0 15000} {NetworkManager 1.50.0 {>=3.0 <3.1} 24000}]} [dict get $K usedby]
ok "  nothing waits for a restart" {[dict get $K restart] eq ""}
set K [kitlink::installed org.freedesktop.dbus]
ok "D-Bus: its services, from its manifest's effects" {[dict get $K services] eq {dbus}} [dict get $K services]
ok "  used by NetworkManager" {[lmap u [dict get $K usedby] { lindex $u 0 }] eq {NetworkManager}}
spit $T/sys/var/lib/kit/restart "boot boot-now\nkit org.freedesktop.dbus 1.16.2\n"
set K [kitlink::installed dbus]
ok "installed in this boot and taking effect at the restart: from the version kept (1.16.0) to this one" \
	{[dict get $K restart] eq {from 1.16.0 to 1.16.2}} [dict get $K restart]
spit $T/sys/var/lib/kit/restart "boot boot-before\nkit org.freedesktop.dbus 1.16.2\n"
ok "  a record from an earlier boot is spent (the restart happened)" {[dict get [kitlink::installed dbus] restart] eq ""}
ok "a name that is no system kit and none of this person's: nothing" {[kitlink::installed nosuch] eq ""}

ok "a system kit's change goes to kitd" {[kitlink::system_kit openssl] && [kitlink::system_kit org.freedesktop.dbus]}
ok "  a file never does, nor a name the machine doesn't have" {![kitlink::system_kit $T/sys/var/lib/kit/active] && ![kitlink::system_kit nosuch]}
proc ::kit::scope::system {verb words} { set ::asked [list $verb $words]; puts "kitd ran $verb"; return 0 }
proc ::kit::verbs::Mend {args} { set ::asked [list user $args]; return 0 }
set ::asked ""
lassign [kitlink::verb Mend openssl] code said
ok "  Repair on it runs kitd's mend for that kit, and what kitd printed is what the page says" {$code == 0 && $::asked eq {mend openssl} && $said eq "kitd ran mend"} "$code $::asked $said"
# this person's own kit of the same name (a user scope set) comes first, and stays theirs
file mkdir $T/home/.local/share/kit
spit $T/home/.local/share/kit/active "ribbon-kit-active 1\ntxn\t1-1\nkit\torg.openssl.openssl\t3.0.15\tu-ssl\tuser\t0\n"
spit $T/home/.local/share/kit/store/u-ssl/info [dict replace [info_ org.openssl.openssl openssl 3.0.15 {}] kind app]
ok "a person's own kit of the name is theirs: not routed to kitd" {![kitlink::system_kit openssl]}
set ::asked ""
kitlink::verb Mend openssl
ok "  and Repair stays in their scope" {[lindex $::asked 0] eq "user"} $::asked
file delete -force $T
if {$fails} { exit 1 }
puts "all Properties system kit checks passed"
