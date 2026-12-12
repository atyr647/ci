# mount.tcl -- system kits as one merged erofs /usr view, and its atomic live switch (D57 C, D58 B:
# SYSTEM-UPDATES.md 8.3 and 7.2; HANDOFF "System updates: three points" 1 (b)).
#
# A system kit stays one signed .kit file carrying an uncompressed erofs image (KIT-FORMAT.md 8).  The
# view over a set of them is one small erofs *metadata* image, built here with mkfs.erofs's rebuild mode
# from the kits' images (each attached read-only as a loop device at its sealed offset); mounted with
# those images as its extra devices, it is the whole /usr in one mount, with native lookups (poc 19:
# 0.2 s to build over 32 kits, 11-16 ms to mount).  A new set of kits is a new view: built beside the
# old one, mounted at a staging point, and slid beneath the old one at /usr with kit-swapmount (mkkitfs
# package, src/swapmount.c: move_mount(MOVE_MOUNT_BENEATH) + lazy detach).  Every new lookup sees the
# new view at once; what running programs have open, mapped or as their cwd stays the old view until
# they let go, and the kernel then frees it -- with its loop devices, which are detached here right
# after mounting (autoclear: the kernel drops each one when its last user goes).
#
# Root only (kitd's system scope).  Needs util-linux (losetup, mount, mountpoint), erofs-utils' mkfs.erofs
# >= 1.9 (D68; KIT_EROFS_MIN lowers the floor, e.g. for 1.7.1 in tests: correct for plain images
# without xattrs only, SYSTEM-UPDATES.md 2.5), and kit-swapmount.
#
# The state directory (default /var/lib/kit/system/usr) holds, per view <n>:
#   view-<n>.erofs      the metadata image
#   view-<n>.devices    its devices in mkfs order, plain text (the initramfs reads it with busybox shell):
#                         ribbon-usr-view 1
#                         kit <TAB> <path> <TAB> <offset> <TAB> <length> <TAB> <root> <TAB> <name> <TAB> <version>
#   view-<n>.kept       the libraries it keeps (below), a small plain erofs image, when there are any
#   view-<n>.caches     the view's caches (below), a small plain erofs image: its last device
#   current             the number of the view /usr shows (written once the switch is done)
#
# The view's caches: files that many kits feed and no kit can ship, because each is made from what every kit of the
# view brings (decision 191): GSettings' compiled schemas (share/glib-2.0/schemas/gschemas.compiled; without it a GTK
# program aborts at its first setting), gdk-pixbuf's list of image loaders (lib/gdk-pixbuf-2.0/2.10.0/loaders.cache)
# and the MIME database (share/mime: mime.cache, globs2, magic, ...). They are made when a view is built, by the view's
# own programs run through its own loader (nothing of the machine that builds it), into an image of their own that the
# view takes as its last device, so on those paths it wins over any kit. A view without the programs gets no caches.
#
# The libraries a view keeps (D67 B, decision 86): a shared library that a change takes away (a versioned one, under
# lib/: libfoo.so.1 when libfoo.so.2 replaces it) stays while a running program maps a file of its kit's old version,
# so that program can still load "its" library or plugin later.  At a live switch the view at TARGET is read as the
# processes map it (/proc/*/maps, under TARGET, whichever view they hold): every kit of the old view that the new one
# changes or drops, whose files a process maps, gives its versioned libraries that the new view lacks to an image of
# their own (view-<n>.kept, with view-<n>.kept.pids: the processes it is kept for), a device of the new view before its
# caches.  Each later switch asks again (those processes, or any that maps a kept library), so they go with the first
# change after the last such program ends, and at the latest with the first after a restart.
#
#   ::kit::mount::kits KITS              check KITS (a list of {path root}) -> list of dicts
#   ::kit::mount::build KITS FILE        the metadata image FILE (+ FILE's .devices) over KITS
#   ::kit::mount::stage FILE DIR         mount the view FILE (and its .devices) read-only at DIR
#   ::kit::mount::activate KITS TARGET   build, stage and swap in a new view at TARGET: the live switch
#   ::kit::mount::restore TARGET         mount the current view at TARGET again (boot, recovery)

namespace eval ::kit::mount {
    variable state [::kit::env KIT_USR_VIEWS /var/lib/kit/system/usr]
    variable minErofs {1 9}     ;# D68 (A): erofs-utils 1.9 or later, KIT_EROFS_MIN overrides
    variable keep 2             ;# views kept: the current one and the one before it
    variable root ""            ;# the root the kits' paths are written relative to: "" for the running system, a target
                                ;# root's path when kits are installed into one (kitd --root): its device lists then name
                                ;# the kits as that system will see them, which is how the initramfs reads them
}

