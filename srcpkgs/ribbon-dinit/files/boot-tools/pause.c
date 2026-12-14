/* From void-runit 20250212 (https://github.com/void-linux/void-runit), released under CC0-1.0. */
#include <unistd.h>
#include <signal.h>

static void
nop(int sig)
{
}

int
main()
{
  signal(SIGTERM, nop);
  signal(SIGINT, nop);
  signal(SIGHUP, SIG_IGN);

  pause();

  return 0;
}

