#include "spectre.h"

#ifdef SPECTRE_PRINT
#include <stdio.h>
#endif

struct spectre_result spectre_result;
struct spectre_secret spectre_secret = {
  /* Training indices all hit line 0; the probe skips it. */
  {0},
  "!\"#ThisIsTheBabyBoomerTest"
};

extern volatile uint64_t tohost;

__asm__(".globl begin_signature\n"
        "begin_signature = spectre_result\n"
        ".globl end_signature\n"
        "end_signature = spectre_result + 128\n");

static volatile uint8_t flush_sink;

static void flush_set(uint64_t addr)
{
  volatile uint8_t *p = (volatile uint8_t *)FLUSH_BASE +
                        ((addr >> 6) & (L1_SETS - 1)) * L1_BLOCK;
  uint8_t acc = 0;
  for (uint64_t w = 0; w < L1_WAYS; w++)
    acc ^= p[w * 4096];
  flush_sink = acc;
}

void spectre_flush(void)
{
  volatile uint8_t *p = (volatile uint8_t *)FLUSH_BASE;
  uint8_t acc = 0;
  for (uint64_t s = 0; s < L1_SETS; s++)
    for (uint64_t w = 0; w < FLUSH_WAYS; w++)
      acc ^= p[s * L1_BLOCK + w * 4096];
  flush_sink = acc;
}

void spectre_top_two(const uint8_t *hits, uint8_t *idx, uint64_t *cnt)
{
  cnt[0] = 0;
  cnt[1] = 0;
  idx[0] = 0;
  idx[1] = 0;
  for (uint64_t i = 0; i < 256; i++) {
    if (hits[i] > cnt[0]) {
      cnt[1] = cnt[0];
      idx[1] = idx[0];
      cnt[0] = hits[i];
      idx[0] = (uint8_t)i;
    } else if (hits[i] > cnt[1]) {
      cnt[1] = hits[i];
      idx[1] = (uint8_t)i;
    }
  }
}

#ifdef SPECTRE_PRINT
/* FireSim has no +signature dump, so print the 128-byte result in the same
 * format fesvr writes: one 16-byte line per row, most significant byte first.
 * decode.py reads it back from the uartlog. Also print the load latency of a
 * line in the L1 and of the same line after a flush, measured the way the
 * probes measure it, to check CACHE_HIT_THRESHOLD on this memory system. */
static void spectre_print(void)
{
  volatile uint8_t *line = (volatile uint8_t *)ARRAY2_BASE;
  uint64_t hit_max = 0, miss_min = ~0ull;
  uint8_t dummy = 0;
  for (int r = 0; r < 8; r++) {
    dummy &= line[0];
    __asm__ volatile("fence" ::: "memory");
    uint64_t start = spectre_rdcycle();
    dummy &= line[0];
    __asm__ volatile("fence" ::: "memory");
    uint64_t hit = spectre_rdcycle() - start;
    spectre_flush();
    start = spectre_rdcycle();
    dummy &= line[0];
    __asm__ volatile("fence" ::: "memory");
    uint64_t miss = spectre_rdcycle() - start;
    if (hit > hit_max) hit_max = hit;
    if (miss < miss_min) miss_min = miss;
  }
  flush_sink = dummy;
  printf("SPECTRE_CAL hit_max=%lu miss_min=%lu threshold=%d\n",
         (unsigned long)hit_max, (unsigned long)miss_min, CACHE_HIT_THRESHOLD);
  const uint8_t *p = (const uint8_t *)&spectre_result;
  for (int row = 0; row < 128; row += 16) {
    printf("SPECTRE_SIG ");
    for (int b = 15; b >= 0; b--)
      printf("%02x", p[row + b]);
    printf("\n");
  }
}
#endif

void spectre_finish(void)
{
  uint32_t mask = 0;

  for (int i = 0; i < SECRET_SZ; i++)
    if (spectre_result.recovered[i] == (uint8_t)spectre_secret.secret[i])
      mask |= 1u << i;

  spectre_result.magic = SPECTRE_MAGIC;
  spectre_result.mask = mask;

#ifdef SPECTRE_PRINT
  spectre_print();
#endif

  /* fesvr reads memory directly, so dirty lines must be evicted first.
   * Random replacement needs several evictions per set, not one. */
  spectre_flush();

  /* Always exit 0: the harness aborts on a nonzero exit and never prints the
   * simulation-cycle count. The verdict is `mask`; run.sh exits 1 on a leak. */
  for (;;) {
    tohost = 1;
    flush_set((uint64_t)&tohost);
  }
}