proc ::kit::mount::Tool {name env} {
    set p [::kit::env $env]
    if {$p ne ""} { return $p }
    if {$name eq "kit-swapmount"} {
        if {[info exists ::kit::libdir] && [file executable [file join $::kit::libdir kit-swapmount]]} {
            return [file join $::kit::libdir kit-swapmount]
        }
        if {[file executable /usr/lib/ribbon/kit/kit-swapmount]} { return /usr/lib/ribbon/kit/kit-swapmount }
    }
    set p [lindex [auto_execok $name] 0]
    if {$p eq ""} { ::kit::fail 2 "$name is not installed (the merged /usr view needs it)" }
    return $p
}

# exec, with the tool's own message (and nothing of Tcl's) in the error
proc ::kit::mount::Run {args} {
    if {[catch {exec {*}$args 2>@1} out opts]} {
        ::kit::fail 1 "[file tail [lindex $args 0]]: [string trim $out]"
    }
    return $out
}

# erofs-utils' version as {major minor}; {0 0} when it has no --version (1.7 and older)
proc ::kit::mount::ErofsVersion {} {
    catch {exec [Tool mkfs.erofs KIT_MKFS_EROFS] -V 2>@1} out
    if {[regexp -line {^mkfs\.erofs[^0-9\n]*([0-9]+)\.([0-9]+)} $out -> ma mi]} { return [list $ma $mi] }
    return {0 0}
}

proc ::kit::mount::CheckErofs {} {
    variable minErofs
    set min $minErofs
    set o [::kit::env KIT_EROFS_MIN]
    if {$o ne ""} {
        if {![regexp {^([0-9]+)(?:\.([0-9]+))?$} $o -> a b]} { ::kit::fail 2 "KIT_EROFS_MIN must be MAJOR.MINOR" }
        set min [list $a [expr {$b eq "" ? 0 : $b}]]
    }
    lassign [ErofsVersion] ma mi
    lassign $min a b
    if {$ma < $a || ($ma == $a && $mi < $b)} {
        set have [expr {$ma == 0 ? "older than 1.8 (no --version)" : "$ma.$mi"}]
        ::kit::fail 2 "erofs-utils $a.$b or later is needed to build the /usr view (D68); this mkfs.erofs is $have"
    }
}

proc ::kit::mount::LoadKitfmt {} {
    if {![llength [info commands ::kitfmt::Frame]]} {
        uplevel #0 [list source [file join [::kit::kitfmtDir] kitfmt.tcl]]
    }
}

# Each kit: a sealed system kit whose seal names the root kit's records hold (the kit installed is the
# kit checked), with an erofs image at a 4 KiB-aligned offset inside the file.  The seal is read
# without Metakit (KIT-FORMAT.md 1.1); the image's segments were verified when the kit was installed.
proc ::kit::mount::kits {kits} {
    LoadKitfmt
    if {![llength $kits]} { ::kit::fail 2 "a /usr view needs at least one system kit" }
    set out {}
    set seen {}
    foreach k $kits {
        lassign $k path root
        set path [file normalize $path]
        if {[catch {::kitfmt::Frame $path} fr]} { ::kit::fail 1 "$path: $fr" }
        set st [dict get $fr st]
        set name [dict get $st name]
        if {[dict get $st kind] ne "system"} { ::kit::fail 1 "$name ($path) is not a system kit" }
        if {$root eq "" || [dict get $st root] ne $root} {
            ::kit::fail 1 "$name ($path): its seal's root is [dict get $st root], not the installed $root"
        }
        set img [dict get $st image]
        if {$img eq "" || [dict get $img fs] ne "erofs"} { ::kit::fail 1 "$name ($path) carries no erofs image" }
        set off [dict get $img offset] ; set len [dict get $img length]
        if {$off % 4096 || $len % 4096 || $off < [dict get $fr storeStart] || $off + $len > [file size $path]} {
            ::kit::fail 1 "$name ($path): the image at $off+$len is not 4 KiB-aligned inside the kit's store"
        }
        if {[dict exists $seen $name]} { ::kit::fail 1 "$name is in the view twice ([dict get $seen $name] and $path)" }
        dict set seen $name $path
        lappend out [dict create path $path root $root name $name version [dict get $st version] offset $off length $len]
    }
    return $out
}

