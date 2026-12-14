/* wtmp boot|shutdown - the boot and shutdown records in wtmp (what `last reboot` and `last -x shutdown` read).
 * boot.sh's early-misc step writes the boot record (to utmp too), dinit's shutdown-hook the shutdown record.
 * Trimmed from void-runit 20250212's halt.c (https://github.com/void-linux/void-runit), released under CC0-1.0:
 * only its write_wtmp is kept; halting, rebooting and powering off are dinit's (/usr/lib/ribbon/power). */

#include <sys/time.h>
#include <sys/utsname.h>

#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <utmp.h>

#ifndef OUR_WTMP
#define OUR_WTMP "/var/log/wtmp"
#endif

#ifndef OUR_UTMP
#define OUR_UTMP "/run/utmp"
#endif

static int append(const char *path, const struct utmp *u) {
  int fd, ok;

  if ((fd = open(path, O_WRONLY|O_APPEND)) < 0)
    return -1;
  ok = write(fd, u, sizeof *u) == (ssize_t)sizeof *u;
  close(fd);
  return ok ? 0 : -1;
}

int main(int argc, char *argv[]) {
  struct utmp utmp = {0};
  struct utsname uname_buf;
  struct timeval tv;
  int boot;

  if (argc != 2 || (strcmp(argv[1], "boot") && strcmp(argv[1], "shutdown"))) {
    fprintf(stderr, "usage: wtmp boot|shutdown\n");
    return 2;
  }
  boot = !strcmp(argv[1], "boot");

  gettimeofday(&tv, 0);
  utmp.ut_tv.tv_sec = tv.tv_sec;
  utmp.ut_tv.tv_usec = tv.tv_usec;

  utmp.ut_type = boot ? BOOT_TIME : RUN_LVL;

  strncpy(utmp.ut_name, boot ? "reboot" : "shutdown", sizeof utmp.ut_name);
  strncpy(utmp.ut_id, "~~", sizeof utmp.ut_id);
  strncpy(utmp.ut_line, boot ? "~" : "~~", sizeof utmp.ut_line);
  if (uname(&uname_buf) == 0)
    strncpy(utmp.ut_host, uname_buf.release, sizeof utmp.ut_host);

  /* no wtmp, no record (as halt did): the boot makes the file first */
  if (append(OUR_WTMP, &utmp) < 0)
    return 1;
  if (boot && append(OUR_UTMP, &utmp) < 0)
    return 1;
  return 0;
}
