# ui.tcl - drawing for the Appearance app, on the Ribbon shell's rasteriser,
# the way the installer draws (srcpkgs/ribbon-installer/files/tk/ui.tcl):
# everything that doesn't move is composited into one photo per draw
# (rounded boxes, rings, swatches, thumbnails); text and icons are canvas
# items on top. Coordinates are the mockups' CSS pixels inside the
# 1100 x 720 window.
#
# Text is placed letter by letter where a browser puts it, by the shell's
# text.tcl (advances, kerning and tabular figures from the font file), so
# lines, centring and letter-spacing land where the mockups have them.

namespace eval ui {
	variable W 1100
	variable H 720
	variable ox 0          ;# where the window sits on the canvas
	variable oy 0
	variable cv ""         ;# the canvas
	variable img ""        ;# the photo boxes go into
	variable base ""       ;# this draw's photo
	variable img2 ""       ;# ... and the one above it (a dialog)
	variable behind ""     ;# photo of what is behind the window (its corners)
	variable argbwin ""    ;# the window, when it is ARGB (rbnalpha): see-through corners
	variable bx 0
	variable by 0
	variable hits {}       ;# {x0 y0 x1 y1 press ?drag? ?release?}
	variable wheels {}
	variable focusables {} ;# {id kind x y w h r script}
	variable focus ""
	variable kbd 0         ;# focus moved with the keyboard: show it
	variable dim 0         ;# 0..1: a dialog is open, the page is shaded
	variable caret 1
	variable caretfix ""   ;# scenes: "on" / "off" stops the blink
	variable drawno 0
	variable fonts
	# name: family, px size, ascent and descent (em) as the browser rounds
	# them for the line box
	array set fonts {
		i10s {{Ribbon Inter 600} 10 0.96875 0.2412}
		i11s {{Ribbon Inter 600} 11 0.96875 0.2412}
		i12  {{Ribbon Inter 400} 12 0.96875 0.2412}
		i12m {{Ribbon Inter 500} 12 0.96875 0.2412}
		i12s {{Ribbon Inter 600} 12 0.96875 0.2412}
		i12b {{Ribbon Inter 700} 12 0.96875 0.2412}
		i13  {{Ribbon Inter 400} 13 0.96875 0.2412}
		i13m {{Ribbon Inter 500} 13 0.96875 0.2412}
		i13s {{Ribbon Inter 600} 13 0.96875 0.2412}
		i14  {{Ribbon Inter 400} 14 0.96875 0.2412}
		i14m {{Ribbon Inter 500} 14 0.96875 0.2412}
		i14s {{Ribbon Inter 600} 14 0.96875 0.2412}
		sg16 {{Ribbon Space Grotesk 600} 16 0.984 0.292}
		sg17 {{Ribbon Space Grotesk 600} 17 0.984 0.292}
		sg22 {{Ribbon Space Grotesk 600} 22 0.984 0.292}
		sg24 {{Ribbon Space Grotesk 600} 24 0.984 0.292}
		sg28 {{Ribbon Space Grotesk 600} 28 0.984 0.292}
		sg32 {{Ribbon Space Grotesk 600} 32 0.984 0.292}
		sg37 {{Ribbon Space Grotesk 600} 37 0.984 0.292}
		sg58 {{Ribbon Space Grotesk 600} 58 0.984 0.292}
		mono10 {{Ribbon Mono} 10 0.928 0.236}
		mono12 {{Ribbon Mono} 12 0.928 0.236}
		mono12b {{Ribbon Mono Bold} 12 0.928 0.236}
		mono13 {{Ribbon Mono} 13 0.928 0.236}
		i10b {{Ribbon Inter 700} 10 0.96875 0.2412}
	}
	variable c
	array set c {}
	variable tk
	array set tk {}
	# Controls as canvas items (rbn::box's shared, pre-blended corner pieces) instead of pixels
	# in the draw's photo: Appearance's window and Settings turn it on (ui::canvas 1); the
	# other apps keep drawing everything into the photo
	variable oncv 0
	variable layerimg ""   ;# the photo the canvas items of this layer stand on
	variable layeritem ""  ;# its canvas item
	variable zabove ""     ;# the canvas item the next one goes just above (the photo, then the last one)
	variable regions {}    ;# this layer's canvas items: {x0 y0 x1 y1 ix0 iy0 ix1 iy1 fill how} (ui::record)
	variable lower {}      ;# the layers below this one: {item regions}
	variable snaps {}      ;# this draw's photos of what is below a box (rbn::box -under) and parts of pictures
	variable pills         ;# a segmented control's track painted on one colour, per place and colours
	array set pills {}
	variable strict 0      ;# 1: a box or picture over a canvas item that has to go into the photo is an error (tests)
}

# Draw controls as canvas items (ON 1) or into the photo (0).
proc ui::canvas {on} {
	variable oncv [expr {$on && [info commands ::rbn::box] ne ""}]
	variable strict [expr {[info exists ::env(RIBBON_UI_STRICT)] && $::env(RIBBON_UI_STRICT) eq "1"}]
}

proc ui::fonts {} {
	variable fonts
	foreach {k spec} [array get fonts] {
		lassign $spec fam px
		text::font ui_$k $fam $px
	}
}

# Settings → Accessibility, as Ribbon's own apps take it (shell/text.tcl reads ~/.config/ribbon/access.conf).
namespace eval ui {
	variable lastp ""      ;# the palette ui::colours was last given (ui::recolour)
}
# Reduce motion: an app's animation jumps to its end.
proc ui::reduce_motion {} { text::reduce_motion }
# High contrast: muted text halfway to the text colour, rules and rings 40 % of the way, the rest as the palette.
proc ui::high_contrast {} { text::high_contrast }

# The palette again, as access.conf now says (Settings → Accessibility after a change).
proc ui::recolour {} {
	variable lastp
	if {$lastp ne ""} { colours $lastp }
}

# The palette the app is drawn in (the theme being looked at).
proc ui::colours {p} {
	variable c
	variable lastp $p
	array unset c
	array set c [list bar [dict get $p BAR] field [dict get $p FIELD] pill [dict get $p PILL] \
		border [dict get $p BORDER] fg [dict get $p FG] muted [dict get $p MUTED] \
		accent [dict get $p ACCENT] ink [dict get $p ON_ACCENT] d1 [dict get $p DESK_TOP] \
		d2 [dict get $p DESK_BOTTOM] stripe [dict get $p DESK_STRIPE] stripea [dict get $p DESK_STRIPE_ALPHA]]
	if {[high_contrast]} {
		set c(muted) [mix $c(fg) $c(muted) 0.5]
		set c(border) [mix $c(fg) $c(border) 0.4]
	}
	set c(soft) [mix $c(accent) $c(bar) 0.16]
}

# a over b with alpha t
proc ui::mix {a b t} {
	lassign [raster::rgb $a] r1 g1 b1; lassign [raster::rgb $b] r2 g2 b2
	format #%02X%02X%02X [expr {round($r2 + ($r1 - $r2) * $t)}] [expr {round($g2 + ($g1 - $g2) * $t)}] [expr {round($b2 + ($b1 - $b2) * $t)}]
}

# A colour as drawn now (shaded while a dialog is open).
proc ui::col {hex} {
	variable dim
	if {$dim == 0} { return $hex }
	mix #000000 $hex $dim
}

# ---- text ------------------------------------------------------------------

# Where each letter of STR starts and the width: {x0 x1 ... width}.
proc ui::layout {f str {ls 0} {tnum 0}} {
	text::layout ui_$f $str $ls $tnum
}

proc ui::measure {f str {ls 0} {tnum 0}} {
	if {$str eq ""} { return 0 }
	lindex [layout $f $str $ls $tnum] end
}

# Greedy word wrap at WIDTH, as the browser does for normal text.
proc ui::wrap {f text width {ls 0}} {
	set lines {}; set cur ""
	foreach word [split $text " "] {
		set try [expr {$cur eq "" ? $word : "$cur $word"}]
		if {$cur ne "" && [measure $f $try $ls] > $width + 0.01} {
			lappend lines $cur; set cur $word
		} else { set cur $try }
	}
	lappend lines $cur
	return $lines
}

# The height of a line of F with line-height: normal (the browser rounds
# the ascent and the descent each to whole pixels).
proc ui::lhn {f} {
	variable fonts
	lassign $fonts($f) - px asc desc
	expr {round($asc * $px) + round($desc * $px)}
}

# The top of the content area of a line LH px tall that starts at TOP:
# centred (flex centring), or with FLOOR as line-height does it (the
# browser floors the half-leading above).
proc ui::lh {top f lh {floor 0}} {
	set hl [expr {($lh - [lhn $f]) / 2.0}]
	expr {$top + ($floor ? floor($hl) : $hl)}
}

# Text whose content area starts at TOP. ANCHOR w: x is the left edge,
# e: the right edge, c: the centre. Returns the width.
proc ui::text {x top str f colour {anchor w} {ls 0} {tags {}} {tnum 0}} {
	variable cv
	variable fonts
	variable tk
	if {$str eq ""} { return 0 }
	set xs [layout $f $str $ls $tnum]
	set w [lindex $xs end]
	switch $anchor { e { set x [expr {$x - $w}] } c { set x [expr {$x - $w / 2.0}] } }
	lassign $fonts($f) - px asc
	set base [expr {floor($top + round($asc * $px) + 0.5)}]
	if {![info exists tk($f)]} { set tk($f) [font metrics ui_$f -ascent] }
	set y [expr {$base - $tk($f)}]
	text::draw $cv $x $y ui_$f [col $colour] $str nw -ls $ls -tnum $tnum -tags [list page {*}$tags]
	return $w
}