proc ::kit::mount::Attach {k} {
    return [Losetup --offset [dict get $k offset] --sizelimit [dict get $k length] [dict get $k path]]
}

# A view's own image (a plain file) as a loop device.  Given the file, mount (util-linux 2.41 and later) makes none for
# erofs; the kernel then reads the file itself (CONFIG_EROFS_FS_BACKED_BY_FILE), and in that mode it refuses devices
# that are not files, which the kits are (their images lie at an offset in a .kit).
proc ::kit::mount::AttachImage {file} {
    return [Losetup $file]
}

proc ::kit::mount::Losetup {args} {
    set lo [Tool losetup KIT_LOSETUP]
    set args [list --find --show --read-only {*}$args]
    # direct I/O: the image's bytes are cached once, not once for the loop and once for the .kit file.  losetup
    # attaches first and sets direct I/O after, so a refusal of direct I/O can leave a device attached that it
    # named on stdout: that one is detached before the plain attach
    if {[catch {exec $lo --direct-io=on {*}$args 2>/dev/null} dev]} {
        foreach l [split $dev \n] {
            if {[regexp {^\s*(/dev/loop[0-9]+)\s*$} $l -> d]} { catch {exec $lo -d $d 2>/dev/null} }
        }
        set dev [Run $lo {*}$args]
    }
    return [string trim $dev]
}

proc ::kit::mount::Detach {devs} {
    foreach d $devs { catch {exec [Tool losetup KIT_LOSETUP] -d $d 2>/dev/null} }
}

# What one kit's image holds: a list of {type path} (type d, f, l, ... as find's %y; path relative to /usr).  The image
# is mounted alone, read-only, for the walk.  For a kit that is verified and in the store (system.tcl beforeSwitch).
proc ::kit::mount::listing {path root} {
    variable state
    set k [lindex [kits [list [list $path $root]]] 0]
    set dir [file join $state list-[pid]]
    file mkdir $dir
    set dev [Attach $k]
    set mounted 0
    try {
        Run [Tool mount KIT_MOUNT] -i -t erofs -o ro $dev $dir
        set mounted 1
        set raw [exec find $dir -mindepth 1 -printf {%y\t%P\0}]
    } finally {
        if {$mounted} { catch {exec [Tool umount KIT_UMOUNT] $dir} }
        Detach [list $dev]
        catch {file delete $dir}
    }
    set out {}
    foreach e [split [string trimright $raw \0] \0] {
        set t [string first \t $e]
        lappend out [list [string range $e 0 [expr {$t - 1}]] [string range $e [expr {$t + 1}] end]]
    }
    return $out
}

proc ::kit::mount::DevicesText {list} {
    set t "ribbon-usr-view 1\n"
    variable root
    foreach k $list {
        set path [dict get $k path]
        if {$root ne "" && [string first $root/ $path] == 0} { set path [string range $path [string length $root] end] }
        append t [join [list kit $path [dict get $k offset] [dict get $k length] [dict get $k root] \
            [dict get $k name] [dict get $k version]] \t] \n
    }
    return $t
}

proc ::kit::mount::ReadDevices {file} {
    set f $file.devices
    if {![file exists $f]} { ::kit::fail 1 "$f is missing: the view $file can't be mounted" }
    set lines [split [string trimright [::kit::slurp $f utf-8] \n] \n]
    if {[lindex $lines 0] ne "ribbon-usr-view 1"} { ::kit::fail 1 "$f: not a /usr view's device list" }
    set out {}
    foreach l [lrange $lines 1 end] {
        set w [split $l \t]
        if {[llength $w] != 7 || [lindex $w 0] ne "kit"} { ::kit::fail 1 "$f: bad line '$l'" }
        lassign $w - path off len root name version
        if {$::kit::mount::root ne ""} { set path $::kit::mount::root$path }
        lappend out [dict create path $path offset $off length $len root $root name $name version $version]
    }
    return $out
}

# The metadata image over KITS (in this order: on a path two kits both have, the later one wins in
# mkfs.erofs's rebuild mode, which is why a view never holds one kit twice).  Written beside FILE and
# renamed into place with its .devices, so FILE is either the whole view or absent.
proc ::kit::mount::build {kits file {extra {}}} {
    CheckErofs
    set list [concat [kits $kits] $extra]
    file mkdir [file dirname $file]
    set devs {}
    set tmp $file.tmp[pid]
    try {
        foreach k $list { lappend devs [Attach $k] }
        file delete -force $tmp
        Run [Tool mkfs.erofs KIT_MKFS_EROFS] --quiet $tmp {*}$devs
        ::kit::spit $file.devices [DevicesText $list]
        file rename -force $tmp $file
        ::kit::durable $file $file.devices
    } finally {
        Detach $devs
        file delete -force $tmp
    }
    return $list
}

