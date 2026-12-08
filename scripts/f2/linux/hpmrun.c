// [boom-ustt] #64: run a command under Linux on F2 and print the cycles and instructions retired across it.
//
//   hpmrun NAME CMD [ARG...]  ->  HPM name=NAME cycles=C instret=I ns=T status=S
//
// The Mega images have one hart, so the counters cover everything that hart did while CMD ran, the kernel
// included. Reads the cycle and instret CSRs, which Linux 6.6 and later expose to user mode only with
// kernel.perf_user_access=2 (run-spec.sh sets it). If the read still traps, cycles and instret print as "na"
// and ns, CLOCK_MONOTONIC across CMD, is left; FireSim's timer ticks with the target clock, so it is
// proportional to target cycles.
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <time.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>

static inline uint64_t rdcycle(void) { uint64_t x; __asm__ volatile("rdcycle %0" : "=r"(x)); return x; }
static inline uint64_t rdinstret(void) { uint64_t x; __asm__ volatile("rdinstret %0" : "=r"(x)); return x; }

static sigjmp_buf trap;
static void on_sigill(int sig) { (void)sig; siglongjmp(trap, 1); }

// Returns 0 and fills c and i, or -1 if user-mode counter reads trap.
static int counters(uint64_t *c, uint64_t *i)
{
  struct sigaction sa = {0}, old;
  sa.sa_handler = on_sigill;
  sigaction(SIGILL, &sa, &old);
  int ok = 0;
  if (sigsetjmp(trap, 1) == 0) {
    *c = rdcycle();
    *i = rdinstret();
  } else {
    ok = -1;
  }
  sigaction(SIGILL, &old, NULL);
  return ok;
}

static uint64_t now_ns(void)
{
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (uint64_t)t.tv_sec * 1000000000ull + (uint64_t)t.tv_nsec;
}

int main(int argc, char **argv)
{
  if (argc < 3) {
    fprintf(stderr, "usage: hpmrun NAME CMD [ARG...]\n");
    return 2;
  }
  fflush(NULL);
  uint64_t c0 = 0, i0 = 0, c1 = 0, i1 = 0;
  int have = counters(&c0, &i0) == 0;
  uint64_t t0 = now_ns();
  pid_t pid = fork();
  if (pid == 0) {
    execvp(argv[2], argv + 2);
    perror("execvp");
    _exit(127);
  }
  int st = 0;
  if (pid < 0 || waitpid(pid, &st, 0) < 0) {
    perror("hpmrun");
    return 1;
  }
  uint64_t t1 = now_ns();
  have = have && counters(&c1, &i1) == 0;
  int status = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
  if (have)
    printf("HPM name=%s cycles=%llu instret=%llu ns=%llu status=%d\n", argv[1], (unsigned long long)(c1 - c0),
           (unsigned long long)(i1 - i0), (unsigned long long)(t1 - t0), status);
  else
    printf("HPM name=%s cycles=na instret=na ns=%llu status=%d\n", argv[1], (unsigned long long)(t1 - t0), status);
  return status;
}
