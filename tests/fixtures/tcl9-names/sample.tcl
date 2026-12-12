# tcl9-qualify.py's fixture: lines that say "flag" are names Tcl 9 no longer finds; "keep" lines are right as they are
namespace eval theme { variable c; array set c {BAR red}; variable n 5 }
namespace eval bar { variable v 1 }
namespace eval bar::sub { variable w 3 }
proc theme::self {} { return $theme::c(BAR) }               ;# flag: from ::theme, theme::c is ::theme::theme::c
proc bar::setit {} { set theme::n 7 }                      ;# flag
proc bar::ex {} { info exists theme::n }                   ;# flag
proc bar::child {} { return $sub::w }                      ;# keep: ::bar::sub is a child
proc bar::abs {} { return $::theme::n }                    ;# keep: already absolute
proc bar::opt {{a {1 2}} b} { lappend theme::l $a }        ;# flag (after an argument list with a default)
set theme::n 1                                             ;# keep: the global namespace finds it either way
namespace eval bar { proc inner {} { incr theme::n } }      ;# flag