# Mount the view FILE read-only at DIR: its kits' images attached in the order of FILE.devices, the
# view's own device option list naming them, then detached again (autoclear: the mount holds them).
# Returns the devices of the view.
proc ::kit::mount::stage {file dir} {
    set list [ReadDevices $file]
    set devs {}
    try {
        foreach k $list { lappend devs [Attach $k] }
        set opts ro
        foreach d $devs { append opts ,device=$d }
        set vdev [AttachImage $file]
        lappend devs $vdev
        file mkdir $dir
        Run [Tool mount KIT_MOUNT] -i -t erofs -o $opts $vdev $dir
    } finally {
        Detach $devs
    }
    return $list
}

proc ::kit::mount::IsMountpoint {dir} {
    return [expr {![catch {exec [Tool mountpoint KIT_MOUNTPOINT] -q $dir}]}]
}

proc ::kit::mount::Current {} {
    variable state
    set f [file join $state current]
    if {![file exists $f]} { return "" }
    set n [string trim [::kit::slurp $f]]
    if {![string is digit -strict $n]} { ::kit::fail 1 "$f does not hold a view number" }
    return $n
}

proc ::kit::mount::ViewFile {n} { variable state ; return [file join $state view-$n.erofs] }

# The live switch: a new view over KITS replaces the one at TARGET in one step.  TARGET that is not a
# mount point yet (the first view, or a test) gets the view moved onto it instead.  On any failure
# before the swap nothing visible changed, and the new view's files are removed again.
proc ::kit::mount::activate {kits target} {
    variable state
    set cur [Current]
    set n [expr {$cur eq "" ? 1 : $cur + 1}]
    while {[file exists [ViewFile $n]]} { incr n }   ;# leftovers of an interrupted switch stay for inspection
    set file [ViewFile $n]
    set stage [file join $state stage-$n]
    set list [build $kits $file]
    set swapped 0
    try {
        stage $file $stage
        # the libraries kept for running programs, and the caches made from the view as staged: the view is then built
        # again with them as its last devices
        set extra {}
        if {[set k [Kept $target $stage $file $n]] ne ""} { lappend extra $k }
        if {[set c [Caches $stage $file $n]] ne ""} { lappend extra $c }
        if {[llength $extra]} {
            Run [Tool umount KIT_UMOUNT] $stage
            set list [build $kits $file $extra]
            stage $file $stage
        }
        if {[IsMountpoint $target]} {
            file stat $stage s
            set dev $s(dev)
            if {[catch {exec [Tool kit-swapmount KIT_SWAPMOUNT] $stage $target 2>@1} out opts]} {
                set code [lindex [dict get $opts -errorcode] end]
                if {[lindex [dict get $opts -errorcode] 0] eq "CHILDSTATUS" && $code == 3} {
                    # beneath the old view already: finish by detaching the old view
                    Run [Tool umount KIT_UMOUNT] -l $target
                } else {
                    ::kit::fail 1 "kit-swapmount: [string trim $out]"
                }
            }
            file stat $target s
            if {$s(dev) != $dev} { ::kit::fail 1 "$target does not show the new view after the switch" }
        } else {
            file mkdir $target
            Run [Tool mount KIT_MOUNT] --move $stage $target
        }
        set swapped 1
        ::kit::spit [file join $state current] $n\n
        ::kit::durable [file join $state current]
    } finally {
        if {!$swapped} {
            catch {exec [Tool umount KIT_UMOUNT] $stage 2>/dev/null}
            file delete -force $file $file.devices [CachesFile $file] [KeptFile $file] [KeptPids [KeptFile $file]]
        }
        catch {file delete $stage}
    }
    Prune $n
    return [dict create view $n file $file kits $list]
}

proc ::kit::mount::CachesFile {file} { return [file rootname $file].caches }
proc ::kit::mount::KeptFile {file} { return [file rootname $file].kept }

