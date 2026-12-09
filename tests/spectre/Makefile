CROSS ?= riscv64-unknown-elf-

# Bare-metal (htif_nano.specs) rv64imafd with the `fence` the probes rely on.
# Overrides: EXTRA_CFLAGS='-DATTACK_BYTES=4 -DTRAIN_TIMES=70 -DROUNDS=3'
CFLAGS ?= -march=rv64imafd -mabi=lp64d -mcmodel=medany -std=gnu99 -O2 \
          -Wall -Wextra -specs=htif_nano.specs

CFLAGS += $(EXTRA_CFLAGS)

TARGETS = v1.riscv v2.riscv rsb.riscv

all: $(TARGETS)

%.riscv: %.c spectre.c spectre.h
	$(CROSS)gcc $(CFLAGS) -o $@ $< spectre.c

rsb.riscv: rsb.c rsb.S spectre.c spectre.h
	$(CROSS)gcc $(CFLAGS) -o $@ rsb.c rsb.S spectre.c

# F2 (#64): Mega's L1D geometry, and the result printed to the uartlog instead
# of dumped through +signature, which FireSim does not have. decode.py --uart
# reads it back.
F2_FLAGS = -DSPECTRE_PRINT -DL1_WAYS=8 -DFLUSH_WAYS=32
F2_TARGETS = v1-f2.riscv v2-f2.riscv rsb-f2.riscv

f2: $(F2_TARGETS)

%-f2.riscv: %.c spectre.c spectre.h
	$(CROSS)gcc $(CFLAGS) $(F2_FLAGS) -o $@ $< spectre.c

rsb-f2.riscv: rsb.c rsb.S spectre.c spectre.h
	$(CROSS)gcc $(CFLAGS) $(F2_FLAGS) -o $@ rsb.c rsb.S spectre.c

# Verdict-logic self-checks with a mock simulator; no RTL simulation.
test:
	./test-runner.sh

clean:
	rm -f $(TARGETS) $(F2_TARGETS)

.PHONY: all f2 clean test
