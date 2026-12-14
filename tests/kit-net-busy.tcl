# ::kit::net (net.tcl) and a busy mirror: R2's public address answers 429 when asked too often. Against a local server
# that turns each file away once (429, Retry-After: 1) before serving it: ::kit::net::get and the parallel curl download
# (CurlMany) ask again and get the file; a 404 is not asked again; a mirror that stays busy is given up on after its five
# retries, with the 429 in the error.
set top [file dirname [file dirname [file normalize [info script]]]]
set work [file join [expr {[info exists ::env(TMPDIR)] ? $::env(TMPDIR) : "/tmp"}] kit-busy-[pid]]
file mkdir $work/www $work/home
set ::env(HOME) $work/home
set ::env(KIT_CONF) $work/kit.conf
source -encoding utf-8 $top/srcpkgs/ribbon-kit/files/lib/core.tcl
::kit::init
::kit::need net
set fails 0
proc ok {what cond {detail ""}} { global fails; if {[uplevel 1 [list expr $cond]]} { puts "  ok   $what" } else { puts "  FAIL $what $detail"; incr fails } }
foreach n {a b c d e} { set f [open $work/www/$n wb]; puts -nonewline $f [string repeat $n 3000]; close $f }
# the server logs "PATH CODE" for each request
set py [open |[list python3 -I -c {
import http.server, socketserver, sys, os
os.chdir(sys.argv[1]); seen = set(); log = open(sys.argv[2], "a", buffering=1)
class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        busy = self.path.startswith("/always") or (self.path not in seen and self.path != "/missing")
        seen.add(self.path)
        if busy:
            log.write(f"{self.path} 429\n"); self.send_response(429); self.send_header("Retry-After", "1")
            self.send_header("Content-Length", "4"); self.end_headers(); self.wfile.write(b"busy"); return
        log.write(f"{self.path} {200 if os.path.exists(self.path[1:]) else 404}\n")
        super().do_GET()
s = socketserver.ThreadingTCPServer(("127.0.0.1", 0), H)
print(s.server_address[1], flush=True)
s.serve_forever()
} $work/www $work/log] r]
set port [gets $py]
set base http://127.0.0.1:$port
proc tries {path} { global work; set n 0; foreach l [split [::kit::slurp $work/log] \n] { if {[lindex $l 0] eq $path} { incr n } }; return $n }

set t0 [clock milliseconds]
set r [catch {::kit::net::get $base/e -max 4096} res]
ok "get: a file turned away once (429) comes on the second ask" {!$r && [dict get $res status] == 200 && [string length [dict get $res data]] == 3000} $res
ok "  after the mirror's Retry-After (1 s)" {[clock milliseconds] - $t0 >= 1000}
ok "  in two requests" {[tries /e] == 2} [tries /e]
set r [catch {::kit::net::get $base/missing -max 4096} res opts]
ok "get: a 404 is said at once, not asked again" {$r && [lindex [dict get $opts -errorcode] 3] eq "NOTFOUND" && [tries /missing] == 1} "$res [tries /missing]"
set t0 [clock milliseconds]
set r [catch {::kit::net::get $base/always -max 4096} res opts]
ok "get: a mirror that stays busy is given up on, with its 429" {$r && [string match "*HTTP 429" $res] && [lindex [dict get $opts -errorcode] 3] eq "BUSY"} $res
ok "  after five retries (six requests, about 5 s)" {[tries /always] == 6 && [clock milliseconds] - $t0 < 15000} [tries /always]

if {[auto_execok curl] ne ""} {
    set items [list [list $base/a 4096 $work/o-a] [list $base/b 4096 $work/o-b] [list $base/c 4096 $work/o-c] \
        [list $base/d 4096 $work/o-d] [list $base/missing 4096 $work/o-m]]
    set res [::kit::net::CurlMany $items]
    ok "CurlMany: every file a busy mirror turned away comes on the next round" \
        {[lrange $res 0 3] eq {{} {} {} {}} && [file size $work/o-a] == 3000 && [file size $work/o-d] == 3000} $res
    ok "  each asked for twice" {[tries /a] == 2 && [tries /d] == 2} "[tries /a] [tries /d]"
    ok "  and the 404 once, said in its place" {[string match "*HTTP 404" [lindex $res 4]] && [tries /missing] == 2} \
        "[lindex $res 4] [tries /missing]"
}
ok "Busy: Retry-After is kept to 30 s, the backoff doubles, a minute of waiting in all" \
    {[::kit::net::Busy 0 120 0] == 30 && [::kit::net::Busy 0 "" 0] == 1 && [::kit::net::Busy 3 "" 7] == 8 &&
     [::kit::net::Busy 2 30 45] == -1 && [::kit::net::Busy 5 1 0] == -1}
catch {exec kill [pid $py]}
catch {close $py}
file delete -force $work
if {$fails} { exit 1 }
puts "all busy-mirror checks passed"