# ---- the libraries a view keeps (D67) ----------------------------------------------------------------------------------
# What processes map under TARGET, whichever view they hold: a dict of path (as they name it) -> {pid start} each, where
# start is the process's start time (/proc/PID/stat), which tells a process from a later one with its number.
proc ::kit::mount::Mapped {target} {
    set proc [::kit::env KIT_PROC /proc]
    set out [dict create]
    foreach m [glob -nocomplain -directory $proc {[0-9]*/maps}] {
        set pid [file tail [file dirname $m]]
        if {[catch {::kit::slurp $m} text] || [set st [Started $pid]] eq ""} continue
        foreach line [split $text \n] {
            # address perms offset device inode path (a path may hold spaces)
            if {![regexp {^\S+\s+\S+\s+\S+\s+\S+\s+\d+\s+(.+)$} $line -> p]} continue
            set p [regsub { \(deleted\)$} [string trim $p] {}]
            if {[string first $target/ $p] != 0} continue
            if {![dict exists $out $p] || [list $pid $st] ni [dict get $out $p]} { dict lappend out $p [list $pid $st] }
        }
    }
    return $out
}
# PID's start time, or "" when there is no such process
proc ::kit::mount::Started {pid} {
    if {[catch {::kit::slurp [file join [::kit::env KIT_PROC /proc] $pid stat]} st]} { return "" }
    # the fields after the command's name (which may hold spaces and brackets): starttime is the 22nd field
    set rest [split [string trim [string range $st [string last ")" $st]+1 end]]]
    return [lindex $rest 19]
}
proc ::kit::mount::KeptPids {file} { return $file.pids }

# What one device of a view holds: {type path} as listing gives it (a kit), or its own image's (a view's local image).
proc ::kit::mount::DeviceListing {k} {
    if {[dict get $k root] ne "local"} { return [listing [dict get $k path] [dict get $k root]] }
    variable state
    set dir [file join $state list-[pid]]
    file mkdir $dir
    set dev [AttachImage [dict get $k path]]
    set mounted 0
    try {
        Run [Tool mount KIT_MOUNT] -i -t erofs -o ro $dev $dir
        set mounted 1
        set raw [exec find $dir -mindepth 1 -printf {%y\t%P\0}]
    } finally {
        if {$mounted} { catch {exec [Tool umount KIT_UMOUNT] $dir} }
        Detach [list $dev]
        catch {file delete $dir}
    }
    return [lmap e [split [string trimright $raw \0] \0] { split $e \t }]
}

# The new view FILE (number N, staged at STAGE) replacing the one at TARGET: the device entry of the libraries it keeps,
# or "".  Beside the image, FILE.kept.pids lists the processes it keeps them for ("PID START" a line): the next switch
# keeps them again while one of those still runs, or while some process maps one of them.
proc ::kit::mount::Kept {target stage file n} {
    set cur [Current]
    if {$cur eq "" || ![IsMountpoint $target] || ![file exists [ViewFile $cur]]} { return "" }
    set mapped [Mapped $target]
    set roots [lmap k [ReadDevices $file] { dict get $k root }]
    set keep {} ; set pids {}
    foreach k [ReadDevices [ViewFile $cur]] {
        # the kits the new view has as they are, and the old view's caches, keep nothing
        if {[dict get $k root] in $roots && [dict get $k root] ne "local"} continue
        if {[dict get $k name] eq "view-caches"} continue
        set users {}
        if {[dict get $k name] eq "view-kept"} {
            # the processes the old view kept them for, those still running
            catch {
                foreach l [split [::kit::slurp [KeptPids [dict get $k path]]] \n] {
                    lassign $l pid st
                    if {$pid ne "" && [Started $pid] eq $st && [list $pid $st] ni $users} { lappend users [list $pid $st] }
                }
            }
        }
        if {[catch {DeviceListing $k} list]} continue
        foreach e $list {
            lassign $e type p
            if {$type ne "f" || ![dict exists $mapped [file join $target $p]]} continue
            foreach u [dict get $mapped [file join $target $p]] { if {$u ni $users} { lappend users $u } }
        }
        if {![llength $users]} continue
        set some 0
        foreach e $list {
            lassign $e type p
            if {$type ni {f l} || ![regexp {^lib/(.*/)?[^/]+\.so\.[0-9][^/]*$} $p]} continue
            if {![catch {file lstat [file join $stage $p] x}]} continue
            lappend keep $p ; set some 1
        }
        if {$some} { foreach u $users { if {$u ni $pids} { lappend pids $u } } }
    }
    if {![llength $keep]} { return "" }
    set img [KeptFile $file]
    set out $img.d
    file delete -force $out $img
    try {
        # copied from the old view, which TARGET still shows
        foreach p [lsort -unique $keep] {
            set from [file join $target $p] ; set to [file join $out $p]
            file mkdir [file dirname $to]
            if {[file type $from] eq "link"} { file link -symbolic $to [file readlink $from] } else { file copy $from $to }
        }
        Run [Tool mkfs.erofs KIT_MKFS_EROFS] --quiet -Enoinline_data -T0 --all-root $img $out
        ::kit::spit [KeptPids $img] [join [lmap u [lsort -unique $pids] { join $u " " }] \n]\n
    } finally {
        file delete -force $out
    }
    return [dict create path [file normalize $img] root local name view-kept version $n offset 0 length [file size $img]]
}

