// [boom-ustt] #64: run a command under Linux on F2 and print the cycles and instructions retired across it.
//
//   hpmrun NAME CMD [ARG...]  ->  HPM name=NAME cycles=C instret=I ns=T src=S status=S
//
// Counts with perf events (PERF_COUNT_HW_CPU_CYCLES and _INSTRUCTIONS, inherited by CMD's children, user and
// kernel), which make the kernel's SBI PMU driver start the counters: OpenSBI keeps them inhibited until then,
// so reading the cycle and instret CSRs directly gives 0 on F2 (QEMU does not inhibit them). If perf events
// are unavailable it reads the CSRs (src=csr, needs kernel.perf_user_access=2, which run-spec.sh sets), and if
// those trap too it prints cycles and instret as "na" (src=none). ns is CLOCK_MONOTONIC across CMD; FireSim's
// timer ticks with the target clock, so it is proportional to target cycles.
#include <linux/perf_event.h>
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static inline uint64_t rdcycle(void) { uint64_t x; __asm__ volatile("rdcycle %0" : "=r"(x)); return x; }
static inline uint64_t rdinstret(void) { uint64_t x; __asm__ volatile("rdinstret %0" : "=r"(x)); return x; }

static sigjmp_buf trap;
static void on_sigill(int sig) { (void)sig; siglongjmp(trap, 1); }

// Returns 0 and fills c and i, or -1 if user-mode counter reads trap.
static int csr_counters(uint64_t *c, uint64_t *i)
{
  struct sigaction sa, old;
  memset(&sa, 0, sizeof sa);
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

// A disabled counting event for this process, inherited by children created after it; -1 on failure.
static int perf_open(uint64_t config)
{
  struct perf_event_attr a;
  memset(&a, 0, sizeof a);
  a.size = sizeof a;
  a.type = PERF_TYPE_HARDWARE;
  a.config = config;
  a.disabled = 1;
  a.inherit = 1;
  return (int)syscall(SYS_perf_event_open, &a, 0, -1, -1, 0);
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
  int fc = perf_open(PERF_COUNT_HW_CPU_CYCLES), fi = perf_open(PERF_COUNT_HW_INSTRUCTIONS);
  int perf = fc >= 0 && fi >= 0;
  uint64_t c0 = 0, i0 = 0, c1 = 0, i1 = 0;
  int csr = !perf && csr_counters(&c0, &i0) == 0;
  fflush(NULL);
  if (perf) {
    ioctl(fc, PERF_EVENT_IOC_RESET, 0);
    ioctl(fi, PERF_EVENT_IOC_RESET, 0);
    ioctl(fc, PERF_EVENT_IOC_ENABLE, 0);
    ioctl(fi, PERF_EVENT_IOC_ENABLE, 0);
  }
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
  if (perf) {
    ioctl(fc, PERF_EVENT_IOC_DISABLE, 0);
    ioctl(fi, PERF_EVENT_IOC_DISABLE, 0);
    // The counts include the inherited children's once they have exited, which waitpid ensures.
    perf = read(fc, &c1, sizeof c1) == sizeof c1 && read(fi, &i1, sizeof i1) == sizeof i1;
  } else if (csr) {
    csr = csr_counters(&c1, &i1) == 0;
    c1 -= c0;
    i1 -= i0;
  }
  int status = WIFEXITED(st) ? WEXITSTATUS(st) : 128 + WTERMSIG(st);
  if (perf || csr)
    printf("HPM name=%s cycles=%llu instret=%llu ns=%llu src=%s status=%d\n", argv[1], (unsigned long long)c1,
           (unsigned long long)i1, (unsigned long long)(t1 - t0), perf ? "perf" : "csr", status);
  else
    printf("HPM name=%s cycles=na instret=na ns=%llu src=none status=%d\n", argv[1], (unsigned long long)(t1 - t0),
           status);
  return status;
}
