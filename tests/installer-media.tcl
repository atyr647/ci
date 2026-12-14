# Which disks the installer treats as the install medium, never offered as a place to install: the disk Ribbon's
# stick runs from (root=PARTUUID=, its live system mounted straight at /), and on an installed system the disk under
# its root, through LUKS and a btrfs subvolume. 0.1.2 found neither, so the stick it was started from was a choice
# on "Where to install". findmnt and blkid are stood in for; /proc/cmdline comes from a fake root.
#   tclsh8.6 tests/installer-media.tcl
set repo [file normalize [file join [file dirname [info script]] ..]]
set R [file join [expr {[info exists env(TMPDIR)] ? $env(TMPDIR) : "/tmp"}] ribbon-media-[pid]]
file delete -force $R
file mkdir $R/proc
set env(RIBBON_PROBE_ROOT) $R
unset -nocomplain env(RIBBON_PROBE_MEDIA) env(RIBBON_PROBE_DISKS)
set B $repo/srcpkgs/ribbon-installer/files/backend
source $B/common.tcl
source $B/disks.tcl

set fail 0; set n 0
proc check {desc cond} {
    incr ::n
    if {[uplevel 1 [list expr $cond]]} { puts "  ok   $desc" } else { puts "  FAIL $desc"; set ::fail 1 }
}
# findmnt SOURCE for each mount point; anything else says nothing
set ::mounts {}
proc ::rb::out {args} {
    if {[lindex $args 0] eq "findmnt" && [dict exists $::mounts [lindex $args end]]} { return [dict get $::mounts [lindex $args end]] }
    return ""
}
proc rows {spec} {
    set out {}
    foreach {name type pk} $spec { lappend out [dict create NAME $name PATH /dev/$name TYPE $type PKNAME $pk] }
    return $out
}
proc cmdline {text} { set f [open $::R/proc/cmdline w]; puts $f $text; close $f }

# Ribbon's stick (sdb) beside an NVMe disk with Windows and a SATA disk
set pc [rows {nvme0n1 disk {} nvme0n1p1 part nvme0n1 nvme0n1p3 part nvme0n1 sda disk {} sda1 part sda
    sdb disk {} sdb1 part sdb sdb2 part sdb sdb3 part sdb}]
cmdline "root=PARTUUID=b8adc9e0-c91d-440e-8981-b41b0d117c62 rw init=/usr/lib/ribbon/init quiet loglevel=3"
set ::mounts {/ /dev/sdb2}
check "the stick a live system runs from is the install medium" {[::rb::disk::media_disks $pc] eq "sdb"}
set ::mounts {/ /dev/sdb2 /run/initramfs/live {}}
check "the internal disks are not" {"nvme0n1" ni [::rb::disk::media_disks $pc] && "sda" ni [::rb::disk::media_disks $pc]}

# an installed system on LUKS and a btrfs subvolume: its own disk is never a target either
set enc [rows {nvme0n1 disk {} nvme0n1p1 part nvme0n1 nvme0n1p2 part nvme0n1 root crypt nvme0n1p2 sda disk {}}]
cmdline "root=/dev/mapper/root rootflags=subvol=@ rw quiet"
set ::mounts {/ {/dev/mapper/root[/@]}}
check "an installed system's disk, under LUKS and a subvolume, is not offered" {[::rb::disk::media_disks $enc] eq "nvme0n1"}

# a root that is not a block device (a container's overlay) names no disk
set ::mounts {/ overlay}
check "an overlay root names no disk" {[::rb::disk::media_disks $pc] eq ""}

file delete -force $R
if {$fail} { exit 1 }
puts "installer medium: $n checks"