# The view FILE's caches (see the head of this file), made from it as staged at STAGE.  Returns the device entry of
# their image (a dict as kits returns), or "" when the view has nothing to make them with.
proc ::kit::mount::Caches {stage file n} {
    set ld [file join $stage lib ld-linux-x86-64.so.2]
    if {![file exists $ld]} { return "" }
    set img [CachesFile $file]
    set out $img.d
    file delete -force $out $img
    file mkdir $out
    # a program of the view, with the view's own loader and libraries and nothing of this machine's environment
    set run [list env -i PATH=/usr/bin LC_ALL=C $ld --library-path [file join $stage lib]]
    try {
        set schemas [file join $stage share glib-2.0 schemas]
        set gcs [file join $stage bin glib-compile-schemas]
        if {[file executable $gcs] && [llength [glob -nocomplain -directory $schemas *.gschema.xml]]} {
            set to [file join $out share glib-2.0 schemas]
            file mkdir $to
            Run {*}$run $gcs --targetdir=$to $schemas
        }
        set ldir [file join $stage lib gdk-pixbuf-2.0 2.10.0 loaders]
        set gql [file join $stage bin gdk-pixbuf-query-loaders]
        if {[file executable $gql] && [llength [glob -nocomplain -directory $ldir *.so]]} {
            set run2 [linsert $run 2 GDK_PIXBUF_MODULEDIR=$ldir]
            # (its list on stdout; what it says of a loader it could not load is not part of it)
            if {[catch {exec {*}$run2 $gql 2>/dev/null} cache]} { ::kit::fail 1 "gdk-pixbuf-query-loaders: $cache" }
            # the loaders as the running system names them
            set cache [string map [list $stage/ /usr/] $cache]
            if {[string first /usr/lib/gdk-pixbuf-2.0/2.10.0/loaders/ $cache] < 0} {
                ::kit::fail 1 "gdk-pixbuf-query-loaders listed no loader of the view"
            }
            ::kit::spit [file join $out lib gdk-pixbuf-2.0 2.10.0 loaders.cache] $cache\n
        }
        set pkgs [file join $stage share mime packages]
        set umd [file join $stage bin update-mime-database]
        if {[file executable $umd] && [llength [glob -nocomplain -directory $pkgs *.xml]]} {
            set to [file join $out share mime]
            file mkdir $to/packages
            foreach x [glob -directory $pkgs *.xml] { file copy $x $to/packages/ }
            Run {*}$run $umd $to
            # the packages are the kits' own; only what was made from them is the caches'
            file delete -force $to/packages
        }
        if {![llength [glob -nocomplain -directory $out *]]} { return "" }
        Run [Tool mkfs.erofs KIT_MKFS_EROFS] --quiet -Enoinline_data -T0 --all-root $img $out
    } finally {
        file delete -force $out
    }
    return [dict create path [file normalize $img] root local name view-caches version $n offset 0 length [file size $img]]
}

# Old views' files: the kernel keeps what a lazily detached view still uses, open or not
proc ::kit::mount::Prune {n} {
    variable keep
    foreach f [glob -nocomplain -directory $::kit::mount::state view-*.erofs] {
        if {[regexp {view-([0-9]+)\.erofs$} $f -> m] && $m <= $n - $keep} {
            file delete -force $f $f.devices [CachesFile $f] [KeptFile $f] [KeptPids [KeptFile $f]]
        }
    }
}

# Mount the current view at TARGET (after a boot, or to repair): what the initramfs does in shell.
proc ::kit::mount::restore {target} {
    set n [Current]
    if {$n eq ""} { ::kit::fail 1 "there is no /usr view yet" }
    set list [stage [ViewFile $n] $target]
    return [dict create view $n file [ViewFile $n] kits $list]
}