# Uppercase section label (11 px, 600, 0.12em).
proc ui::label {x y t} {
	variable c
	text $x $y [string toupper $t] i11s $c(muted) w 1.32
}

# ---- shapes ----------------------------------------------------------------

proc ui::snap {x y w h} {
	set x0 [expr {round($x)}]; set y0 [expr {round($y)}]
	list $x0 $y0 [expr {round($x + $w) - $x0}] [expr {round($y + $h) - $y0}]
}

# A rounded box into this draw's photo: -fill #hex -radius r -ring {#hex w}
proc ui::box {x y w h args} {
	variable img
	array set o {-fill #000000 -radius 0 -ring {}}
	array set o $args
	lassign [snap $x $y $w $h] x y w h
	if {$w <= 0 || $h <= 0} return
	# over something on the canvas: on the canvas too
	if {[oncanvas] && [covered $x $y [expr {$x + $w}] [expr {$y + $h}]]} { cbox $x $y $w $h {*}[array get o]; return }
	set o(-fill) [col $o(-fill)]
	if {$o(-ring) ne ""} { lset o(-ring) 0 [col [lindex $o(-ring) 0]] }
	if {$o(-radius) == 0 && $o(-ring) eq ""} {
		$img put $o(-fill) -to $x $y [expr {$x + $w}] [expr {$y + $h}]
		return
	}
	raster::box $img $x $y $w $h -fill $o(-fill) -radius $o(-radius) {*}[expr {$o(-ring) ne "" ? [list -ring $o(-ring)] : ""}]
}

# The radius of a window's outer corner: 0 when labwc frames the window (its corners are the compositor's, so the
# content is square to the edges), R otherwise (an own frame, a scene's bare toplevel).
proc ui::outer_radius {r} {
	variable cv
	if {[info commands ::rbn::squared] ne "" && [::rbn::squared [winfo toplevel $cv]]} { return 0 }
	return $r
}

proc ui::hline {x0 x1 y colour} {
	variable img
	if {[oncanvas] && [covered [expr {round($x0)}] [expr {round($y)}] [expr {round($x1)}] [expr {round($y) + 1}]]} {
		variable cv
		$cv create rectangle [expr {round($x0)}] [expr {round($y)}] [expr {round($x1)}] [expr {round($y) + 1}] -fill [col $colour] -width 0 -tags {page znew}
		zplace
		set r [list [expr {round($x0)}] [expr {round($y)}] [expr {round($x1)}] [expr {round($y) + 1}]]
		record {*}$r {*}$r [col $colour] [list rect {*}$r [col $colour]]
		return
	}
	$img put [col $colour] -to [expr {round($x0)}] [expr {round($y)}] [expr {round($x1)}] [expr {round($y) + 1}]
}

# A shape at fractional coordinates (the mockups' miniature desktops): a
# rounded box filled with FILL at ALPHA, an inset ring {#hex width alpha},
# or a circle with the avatar's 150-degree gradient (-grad end-alpha).
proc ui::fbox {x y w h args} {
	variable img
	array set o {-fill #000000 -alpha 1 -radius 0 -ring {} -grad {} -snap 0}
	array set o $args
	if {$o(-snap)} {
		# laid out (not transformed): the browser snaps the box to whole
		# pixels, at least one wide
		set x0 [expr {round($x)}]; set y0 [expr {round($y)}]
		set w [expr {max(1, round($x + $w) - $x0)}]; set h [expr {max(1, round($y + $h) - $y0)}]
		set x $x0; set y $y0
	}
	set ix [expr {int(floor($x))}]; set iy [expr {int(floor($y))}]
	set fx [expr {$x - $ix}]; set fy [expr {$y - $iy}]
	set iw [expr {int(ceil($fx + $w))}]; set ih [expr {int(ceil($fy + $h))}]
	if {$iw <= 0 || $ih <= 0} return
	set fill [col $o(-fill)]
	set ring $o(-ring)
	if {$ring ne ""} { lset ring 0 [col [lindex $ring 0]] }
	set g [mem [list fbox $fx $fy $w $h $fill $o(-alpha) $o(-radius) $ring $o(-grad)] {
		lassign [raster::rgb $fill] fr fg fb
		lassign {0 0 0 0 1} rr rg rb rw ra
		if {$ring ne ""} { lassign $ring rc rw ra; if {$ra eq ""} { set ra 1 }; lassign [raster::rgb $rc] rr rg rb }
		set r $o(-radius)
		set x1 [expr {$fx + $w}]; set y1 [expr {$fy + $h}]
		set rows {}
		for {set j 0} {$j < $ih} {incr j} {
			set row {}
			for {set i 0} {$i < $iw} {incr i} {
				set px [expr {$i + 0.5}]; set py [expr {$j + 0.5}]
				set co [raster::rbox $px $py $fx $fy $x1 $y1 $r]
				if {$co <= 0} { lappend row 0 0 0 0; continue }
				set fa $o(-alpha)
				if {$o(-grad) ne ""} {
					set t [expr {(($px - $fx - $w / 2.0) * 0.5 + ($py - $fy - $h / 2.0) * 0.8660254037844386) / ($w * 0.5 + $h * 0.8660254037844386) + 0.5}]
					set fa [expr {1.0 + ($o(-grad) - 1.0) * min(1.0, max(0.0, $t))}]
				}
				set ci 0
				if {$rw > 0} {
					set ci [expr {$co - [raster::rbox $px $py [expr {$fx + $rw}] [expr {$fy + $rw}] [expr {$x1 - $rw}] [expr {$y1 - $rw}] [expr {max(0.0, $r - $rw)}]]}]
				}
				# the ring (an inset shadow) over the fill
				set a1 [expr {$co * $fa}]; set a2 [expr {$ci * $ra}]
				set a [expr {$a2 + $a1 * (1 - $a2)}]
				if {$a <= 0} { lappend row 0 0 0 0; continue }
				set k [expr {$a2 / $a}]
				lappend row [expr {int($rr * $k + $fr * (1 - $k) + 0.5)}] [expr {int($rg * $k + $fg * (1 - $k) + 0.5)}] \
					[expr {int($rb * $k + $fb * (1 - $k) + 0.5)}] [expr {int(min(1.0, $a) * 255 + 0.5)}]
			}
			lappend rows $row
		}
		raster::png $iw $ih $rows
	}]
	blit $g 0 0 $iw $ih $ix $iy
}

# Only a ring (CSS inset box-shadow), composited over what is there.
proc ui::ring {x y w h r colour width {alpha 1}} {
	variable img
	lassign [snap $x $y $w $h] x y w h
	# on the canvas: rbn::box's ring alone, see-through inside (one past the photo's edge: its
	# picture, cut there)
	if {[oncanvas] && $x >= 0 && $y >= 0 && $x + $w <= [image width $img] && $y + $h <= [image height $img]} {
		cbox $x $y $w $h -fill "" -radius $r -inset [list $colour $width $alpha]
		return
	}
	set colour [col $colour]
	# in the app's own colours, the same every start: kept on disk
	set g [raster::cached [list ring $w $h $r $colour $width $alpha] {
		lassign [raster::rgb $colour] cr cg cb
		set ri [expr {max(0.0, $r - $width)}]
		set rows {}
		for {set j 0} {$j < $h} {incr j} {
			set row {}
			for {set i 0} {$i < $w} {incr i} {
				set px [expr {$i + 0.5}]; set py [expr {$j + 0.5}]
				set a [expr {[raster::rbox $px $py 0 0 $w $h $r] - [raster::rbox $px $py $width $width [expr {$w - $width}] [expr {$h - $width}] $ri]}]
				lappend row $cr $cg $cb [expr {int(max(0, $a) * $alpha * 255 + 0.5)}]
			}
			lappend rows $row
		}
		raster::png $w $h $rows
	}]
	blit $g 0 0 $w $h $x $y -canvas 1
}

# CSS "border: 1.5px dashed" as the browser draws it at 1x: a 1 px line
# (the width is snapped down), 3 px dashes every 5 px, centred on each
# straight side; the corners' arcs are left faint.
proc ui::dashed {x y w h r colour} {
	variable img
	lassign [snap $x $y $w $h] x y w h
	set colour [col $colour]
	set g [raster::cached [list dashed $w $h $r $colour] {
		lassign [raster::rgb $colour] cr cg cb
		set rows {}
		for {set j 0} {$j < $h} {incr j} {
			set row {}
			for {set i 0} {$i < $w} {incr i} {
				set px [expr {$i + 0.5}]; set py [expr {$j + 0.5}]
				set a [expr {[raster::rbox $px $py 0 0 $w $h $r] - [raster::rbox $px $py 1 1 [expr {$w - 1}] [expr {$h - 1}] [expr {max(0.0, $r - 1)}]]}]
				if {$a > 0} {
					if {$px >= $r && $px <= $w - $r} { set s [expr {$px - $r}]; set len [expr {$w - 2.0 * $r}] } \
					elseif {$py >= $r && $py <= $h - $r} { set s [expr {$py - $r}]; set len [expr {$h - 2.0 * $r}] } \
					else { set len 0 }
					if {$len > 0} {
						set n [expr {int(($len + 2) / 5)}]
						set off [expr {($len - (5 * $n - 2)) / 2.0}]
						# how much of the pixel (s - 0.5 .. s + 0.5) a dash covers
						set k [expr {$s - 0.5 - $off}]
						set cov 0.0
						foreach d [list [expr {floor($k / 5)}] [expr {floor($k / 5) + 1}]] {
							if {$d < 0 || $d >= $n} continue
							set d0 [expr {5 * $d}]
							set cov [expr {$cov + max(0.0, min($k + 1, $d0 + 3) - max($k, $d0))}]
						}
						set a [expr {$a * min(1.0, $cov)}]
					} else { set a [expr {$a * 0.45}] }
				}
				lappend row $cr $cg $cb [expr {int(max(0, $a) * 255 + 0.5)}]
			}
			lappend rows $row
		}
		raster::png $w $h $rows
	}]
	# on the canvas: only its edge, as wide as its corners' arcs, is drawn
	if {[oncanvas]} { cpic $g $x $y -band [expr {max(1, int(ceil($r)))}]; return }
	raster::blit $img $g 0 0 $w $h $x $y
}

# What is outside a rounded box's corners, painted in COLOUR (to clip a
# picture to radius R as overflow: hidden does).
proc ui::corners {x y w h r colour} {
	variable img
	set colour [col $colour]
	set n [expr {int(ceil($r)) + 1}]
	set g [mem [list corner $r $colour] {
		lassign [raster::rgb $colour] cr cg cb
		set rows {}
		for {set j 0} {$j < $n} {incr j} {
			set row {}
			for {set i 0} {$i < $n} {incr i} {
				set a [expr {1.0 - [raster::rbox [expr {$i + 0.5}] [expr {$j + 0.5}] 0 0 [expr {2 * $n + 10}] [expr {2 * $n + 10}] $r]}]
				lappend row $cr $cg $cb [expr {int($a * 255 + 0.5)}]
			}
			lappend rows $row
		}
		raster::png $n $n $rows
	}]
	# the four corners, mirrored from the top-left one
	foreach {fx fy} {0 0 1 0 0 1 1 1} {
		set name $g.$fx$fy
		if {$name ni [image names]} {
			image create photo $name
			$name copy $g -subsample [expr {$fx ? -1 : 1}] [expr {$fy ? -1 : 1}]
		}
		ui::blit $name 0 0 $n $n [expr {$fx ? $x + $w - $n : $x}] [expr {$fy ? $y + $h - $n : $y}]
	}
}

# A photo built by SCRIPT (PNG bytes), kept in memory: colours being
# edited would otherwise fill the shell's disk cache. Kept while used in
# the last two draws, or while there are few.
proc ui::mem {key script} {
	variable memo
	variable drawno
	if {[info exists memo($key)]} {
		lset memo($key) 1 $drawno
		return [lindex $memo($key) 0]
	}
	set data [uplevel 1 $script]
	set p [image create photo -data $data -format png]
	set memo($key) [list $p $drawno]
	return $p
}
proc ui::mem_trim {} {
	variable memo
	variable drawno
	if {[array size memo] < 600} return
	foreach k [array names memo] {
		lassign $memo($k) p n
		if {$n < $drawno - 1} {
			foreach q [list $p {*}[lsearch -all -inline [image names] $p.*]] { image delete $q }
			unset memo($k)
		}
	}
}

# ---- on the canvas ------------------------------------------------------------------
#
# With ui::canvas 1, controls (and rings, dashed outlines, thumbnails, knobs) are canvas
# items: rbn::box's corner pieces and rectangles, pre-blended on what is below them. They
# stand on this layer's photo in the order they were drawn, under the text; a box drawn
# after them over their place goes on the canvas too (a photo can't cover a canvas item).
# What is below is read from the photo, or is the inside of a box on the canvas; where it
# isn't one colour, the pieces are blended on a copy of it: the photo with the canvas items
# there painted in as the photo drawing would have painted them.

proc ui::oncanvas {} {
	variable oncv
	variable img
	variable layerimg
	expr {$oncv && $layerimg ne "" && $img eq $layerimg}
}

# A layer begins: canvas items go above ITEM (its photo IMG). FRESH: a new draw (the last
# one's copies of what was below go).
proc ui::onto {img item {fresh 0}} {
	variable layerimg
	variable layeritem
	variable zabove
	variable regions
	variable lower
	variable snaps
	if {$fresh} {
		set lower {}
		foreach s $snaps { catch {rbn::drop $s}; catch {image delete $s} }
		set snaps {}
	} elseif {$layerimg ne ""} {
		lappend lower [list $layeritem $regions]
	}
	set layerimg $img
	set layeritem $item
	set zabove $item
	set regions {}
}

# The items just made (tag znew) go above the last canvas item of this layer.
proc ui::zplace {} {
	variable cv
	variable zabove
	set ids [$cv find withtag znew]
	if {![llength $ids]} return
	if {$zabove ne "" && [llength [$cv find withtag $zabove]]} { $cv raise znew $zabove }
	set zabove [lindex [$cv find withtag znew] end]
	$cv dtag znew znew
}

# Something on the canvas covers x0 y0 x1 y1; inside ix0 iy0 ix1 iy1 it is FILL (a colour,
# "" see-through, "pic": a picture). HOW paints it into a photo as the photo drawing would:
# {box x y w h opts}, {pic photo x y} or {rect x0 y0 x1 y1 colour}.
proc ui::record {x0 y0 x1 y1 ix0 iy0 ix1 iy1 fill how} {
	variable regions
	lappend regions [list $x0 $y0 $x1 $y1 $ix0 $iy0 $ix1 $iy1 $fill $how]
}

# 1 when x0 y0 x1 y1 meets something on this layer's canvas.
proc ui::covered {x0 y0 x1 y1} {
	variable regions
	foreach r $regions {
		lassign $r a b c d
		if {$x0 < $c && $x1 > $a && $y0 < $d && $y1 > $b} { return 1 }
	}
	return 0
}

# What is below x0 y0 x1 y1 in one layer (its photo, BOTTOM: the opaque one, and its canvas
# items): {colour #hex}, photo (pixels of more than one colour), clear (nothing in this
# layer), mixed (the layer's photo is partly see-through there).
proc ui::below {photo regions x0 y0 x1 y1 bottom} {
	foreach r [lreverse $regions] {
		lassign $r a b c d ia ib ic id fill
		if {!($x0 < $c && $x1 > $a && $y0 < $d && $y1 > $b)} continue
		if {$x0 >= $ia && $x1 <= $ic && $y0 >= $ib && $y1 <= $id} {
			if {$fill eq ""} continue
			if {$fill ne "pic"} { return [list colour $fill] }
		}
		return photo
	}
	set W [image width $photo]; set H [image height $photo]
	set x0 [expr {max(0, $x0)}]; set y0 [expr {max(0, $y0)}]; set x1 [expr {min($W, $x1)}]; set y1 [expr {min($H, $y1)}]
	if {$x1 <= $x0 || $y1 <= $y0} { return clear }
	if {!$bottom} {
		# a layer's photo is see-through where nothing is drawn: opaque, clear, or neither
		set w [expr {$x1 - $x0}]; set h [expr {$y1 - $y0}]
		set k [image create photo -width $w -height $h]; set l [image create photo -width $w -height $h]
		$k put #000000 -to 0 0 $w $h; $l put #FFFFFF -to 0 0 $w $h
		$k copy $photo -from $x0 $y0 $x1 $y1 -to 0 0 -compositingrule overlay
		$l copy $photo -from $x0 $y0 $x1 $y1 -to 0 0 -compositingrule overlay
		set a [$k data]; set b [$l data]
		image delete $k $l
		if {$a ne $b} {
			set a [lsort -unique [concat {*}$a]]; set b [lsort -unique [concat {*}$b]]
			if {[llength $a] == 1 && [lindex $a 0] eq "#000000" && [llength $b] == 1 && [lindex $b 0] eq "#ffffff"} { return clear }
			return mixed
		}
		set px [lsort -unique [concat {*}$a]]
	} else {
		set px [lsort -unique [concat {*}[$photo data -from $x0 $y0 $x1 $y1]]]
	}
	if {[llength $px] == 1} { return [list colour [string toupper [lindex $px 0]]] }
	return photo
}

# What is below the rectangles BANDS in this layer (a box is drawn into its layer, as the photo
# drawing drew into the layer's photo): {colour #hex} when it is one colour; clear when the
# layer (one above the first) has nothing there; else photo or mixed.
proc ui::under {bands} {
	variable img
	variable regions
	variable lower
	set found ""
	foreach b $bands {
		lassign $b x0 y0 x1 y1
		if {$x1 <= $x0 || $y1 <= $y0} continue
		set got [below $img $regions $x0 $y0 $x1 $y1 [expr {![llength $lower]}]]
		if {$got eq "clear" && $found in {"" clear}} { set found clear; continue }
		if {[lindex $got 0] ne "colour"} { return $got }
		if {$found ne "" && $found ne $got} { return photo }
		set found $got
	}
	if {$found eq ""} { return photo }
	return $found
}

# A copy of what is below x0 y0 x1 y1 in this layer, the canvas items there painted in as
# the photo drawing paints them: a box's -under. Returns {photo x0 y0}.
proc ui::snapshot {x0 y0 x1 y1} {
	variable img
	variable regions
	list [replay $img $regions $x0 $y0 $x1 $y1] $x0 $y0
}

# PHOTO's x0 y0 x1 y1 with the canvas items of REGIONS painted in: a new photo, gone with
# this draw.
proc ui::replay {photo rg x0 y0 x1 y1} {
	variable snaps
	set w [expr {$x1 - $x0}]; set h [expr {$y1 - $y0}]
	set s [image create photo -width $w -height $h]
	set W [image width $photo]; set H [image height $photo]
	set a [expr {max(0, $x0)}]; set b [expr {max(0, $y0)}]; set c [expr {min($W, $x1)}]; set d [expr {min($H, $y1)}]
	if {$c > $a && $d > $b} { $s copy $photo -from $a $b $c $d -to [expr {$a - $x0}] [expr {$b - $y0}] }
	foreach r $rg {
		lassign $r a b c d - - - - - how
		if {!($x0 < $c && $x1 > $a && $y0 < $d && $y1 > $b)} continue
		switch -- [lindex $how 0] {
			box { lassign $how - bx by bw bh bo; paint $s [expr {$bx - $x0}] [expr {$by - $y0}] $bw $bh $bo }
			pic { lassign $how - P px py; raster::blit $s $P 0 0 [image width $P] [image height $P] [expr {$px - $x0}] [expr {$py - $y0}] }
			rect {
				lassign $how - a b c d colour
				set a [expr {max($x0, $a)}]; set b [expr {max($y0, $b)}]; set c [expr {min($x1, $c)}]; set d [expr {min($y1, $d)}]
				if {$c > $a && $d > $b} { $s put $colour -to [expr {$a - $x0}] [expr {$b - $y0}] [expr {$c - $x0}] [expr {$d - $y0}] }
			}
		}
	}
	lappend snaps $s
	return $s
}

# What the canvas shows below this layer at x0 y0 x1 y1 (the first layer's photo and its
# canvas items), as an opaque photo; "" on the first layer, or over more than one below.
proc ui::shown {x0 y0 x1 y1} {
	variable lower
	variable cv
	if {[llength $lower] != 1} { return "" }
	lassign [lindex $lower 0] item rg
	set photo [$cv itemcget $item -image]
	if {$x0 < 0 || $y0 < 0 || $x1 > [image width $photo] || $y1 > [image height $photo]} { return "" }
	replay $photo $rg $x0 $y0 $x1 $y1
}

# 1 when photo P (a layer's copy, under a box: what it is blended on) has no part see-through
# pixel. Blended onto an opaque pixel or onto a clear one (a copy), the photo drawing and the
# canvas give the same; onto a part see-through one they do not.
proc ui::opaque {p} {
	variable lower
	if {![llength $lower]} { return 1 }
	set w [image width $p]; set h [image height $p]
	set k [image create photo -width $w -height $h]; set l [image create photo -width $w -height $h]
	$k put #000000 -to 0 0 $w $h; $l put #FFFFFF -to 0 0 $w $h
	$k copy $p -compositingrule overlay; $l copy $p -compositingrule overlay
	set a [$k data]; set b [$l data]
	image delete $k $l
	if {$a eq $b} { return 1 }
	# opaque: the same on black and on white; clear: black on black, white on white
	foreach ra $a rb $b {
		foreach pa $ra pb $rb {
			if {$pa ne $pb && !($pa eq "#000000" && $pb eq "#ffffff")} { return 0 }
		}
	}
	return 1
}

# A box as the photo drawing paints it (raster::box, then ui::ring's inset ring), into photo P.
proc ui::paint {p x y w h o} {
	set inset [expr {[dict exists $o -inset] ? [dict get $o -inset] : ""}]
	set o [dict remove $o -inset -on -under -shown -clear]
	if {[dict get $o -fill] ne ""} {
		if {[tcl::mathfunc::max {*}[dict get $o -radius]] == 0 && ![dict exists $o -ring] && ![dict exists $o -shadow]} {
			set a [expr {max(0, $x)}]; set b [expr {max(0, $y)}]
			set c [expr {min([image width $p], $x + $w)}]; set d [expr {min([image height $p], $y + $h)}]
			if {$c > $a && $d > $b} { $p put [dict get $o -fill] -to $a $b $c $d }
		} else {
			raster::box $p $x $y $w $h {*}$o
		}
	}
	if {$inset ne ""} {
		lassign $inset ic iw ia
		if {$ia eq ""} { set ia 1 }
		raster::blit $p [rbn::inset_picture $w $h [dict get $o -radius] $ic $iw $ia] 0 0 $w $h $x $y
	}
}

# Corner pieces and shadow room of a box's options: {m pad pt pb}.
proc ui::reach {o} {
	set r [tcl::mathfunc::max {*}[dict get $o -radius]]
	set m [expr {max(1, int(ceil($r)))}]
	foreach k {-ring -inset} { if {[dict exists $o $k] && [dict get $o $k] ne ""} { set m [expr {max($m, int(ceil([lindex [dict get $o $k] 1])))}] } }
	set pad 0; set pt 0; set pb 0
	if {[dict exists $o -shadow] && [dict get $o -shadow] ne ""} {
		lassign [dict get $o -shadow] dy blur
		set pad [expr {int(ceil($blur * 1.5))}]
		set pt [expr {max(0, $pad - int($dy))}]; set pb [expr {$pad + int($dy)}]
		set m [expr {int(ceil($r)) + 2}]
	}
	list $m $pad $pt $pb
}

# A rounded box as canvas items (rbn::box): -fill -radius -ring as ui::box takes them;
# -inset {#hex W ?alpha?}: ui::ring's ring over it; -fill "": the ring alone; -shadow.
# Snapped as ui::box snaps. -on / -under: what is below, when the caller knows it.
proc ui::cbox {x y w h args} {
	variable cv
	set o [dict merge {-fill #000000 -radius 0} $args]
	lassign [snap $x $y $w $h] x y w h
	if {$w <= 0 || $h <= 0} return
	if {[dict get $o -fill] ne ""} { dict set o -fill [col [dict get $o -fill]] }
	foreach k {-ring -inset} {
		if {[dict exists $o $k]} {
			if {[dict get $o $k] eq ""} { dict unset o $k } else { dict set o $k [lreplace [dict get $o $k] 0 0 [col [lindex [dict get $o $k] 0]]] }
		}
	}
	if {[dict exists $o -inset] || [dict get $o -fill] eq ""} { dict set o -clear 1 }
	lassign [reach $o] m pad pt pb
	set x1 [expr {$x + $w}]; set y1 [expr {$y + $h}]
	set X0 [expr {$x - $pad}]; set Y0 [expr {$y - $pt}]; set X1 [expr {$x1 + $pad}]; set Y1 [expr {$y1 + $pb}]
	set small [expr {2 * $m + 1 > $w || 2 * $m + 1 > $h}]
	# past the layer's photo the photo drawing drew nothing; canvas items are not cut there
	variable img
	if {$X0 < 0 || $Y0 < 0 || $X1 > [image width $img] || $Y1 > [image height $img]} { return [fallback $X0 $Y0 $X1 $Y1 $x $y $w $h $o] }
	if {[dict exists $o -on]} {
		dict set o -on [col [dict get $o -on]]
	} elseif {![dict exists $o -under]} {
		# where its pixels are part see-through: the corners (a small box: all of it), the shadow;
		# a ring alone of a fractional width: its straight sides too
		if {$small || $pad || $pt || $pb} {
			set bands [list [list $X0 $Y0 $X1 $Y1]]
		} else {
			set bands [list [list $x $y [expr {$x + $m}] [expr {$y + $m}]] [list [expr {$x1 - $m}] $y $x1 [expr {$y + $m}]] \
				[list $x [expr {$y1 - $m}] [expr {$x + $m}] $y1] [list [expr {$x1 - $m}] [expr {$y1 - $m}] $x1 $y1]]
			if {[dict get $o -fill] eq "" && [lindex [dict get $o -inset] 1] != int([lindex [dict get $o -inset] 1])} {
				set k [expr {int(ceil([lindex [dict get $o -inset] 1]))}]
				lappend bands [list $x $y $x1 [expr {$y + $k}]] [list $x [expr {$y1 - $k}] $x1 $y1] [list $x $y [expr {$x + $k}] $y1] [list [expr {$x1 - $k}] $y $x1 $y1]
			}
		}
		set u [under $bands]
		switch -- [lindex $u 0] {
			colour { dict set o -on [lindex $u 1] }
			clear {
				# nothing below in this layer: the box keeps its alpha, as the layer's photo did
				dict set o -on ""
			}
			photo - mixed {
				lassign [snapshot $X0 $Y0 $X1 $Y1] s sx sy
				dict set o -under [list $s [expr {$x - $sx}] [expr {$y - $sy}]]
				if {![opaque $s]} {
					# a layer above the first, part see-through here: drawn into a copy of it and
					# shown on what is below, as the canvas shows the layer
					set D [shown $X0 $Y0 $X1 $Y1]
					if {$D eq ""} { return [fallback $X0 $Y0 $X1 $Y1 $x $y $w $h [dict remove $o -under]] }
					dict set o -shown [list $D [expr {$x - $X0}] [expr {$y - $Y0}]]
				}
			}
			default { return [fallback $X0 $Y0 $X1 $Y1 $x $y $w $h $o] }
		}
	}
	rbn::box $cv $x $y $w $h {*}$o -tags {page znew}
	zplace
	# what it covers: inside its corners and ring, its fill (or see-through)
	set k 0
	if {[dict exists $o -inset]} { set k [expr {int(ceil([lindex [dict get $o -inset] 1]))}] }
	set inside [dict get $o -fill]
	set how [list box $x $y $w $h [dict remove $o -on -under -shown -clear -tags]]
	if {$small} {
		record $X0 $Y0 $X1 $Y1 0 0 0 0 "" $how
	} elseif {$inside eq ""} {
		# a ring alone: its sides, see-through within
		record $X0 $Y0 $X1 $Y1 [expr {$x + $k}] [expr {$y + $m}] [expr {$x1 - $k}] [expr {$y1 - $m}] "" $how
		record $X0 $Y0 $X1 $Y1 [expr {$x + $m}] [expr {$y + $k}] [expr {$x1 - $m}] [expr {$y1 - $k}] "" {}
	} else {
		record $X0 $Y0 $X1 $Y1 [expr {$x + max($m, $k)}] [expr {$y + $k}] [expr {$x1 - max($m, $k)}] [expr {$y1 - $k}] $inside $how
		record $X0 $Y0 $X1 $Y1 [expr {$x + $k}] [expr {$y + $m}] [expr {$x1 - $k}] [expr {$y1 - $m}] $inside {}
	}
}

# A box that can't be a canvas item (past the photo's edge, where nothing is drawn; over a part
# see-through layer with more than one below): drawn into the layer's photo as before.
proc ui::fallback {X0 Y0 X1 Y1 x y w h o} {
	variable img
	variable strict
	if {$strict && [covered $X0 $Y0 $X1 $Y1]} { error "ui: a box over $X0 $Y0 $X1 $Y1 can go neither on the canvas nor below it" }
	paint $img $x $y $w $h $o
	return photo
}

# Photo P (alpha) at x y as a canvas image, pre-blended on what is below it. -band M: only a
# frame M wide around its edge is drawn (a ring, a dashed outline); -opaque 1: P has no
# see-through pixel (a thumbnail) and goes as it is. -cells: the rectangles of it that go on
# the canvas (the caller draws the rest into the photo); all of it when not given.
proc ui::cpic {p x y args} {
	variable cv
	set o [dict merge {-band 0 -opaque 0 -cells {}} $args]
	set x [expr {round($x)}]; set y [expr {round($y)}]
	set w [image width $p]; set h [image height $p]
	set x1 [expr {$x + $w}]; set y1 [expr {$y + $h}]
	set cells [dict get $o -cells]
	if {![llength $cells]} { set cells [list [list $x $y $x1 $y1]] }
	set part [expr {$cells ne [list [list $x $y $x1 $y1]]}]
	# past the layer's photo the photo drawing drew nothing; canvas items are not cut there
	variable img
	if {$x < 0 || $y < 0 || $x1 > [image width $img] || $y1 > [image height $img]} { Below $p $x $y $cells; return }
	set m [dict get $o -band]
	set band [expr {!$part && $m > 0 && 2 * $m < $w && 2 * $m < $h}]
	if {[dict get $o -opaque]} {
		set q $p
	} else {
		if {$band} {
			set bands [list [list $x $y $x1 [expr {$y + $m}]] [list $x [expr {$y1 - $m}] $x1 $y1] [list $x $y [expr {$x + $m}] $y1] [list [expr {$x1 - $m}] $y $x1 $y1]]
		} else {
			set bands $cells
		}
		set u [under $bands]
		if {[lindex $u 0] eq "clear"} {
			set q $p
		} elseif {[lindex $u 0] ni {colour photo mixed}} {
			Below $p $x $y $cells
			return
		} elseif {[lindex $u 0] eq "colour"} {
			set on [lindex $u 1]
			set q $p.on[string range $on 1 end]
			if {[catch {image type $q}]} {
				image create photo $q -width $w -height $h
				$q put $on -to 0 0 $w $h
				$q copy $p -to 0 0 -compositingrule overlay
				Clear $q $p
			}
		} else {
			lassign [snapshot $x $y $x1 $y1] s
			set q [image create photo -width $w -height $h]
			$q copy $s
			$q copy $p -to 0 0 -compositingrule overlay
			lappend ::ui::snaps $q
			# only the cells need be blended right
			set ok 1
			foreach c $cells {
				lassign $c a b c d
				set k [image create photo -width [expr {$c - $a}] -height [expr {$d - $b}]]
				$k copy $s -from [expr {$a - $x}] [expr {$b - $y}] [expr {$c - $x}] [expr {$d - $y}]
				set ok [expr {$ok && [opaque $k]}]
				image delete $k
			}
			if {!$ok} {
				# a layer above the first, part see-through here: shown on what is below it
				set D [shown $x $y $x1 $y1]
				if {$D eq ""} { Below $p $x $y $cells; return }
				set q [rbn::seen $q $D 0 0]
				lappend ::ui::snaps $q
			}
		}
	}
	if {$part} {
		# the cells alone; the rest of the item is see-through
		set k [image create photo -width $w -height $h]
		foreach c $cells {
			lassign $c a b c d
			$k copy $q -from [expr {$a - $x}] [expr {$b - $y}] [expr {$c - $x}] [expr {$d - $y}] -to [expr {$a - $x}] [expr {$b - $y}]
		}
		lappend ::ui::snaps $k
		set q $k
	}
	foreach c $cells {
		lassign $c a b c d
		# what replays it: the cell of P
		set P $p
		if {$part} {
			set P [image create photo -width [expr {$c - $a}] -height [expr {$d - $b}]]
			$P copy $p -from [expr {$a - $x}] [expr {$b - $y}] [expr {$c - $x}] [expr {$d - $y}]
			lappend ::ui::snaps $P
		}
		if {[dict get $o -opaque]} {
			record $a $b $c $d $a $b $c $d pic [list pic $P $a $b]
		} elseif {$band} {
			record $x $y $x1 $y1 [expr {$x + $m}] [expr {$y + $m}] [expr {$x1 - $m}] [expr {$y1 - $m}] "" [list pic $P $x $y]
		} else {
			record $a $b $c $d 0 0 0 0 "" [list pic $P $a $b]
		}
	}
	$cv create image $x $y -image $q -anchor nw -tags {page znew}
	zplace
}

# A picture (its CELLS) that can go neither on the canvas nor below it: into the photo.
proc ui::Below {p x y cells} {
	variable img
	variable strict
	foreach c $cells {
		lassign $c a b c d
		if {$strict && [covered $a $b $c $d]} { error "ui: a picture over $a $b $c $d can go neither on the canvas nor below it" }
		raster::blit $img $p [expr {$a - $x}] [expr {$b - $y}] [expr {$c - $x}] [expr {$d - $y}] $a $b
	}
}

# Photo P's part FX0 FY0 FX1 FY1 at x y, composited into this draw's photo as raster::blit does,
# or onto the canvas: always with -canvas 1 (a thumbnail, a knob), else the parts over canvas
# items already there (the rest still goes into the photo). -opaque 1: P has no see-through pixel.
proc ui::blit {p fx0 fy0 fx1 fy1 x y args} {
	variable img
	variable regions
	set o [dict merge {-canvas 0 -opaque 0} $args]
	set x [expr {round($x)}]; set y [expr {round($y)}]
	set x1 [expr {$x + $fx1 - $fx0}]; set y1 [expr {$y + $fy1 - $fy0}]
	if {![oncanvas]} { raster::blit $img $p $fx0 $fy0 $fx1 $fy1 $x $y; return }
	# cut at the photo's edges, as raster::blit is
	set W [image width $img]; set H [image height $img]
	if {$x < 0} { incr fx0 [expr {-$x}]; set x 0 }
	if {$y < 0} { incr fy0 [expr {-$y}]; set y 0 }
	if {$x1 > $W} { incr fx1 [expr {$W - $x1}]; set x1 $W }
	if {$y1 > $H} { incr fy1 [expr {$H - $y1}]; set y1 $H }
	if {$x1 <= $x || $y1 <= $y} return
	if {[dict get $o -canvas]} {
		set cells [list [list $x $y $x1 $y1]]
	} else {
		# a grid on the edges of the canvas items it meets; a cell under one goes on the canvas
		set xs [list $x $x1]; set ys [list $y $y1]; set met {}
		foreach r $regions {
			lassign $r ra rb rc rd
			if {!($x < $rc && $x1 > $ra && $y < $rd && $y1 > $rb)} continue
			lappend met $r
			foreach v [list $ra $rc] { if {$v > $x && $v < $x1} { lappend xs $v } }
			foreach v [list $rb $rd] { if {$v > $y && $v < $y1} { lappend ys $v } }
		}
		if {![llength $met]} { raster::blit $img $p $fx0 $fy0 $fx1 $fy1 $x $y; return }
		set xs [lsort -integer -unique $xs]; set ys [lsort -integer -unique $ys]
		set cells {}
		foreach b [lrange $ys 0 end-1] d [lrange $ys 1 end] {
			foreach a [lrange $xs 0 end-1] c [lrange $xs 1 end] {
				set on 0
				foreach r $met {
					lassign $r ra rb rc rd
					if {$a < $rc && $c > $ra && $b < $rd && $d > $rb} { set on 1; break }
				}
				if {$on} {
					lappend cells [list $a $b $c $d]
				} else {
					raster::blit $img $p [expr {$fx0 + $a - $x}] [expr {$fy0 + $b - $y}] [expr {$fx0 + $c - $x}] [expr {$fy0 + $d - $y}] $a $b
				}
			}
		}
	}
	# the bounds of the cells, as a picture of its own
	set a $x1; set b $y1; set c $x; set d $y
	foreach k $cells {
		lassign $k ka kb kc kd
		set a [expr {min($a, $ka)}]; set b [expr {min($b, $kb)}]; set c [expr {max($c, $kc)}]; set d [expr {max($d, $kd)}]
	}
	set u0 [expr {$fx0 + $a - $x}]; set v0 [expr {$fy0 + $b - $y}]
	set u1 [expr {$fx0 + $c - $x}]; set v1 [expr {$fy0 + $d - $y}]
	if {$u0 != 0 || $v0 != 0 || $u1 != [image width $p] || $v1 != [image height $p]} {
		set q [image create photo -width [expr {$u1 - $u0}] -height [expr {$v1 - $v0}]]
		$q copy $p -from $u0 $v0 $u1 $v1 -to 0 0
		lappend ::ui::snaps $q
		set p $q
	}
	set op [dict get $o -opaque]
	if {!$op} { set op [full $p] }
	if {$cells eq [list [list $a $b $c $d]]} { set cells {} }
	cpic $p $a $b -opaque $op -cells $cells
}

# 1 when every pixel of photo P is opaque.
proc ui::full {p} {
	set w [image width $p]; set h [image height $p]
	set k [image create photo -width $w -height $h]; set l [image create photo -width $w -height $h]
	$k put #000000 -to 0 0 $w $h; $l put #FFFFFF -to 0 0 $w $h
	$k copy $p -compositingrule overlay; $l copy $p -compositingrule overlay
	set same [expr {[$k data] eq [$l data]}]
	image delete $k $l
	return $same
}

# Q's pixels where P is see-through become see-through (a 1-bit mask).
proc ui::Clear {q p} {
	set w [image width $p]; set h [image height $p]
	for {set j 0} {$j < $h} {incr j} {
		for {set i 0} {$i < $w} {incr i} {
			if {[$p transparency get $i $j]} { $q transparency set $i $j 1 }
		}
	}
}

# A raised part with a shadow (radius R, -shadow SHADOW, the pill colour) on the box TRACK
# {x y w h ?opts?}: a segmented control's chosen part. Its shadow falls on the track's ring
# and past its edge: its pieces are blended on the track as the photo drawing paints it
# there, kept per place and colours when what is below the track is one colour.
proc ui::pill {x y w h r shadow track} {
	variable c
	variable regions
	variable pills
	lassign $track tx ty tw th
	set to [dict merge {-fill #000000 -radius 0} [lrange $track 4 end]]
	dict set to -fill [col [dict get $to -fill]]
	foreach k {-ring -inset} {
		if {[dict exists $to $k] && [dict get $to $k] ne ""} { dict set to $k [lreplace [dict get $to $k] 0 0 [col [lindex [dict get $to $k] 0]]] }
	}
	lassign [snap $tx $ty $tw $th] tx ty tw th
	lassign [snap $x $y $w $h] x y w h
	set po [list -fill $c(pill) -radius $r -shadow $shadow]
	lassign [reach $po] - pad pt pb
	lassign [reach $to] tm
	set X0 [expr {min($tx, $x - $pad)}]; set Y0 [expr {min($ty, $y - $pt)}]
	set X1 [expr {max($tx + $tw, $x + $w + $pad)}]; set Y1 [expr {max($ty + $th, $y + $h + $pb)}]
	# the track on the canvas: what is below it, without it
	set keep $regions
	set i [llength $regions]
	while {[incr i -1] >= 0} {
		lassign [lindex $regions $i 9] kind bx by bw bh
		if {$kind eq "box" && [list $bx $by $bw $bh] eq [list $tx $ty $tw $th]} break
	}
	if {$i < 0} {
		# the track is in the photo
		lassign [snapshot $X0 $Y0 $X1 $Y1] U
		set more {}
		if {![opaque $U]} {
			set D [shown $X0 $Y0 $X1 $Y1]
			if {$D ne ""} { set more [list -shown [list $D [expr {$x - $X0}] [expr {$y - $Y0}]]] }
		}
		cbox $x $y $w $h {*}$po -under [list $U [expr {$x - $X0}] [expr {$y - $Y0}]] {*}$more
		return
	}
	# what of the track is on the canvas (the photo may hold the rest: a fill below a ring)
	set to [lindex $regions $i 9 5]
	set regions [lreplace $regions $i [expr {$i + 1}]]
	set u [under [list [list $X0 $Y0 $X1 [expr {$ty + $tm}]] [list $X0 [expr {$ty + $th - $tm}] $X1 $Y1] \
		[list $X0 $Y0 [expr {$tx + $tm}] $Y1] [list [expr {$tx + $tw - $tm}] $Y0 $X1 $Y1]]]
	if {[lindex $u 0] eq "colour"} {
		set key [list [expr {$X1 - $X0}] [expr {$Y1 - $Y0}] [expr {$tx - $X0}] [expr {$ty - $Y0}] $tw $th $to [lindex $u 1]]
		if {![info exists pills($key)]} {
			set U [image create photo -width [expr {$X1 - $X0}] -height [expr {$Y1 - $Y0}]]
			$U put [lindex $u 1] -to 0 0 [expr {$X1 - $X0}] [expr {$Y1 - $Y0}]
			paint $U [expr {$tx - $X0}] [expr {$ty - $Y0}] $tw $th $to
			set pills($key) $U
		}
		set U $pills($key)
	} else {
		lassign [snapshot $X0 $Y0 $X1 $Y1] U
		paint $U [expr {$tx - $X0}] [expr {$ty - $Y0}] $tw $th $to
	}
	set regions $keep
	set more {}
	if {![opaque $U]} {
		# a layer above the first, part see-through here: shown on what is below it
		set D [shown $X0 $Y0 $X1 $Y1]
		if {$D ne ""} { set more [list -shown [list $D [expr {$x - $X0}] [expr {$y - $Y0}]]] }
	}
	cbox $x $y $w $h {*}$po -under [list $U [expr {$x - $X0}] [expr {$y - $Y0}]] {*}$more
}

# ---- controls -------------------------------------------------------------------

proc ui::toggle {x y on} {
	variable c
	set track [expr {$on ? $c(accent) : $c(pill)}]
	if {[oncanvas]} {
		# the knob's edge lies on the track's fill (the two are concentric): blended on it
		cbox $x $y 38 22 -fill $track -radius 11
		cbox [expr {$on ? $x + 19 : $x + 3}] [expr {$y + 3}] 16 16 -fill [expr {$on ? $c(ink) : $c(muted)}] -radius 8 -on $track -clear 1
		return
	}
	box $x $y 38 22 -fill $track -radius 11
	box [expr {$on ? $x + 19 : $x + 3}] [expr {$y + 3}] 16 16 -fill [expr {$on ? $c(ink) : $c(muted)}] -radius 8
}

# Checkbox (18 px, radius 5) with the check when on.
proc ui::check {x y on} {
	variable c
	[expr {[oncanvas] ? "cbox" : "box"}] $x $y 18 18 -fill [expr {$on ? $c(accent) : $c(pill)}] -radius 5
	if {$on} { icon check 11 $c(ink) [expr {$x + 3.5}] [expr {$y + 3.5}] 2.6 }
}

# Badge: 20 tall, 11 px semibold, accent on soft accent (or muted on pill).
proc ui::badge {x y t {accent 1}} {
	variable c
	set w [expr {14 + [measure i11s $t]}]
	[expr {[oncanvas] ? "cbox" : "box"}] $x $y $w 20 -fill [expr {$accent ? $c(soft) : $c(pill)}] -radius 6
	text [expr {$x + 7}] [expr {$y + 3}] $t i11s [expr {$accent ? $c(accent) : $c(muted)}]
	return $w
}

# ---- icons -----------------------------------------------------------------------

namespace eval ui {
	variable paths
	array set paths {
		palette {M12 22a10 10 0 1 1 10-10c0 2.5-2 3-4 3h-2a2 2 0 0 0-1 3.7A2 2 0 0 1 12 22z M7.5 10.5h.01 M12 7.5h.01 M16.5 10.5h.01}
		drop    {M12 2.7l5.7 5.6a8 8 0 1 1-11.4 0z}
		image   {M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z M8.5 10a1.5 1.5 0 1 0 0-3a1.5 1.5 0 1 0 0 3z M21 15l-5-5L5 21}
		lock    {M5 11h14v10H5z M8 11V7a4 4 0 0 1 8 0v4}
		plus    {M12 5v14 M5 12h14}
		copy    {M9 9h11v11H9z M5 15H4a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v1}
		undo    {M3 7v6h6 M21 17a9 9 0 0 0-15-6.7L3 13}
		link    {M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71 M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71}
		check   {M20 6L9 17l-5-5}
		edit    {M12 20h9 M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4z}
		trash   {M3 6h18 M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6 M9 6V4a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2}
		warn    {M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z M12 9v4 M12 17h.01}
		download {M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4 M7 10l5 5 5-5 M12 15V3}
		folder  {M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z}
		play    {M7 4v16l13-8z}
		up      {M18 15l-6-6-6 6}
		down    {M6 9l6 6 6-6}
		left    {M15 18l-6-6 6-6}
		full    {M8 3H5a2 2 0 0 0-2 2v3 M21 8V5a2 2 0 0 0-2-2h-3 M3 16v3a2 2 0 0 0 2 2h3 M16 21h3a2 2 0 0 0 2-2v-3}
		wins    {M3 5h13v10H3z M8 9h13v10H8z}
		game    {M6 11h4 M8 9v4 M15 12h.01 M18 10h.01 M17.3 5H6.7a4 4 0 0 0-3.96 3.43l-.9 6.3A3 3 0 0 0 4.8 18c.94 0 1.83-.44 2.4-1.2l.8-1.1a2 2 0 0 1 1.6-.8h4.8a2 2 0 0 1 1.6.8l.8 1.1c.57.76 1.46 1.2 2.4 1.2a3 3 0 0 0 2.96-3.27l-.9-6.3A4 4 0 0 0 17.3 5z}
		battery {M3 8h14a2 2 0 0 1 2 2v4a2 2 0 0 1-2 2H3a1 1 0 0 1-1-1V9a1 1 0 0 1 1-1z M22 11v2}
		clock   {M12 22a10 10 0 1 0 0-20a10 10 0 1 0 0 20z M12 6v6l4 2}
		file    {M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z M14 3v5h5}
	}
}

# A line icon, top-left at x y (snapped to the pixel grid as the browser
# snaps an inline SVG).
proc ui::icon {name size colour x y {sw 1.9} {tags {}} {fill 0}} {
	variable cv
	variable paths
	set i [raster::icon $paths($name) $size $sw [col $colour] {} 0 0 $fill]
	$cv create image [expr {round($x)}] [expr {round($y)}] -image $i -anchor nw -tags [list page {*}$tags]
}

# ---- interaction ------------------------------------------------------------------

proc ui::hit {x y w h press {drag ""} {release ""}} {
	variable hits
	lappend hits [list $x $y [expr {$x + $w}] [expr {$y + $h}] $press $drag $release]
}

proc ui::wheel {x y w h script} {
	variable wheels
	lappend wheels [list $x $y [expr {$x + $w}] [expr {$y + $h}] $script]
}

# Something Tab reaches. kind: field | button | list | seg | slider | toggle
# | check | area. SCRIPT runs on Enter / Space (button, toggle, check) or
# gets the key and returns 1 if it used it.
proc ui::focusable {id kind x y w h r script} {
	variable focusables
	lappend focusables [list $id $kind $x $y $w $h $r $script]
}

proc ui::press {x y} {
	variable hits
	variable drag
	variable ox
	variable oy
	variable kbd 0
	update idletasks
	set x [expr {$x - $ox}]; set y [expr {$y - $oy}]
	set drag ""
	foreach h [lreverse $hits] {
		lassign $h x0 y0 x1 y1 press dr rel
		if {$x >= $x0 && $x < $x1 && $y >= $y0 && $y < $y1} {
			if {$dr ne ""} { set drag [list $dr $rel] }
			if {$press ne ""} { uplevel #0 [list {*}$press $x $y] }
			return
		}
	}
	page::clicked_outside
}

proc ui::motion {x y} {
	variable drag
	variable ox
	variable oy
	if {[info exists drag] && $drag ne ""} { uplevel #0 [list {*}[lindex $drag 0] [expr {$x - $ox}] [expr {$y - $oy}]] }
}

proc ui::release {x y} {
	variable drag
	variable ox
	variable oy
	if {[info exists drag] && $drag ne "" && [lindex $drag 1] ne ""} { uplevel #0 [list {*}[lindex $drag 1] [expr {$x - $ox}] [expr {$y - $oy}]] }
	set drag ""
}

proc ui::scroll {x y d} {
	variable wheels
	variable ox
	variable oy
	set x [expr {$x - $ox}]; set y [expr {$y - $oy}]
	foreach h [lreverse $wheels] {
		lassign $h x0 y0 x1 y1 script
		if {$x >= $x0 && $x < $x1 && $y >= $y0 && $y < $y1} { uplevel #0 [list {*}$script $d]; return }
	}
}

# Tab / Shift-Tab
proc ui::cycle {dir} {
	variable focusables
	variable focus
	variable kbd 1
	set ids [lmap f $focusables { lindex $f 0 }]
	if {![llength $ids]} return
	set i [lsearch -exact $ids $focus]
	set i [expr {$i < 0 ? ($dir > 0 ? 0 : [llength $ids] - 1) : ($i + $dir + [llength $ids]) % [llength $ids]}]
	set focus [lindex $ids $i]
	page::draw
}

proc ui::focused {} {
	variable focusables
	variable focus
	lsearch -inline -index 0 $focusables $focus
}

# The keyboard focus ring for controls other than fields.
proc ui::focus_ring {} {
	variable kbd
	variable c
	if {!$kbd} return
	set f [focused]
	if {$f eq "" || [lindex $f 1] eq "field"} return
	lassign $f - - x y w h r
	ring [expr {$x - 3}] [expr {$y - 3}] [expr {$w + 6}] [expr {$h + 6}] [expr {$r + 3}] $c(accent) 1.5
}

# ---- text fields ---------------------------------------------------------------------

namespace eval ui {
	variable fld
	array set fld {}
}

proc ui::fval {id} {
	variable fld
	if {![info exists fld($id,text)]} { set fld($id,text) ""; set fld($id,cur) 0 }
	return $fld($id,text)
}

proc ui::fset {id text} {
	variable fld
	set fld($id,text) $text
	set fld($id,cur) [string length $text]
}

# A field W x H (38 by default), text 14 px. opts: -ph placeholder
# -right text (muted, 12 px, at the right) -onchange script -onenter script
# -h height -font -ring 0|1 (the border ring when not focused) -pad 12
proc ui::field {id x y w args} {
	variable c
	variable focus
	variable fld
	array set o {-ph "" -right "" -onchange "" -onenter "" -h 38 -font i14 -ring 1 -pad 12 -radius 10 -max 64}
	array set o $args
	set on [expr {$focus eq $id}]
	set val [fval $id]
	set h $o(-h)
	if {[oncanvas]} {
		# the field and its ring: one box, the ring inset over the fill
		set inset [expr {$on ? [list $c(accent) 1.5] : $o(-ring) ? [list $c(border) 1] : ""}]
		cbox $x $y $w $h -fill $c(field) -radius $o(-radius) -inset $inset
	} else {
		box $x $y $w $h -fill $c(field) -radius $o(-radius)
		if {$on} { ring $x $y $w $h $o(-radius) $c(accent) 1.5 } elseif {$o(-ring)} { ring $x $y $w $h $o(-radius) $c(border) 1 }
	}
	set tx [expr {$x + $o(-pad)}]
	set right [expr {$x + $w - $o(-pad)}]
	set top [lh $y $o(-font) $h]
	if {$o(-right) ne ""} {
		set rw [text $right [lh $y i12 $h] $o(-right) i12 $c(muted) e]
		set right [expr {$right - $rw - 10}]
	}
	if {$val eq "" && $o(-ph) ne ""} {
		text $tx $top $o(-ph) $o(-font) $c(muted)
		set cx $tx
	} else {
		set avail [expr {$right - $tx - 2}]
		set cur [expr {min($fld($id,cur), [string length $val])}]
		set start 0
		while {$start < $cur && [measure $o(-font) [string range $val $start [expr {$cur - 1}]]] > $avail} { incr start }
		set vis [string range $val $start end]
		while {$vis ne "" && [measure $o(-font) $vis] > $avail + 2} { set vis [string range $vis 0 end-1] }
		text $tx $top $vis $o(-font) $c(fg)
		set cx [expr {$tx + [measure $o(-font) [string range $val $start [expr {$cur - 1}]]]}]
	}
	if {$on} { caret_at [expr {$cx + 1}] [expr {$y + ($h - 16) / 2.0}] }
	hit $x $y $w $h [list ui::field_click $id $tx $o(-font)]
	focusable $id field $x $y $w $h $o(-radius) [list $o(-onchange) $o(-onenter) $o(-max)]
}

proc ui::field_click {id tx f x y} {
	variable focus
	variable fld
	variable caret 1
	set focus $id
	set val [fval $id]
	set i 0
	set xs [layout $f $val]
	foreach ch [split $val ""] x0 [lrange $xs 0 end-1] x1 [lrange $xs 1 end] {
		if {$x < $tx + ($x0 + $x1) / 2.0} break
		incr i
	}
	set fld($id,cur) $i
	page::draw
}

# Editing keys for the focused field; returns 1 when the key was used.
proc ui::field_key {id sym char state} {
	variable fld
	variable caret 1
	set f [focused]
	lassign [lindex $f 7] onchange onenter max
	set t [fval $id]; set cur $fld($id,cur)
	set ctrl [expr {$state & 4}]
	switch -- $sym {
		Return - KP_Enter { if {$onenter ne ""} { uplevel #0 $onenter; return 1 }; return 0 }
		BackSpace {
			if {$cur == 0} { return 1 }
			if {$ctrl} {
				set k [string wordstart $t [expr {$cur - 1}]]
				set t [string replace $t $k [expr {$cur - 1}]]; set cur $k
			} else { set t [string replace $t [expr {$cur - 1}] [expr {$cur - 1}]]; incr cur -1 }
		}
		Delete { if {$cur < [string length $t]} { set t [string replace $t $cur $cur] } }
		Left { if {$cur > 0} { incr cur -1 } }
		Right { if {$cur < [string length $t]} { incr cur } }
		Home { set cur 0 }
		End { set cur [string length $t] }
		default {
			if {$ctrl && $sym in {a A}} { set cur [string length $t] } \
			elseif {$ctrl && $sym in {u U}} { set t ""; set cur 0 } \
			elseif {$ctrl && $sym in {v V}} {
				if {![catch {clipboard get} clip]} {
					set clip [string map {\n "" \r "" \t " "} $clip]
					set t [string range $t 0 [expr {$cur - 1}]]$clip[string range $t $cur end]; incr cur [string length $clip]
				}
			} elseif {!$ctrl && $char ne "" && [string is print $char]} {
				set t [string range $t 0 [expr {$cur - 1}]]$char[string range $t $cur end]; incr cur
			} else { return 0 }
		}
	}
	if {$max ne "" && [string length $t] > $max} { return 1 }
	set changed [expr {$t ne $fld($id,text)}]
	set fld($id,text) $t; set fld($id,cur) $cur
	if {$changed && $onchange ne ""} { uplevel #0 $onchange }
	return 1
}

proc ui::caret_at {x y} {
	variable cv
	variable c
	variable caret
	$cv create rectangle [expr {round($x)}] [expr {round($y)}] [expr {round($x) + 2}] [expr {round($y) + 16}] \
		-fill [col $c(accent)] -width 0 -tags {page caret} -state [expr {$caret ? "normal" : "hidden"}]
}

proc ui::blink {} {
	variable caret
	variable caretfix
	after cancel ui::blink
	if {$caretfix ne ""} { set caret [expr {$caretfix eq "on"}]; return }
	set caret [expr {!$caret}]
	variable cv
	if {$cv ne ""} { $cv itemconfigure caret -state [expr {$caret ? "normal" : "hidden"}] }
	after 530 ui::blink
}

# ---- buttons -------------------------------------------------------------------

# Width of a button: 18 px padding, 8 px gap to a 15 px icon.
proc ui::button_w {label kind {icon ""}} {
	set f [expr {$kind eq "primary" ? "i14s" : "i14"}]
	expr {36 + [measure $f $label] + ($icon ne "" ? 23 : 0)}
}

# kind primary | ghost | field; x y is the top-left.
proc ui::button {id x y label kind script {icon ""} {w ""}} {
	variable c
	set f [expr {$kind eq "primary" ? "i14s" : "i14"}]
	if {$w eq ""} { set w [button_w $label $kind $icon] }
	if {[oncanvas]} {
		switch $kind {
			primary { cbox $x $y $w 38 -fill $c(accent) -radius 10; set fg $c(ink) }
			ghost { cbox $x $y $w 38 -fill "" -inset [list $c(border) 1] -radius 10; set fg $c(fg) }
			field { cbox $x $y $w 38 -fill $c(field) -radius 10; set fg $c(fg) }
		}
	} else {
		switch $kind {
			primary { box $x $y $w 38 -fill $c(accent) -radius 10; set fg $c(ink) }
			ghost { ring $x $y $w 38 10 $c(border) 1; set fg $c(fg) }
			field { box $x $y $w 38 -fill $c(field) -radius 10; set fg $c(fg) }
		}
	}
	set cw [expr {[measure $f $label] + ($icon ne "" ? 23 : 0)}]
	set tx [expr {$x + ($w - $cw) / 2.0}]
	set tw [text $tx [expr {$y + 10.5}] $label $f $fg]
	if {$icon ne ""} { icon $icon 15 $fg [expr {$tx + $tw + 8}] [expr {$y + 11.5}] 2 }
	hit $x $y $w 38 [list apply {{s x y} { uplevel #0 $s }} $script]
	focusable $id button $x $y $w 38 10 $script
	return $w
}

# Segmented control (STYLE §8): opts {key label ...}; H is 32 or 38. The track
# is §field with a 1 px ring; the chosen part is raised in §pill (never the
# accent), 600 §fg, the others 500 §muted; 13 px text, parts 2 apart.
proc ui::seg {id x y w opts cur script {h 32} {r ""} {ir ""}} {
	variable c
	variable img
	if {$r eq ""} { set r [expr {$h >= 38 ? 10 : 9}] }
	if {$ir eq ""} { set ir [expr {$h >= 38 ? 8 : 6}] }
	set canvas [oncanvas]
	if {$canvas} {
		cbox $x $y $w $h -fill $c(field) -radius $r -ring [list $c(border) 1]
	} else {
		box $x $y $w $h -fill $c(field) -radius $r -ring [list $c(border) 1]
	}
	set n [expr {[llength $opts] / 2}]
	set sw [expr {($w - 6 - 2 * ($n - 1)) / double($n)}]
	set i 0
	foreach {k l} $opts {
		set sx [expr {$x + 3 + $i * ($sw + 2)}]
		set on [expr {$k eq $cur}]
		if {$on} {
			lassign [snap $sx [expr {$y + 3}] $sw [expr {$h - 6}]] px py pw ph
			if {$canvas} {
				pill $px $py $pw $ph $ir {1 2 0.3} [list $x $y $w $h -fill $c(field) -radius $r -ring [list $c(border) 1]]
			} else {
				raster::box $img $px $py $pw $ph -fill [col $c(pill)] -radius $ir -shadow {1 2 0.3}
			}
		}
		text [expr {$sx + $sw / 2.0}] [lh [expr {$y + 3}] [expr {$on ? "i13s" : "i13m"}] [expr {$h - 6}]] $l \
			[expr {$on ? "i13s" : "i13m"}] [expr {$on ? $c(fg) : $c(muted)}] c
		hit $sx [expr {$y + 3}] $sw [expr {$h - 6}] [list apply {{s k x y} { uplevel #0 [list {*}$s $k] }} $script $k]
		incr i
	}
	focusable $id seg $x $y $w $h $r [list ui::seg_key $opts $cur $script]
}

proc ui::seg_key {opts cur script sym} {
	set keys [lmap {k l} $opts { set k }]
	set i [lsearch -exact $keys $cur]
	switch -- $sym {
		Left - Up { set i [expr {max(0, $i - 1)}] }
		Right - Down { set i [expr {min([llength $keys] - 1, $i + 1)}] }
		space { set i [expr {($i + 1) % [llength $keys]}] }
		default { return 0 }
	}
	uplevel #0 [list {*}$script [lindex $keys $i]]
	return 1
}

# ---- a draw ------------------------------------------------------------------------

# Start a draw: a fresh photo with the window's frame (drawn by SCRIPT once
# per KEY) and its corners showing what is behind it.
proc ui::begin {key script} {
	variable argbwin
	variable cv
	variable img
	variable img2
	variable behind
	variable bx
	variable by
	variable W
	variable H
	variable c
	variable hits {}
	variable wheels {}
	variable focusables {}
	variable drawno
	incr drawno
	$cv delete page
	variable base
	foreach i [list $base $img2] { if {$i ne ""} { image delete $i } }
	set img2 ""
	variable frames
	set img [set base [image create photo -width $W -height $H]]
	set fk [list $key [col $c(bar)] [array get c]]
	if {![info exists frames($fk)]} {
		set f [image create photo -width $W -height $H]
		# an ARGB window (rbnalpha): the corners stay transparent, and the
		# frame becomes the window's background (see-through corners)
		if {$argbwin eq ""} { $f put $c(bar) -to 0 0 $W $H }
		if {$behind ne ""} {
			foreach {x y} [list 0 0 [expr {$W - 16}] 0 0 [expr {$H - 16}] [expr {$W - 16}] [expr {$H - 16}]] {
				$f copy $behind -from [expr {$bx + $x}] [expr {$by + $y}] [expr {$bx + $x + 16}] [expr {$by + $y + 16}] -to $x $y
			}
		}
		set img $f
		uplevel #0 $script
		set frames($fk) $f
		set img $base
	}
	$img copy $frames($fk)
	if {$argbwin ne ""} { rbn::appframe $argbwin $frames($fk) 16 }
	onto $img [$cv create image 0 0 -image $img -anchor nw -tags {page base}] 1
}

# Boxes drawn after this go above everything drawn so far (a dialog).
proc ui::layer {} {
	variable cv
	variable img
	variable img2
	variable W
	variable H
	set img2 [image create photo -width $W -height $H]
	set item [$cv create image 0 0 -image $img2 -anchor nw -tags {page top}]
	set img $img2
	onto $img $item
}

proc ui::finish {} {
	variable cv
	variable ox
	variable oy
	$cv move page $ox $oy
	mem_trim
}

# The scene's desktop: wallpaper, a 25% shade, the bars at 55% and the
# window's shadow (0 30px 80px rgba(0,0,0,0.55)), as the installer's scene.
proc ui::desktop {W H} {
	array set c [array get ::ui::c]
	set key [list 3 [array get ::theme::c] $W $H]
	set f [raster::keyed_path [raster::dir] desk- $key]
	if {[raster::keyed $f $key]} { return [image create photo -file $f -format png] }
	set rows [wall::rows [array get ::theme::c] 0 0 $W $H $W $H]
	set k [expr {1.0 / (80 / 2.0 * sqrt(2.0))}]
	set fx {}; set fy {}
	for {set x 0} {$x < $W} {incr x} { lappend fx [expr {0.5 * ([raster::erf [expr {($x + 0.5 - 170) * $k}]] - [raster::erf [expr {($x + 0.5 - 1270) * $k}]])}] }
	for {set y 0} {$y < $H} {incr y} { lappend fy [expr {0.5 * ([raster::erf [expr {($y + 0.5 - 30 - 104) * $k}]] - [raster::erf [expr {($y + 0.5 - 30 - 824) * $k}]])}] }
	set out {}
	for {set y 0} {$y < $H} {incr y} {
		set sy [expr {0.55 * [lindex $fy $y]}]
		set new {}
		foreach {r g b a} [lindex $rows $y] s0 $fx {
			set m [expr {0.75 * (1 - $sy * $s0)}]
			lappend new [expr {int($r * $m + 0.5)}] [expr {int($g * $m + 0.5)}] [expr {int($b * $m + 0.5)}] 255
		}
		lappend out $new
	}
	set P [image create photo -data [raster::png $W $H $out] -format png]
	set Q [image create photo -width $W -height 70]
	$Q copy $P -from 0 0 $W 70 -to 0 0
	foreach {x w} [list 8 330 [expr {$W - 308}] 300] {
		lassign [raster::rrect $w 38 -fill $c(bar) -radius 12 -ring [list $c(border) 1] -shadow {6 20 0.35}] img padx pady
		raster::blit $Q $img 0 0 [image width $img] [image height $img] [expr {$x - $padx}] [expr {8 - $pady}]
	}
	raster::box $Q 12 12 86 30 -fill $c(pill) -radius 8
	raster::box $Q 102 12 232 30 -fill $c(field) -radius 8
	for {set y 0} {$y < 70} {incr y} {
		foreach {x0 x1} [list 0 370 [expr {$W - 340}] $W] {
			set row {}
			for {set x $x0} {$x < $x1} {incr x} {
				lassign [$P get $x $y] r1 g1 b1; lassign [$Q get $x $y] r2 g2 b2
				lappend row [format #%02x%02x%02x [expr {round($r1 + ($r2 - $r1) * 0.55)}] [expr {round($g1 + ($g2 - $g1) * 0.55)}] [expr {round($b1 + ($b2 - $b1) * 0.55)}]]
			}
			$P put [list $row] -to $x0 $y
		}
	}
	image delete $Q
	$P write $f.[pid] -format png
	file rename -force $f.[pid] $f
	raster::store_key $f $key
	return $P
}

# The shell's raster::cached looks its photo up in [image names] on every
# call; the app redraws per key press, so it remembers them.
namespace eval raster { variable memo; array set memo {} }
if {[info commands raster::cached_disk] eq ""} { rename raster::cached raster::cached_disk }
proc raster::cached {key script} {
	variable memo
	if {[info exists memo($key)]} { return $memo($key) }
	set memo($key) [uplevel 1 [list raster::cached_disk $key $script]]
}
