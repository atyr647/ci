#!/bin/sh
# cronie's spool (recipes/cronie): /var/spool/cron, where crontab writes each account's table and crond reads them, is a
# state line of the kit (made at boot, mode 0700). 12 Dec: an installed system's crond said "/var/spool/cron: No such
# file or directory", so nobody's crontab ran.
set -u
cd "$(dirname "$0")/../.." || exit 1
if grep -q 'install -dm700 "$DESTDIR/var/spool/cron"' recipes/cronie/recipe; then echo "  ok   cronie's kit makes its spool, /var/spool/cron (0700)"
else echo "  FAIL cronie's recipe does not stage /var/spool/cron"; exit 1; fi
