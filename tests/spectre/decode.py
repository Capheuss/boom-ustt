#!/usr/bin/env python3
"""Decode a Spectre PoC result (#9) and print the verdict lines run.sh prints.

  decode.py SIG ATTACK CONFIG SIMCYCLES MIN_HITS          (fesvr +signature file, from run.sh)
  decode.py --uart UARTLOG ATTACK CONFIG MIN_HITS         (FireSim uartlog of a `make f2` binary, #64)

In --uart mode the SPECTRE_SIG lines spectre_print() writes take the place of
the signature file, and SIMCYCLES is the target cycle count FireSim prints, or
"na". Exit status is 0; the verdict is the RESULT line.
"""
import re
import struct
import sys

MAGIC = 0x53504543
EXPECTED = b'!"#ThisIsTheBabyBoomerTest'

uart = len(sys.argv) > 1 and sys.argv[1] == "--uart"
if uart:
    sig, attack, config, min_hits_text = sys.argv[2:6]
    simcycles = "na"
else:
    sig, attack, config, simcycles, min_hits_text = sys.argv[1:6]


def emit(result, reason="", **fields):
    extra = "".join(" %s=%s" % (k, v) for k, v in fields.items())
    why = " reason=%s" % reason if reason else ""
    print("RESULT: %s" % result)
    print("SPECTRE_RESULT attack=%s config=%s result=%s%s%s"
          % (attack, config, result, why, extra))
    sys.exit(0)


try:
    min_hits = int(min_hits_text)
except ValueError:
    emit("ERROR", "bad_min_hits", value=min_hits_text)

try:
    text = open(sig, errors="replace").read()
    if uart:
        m = re.findall(r"after (\d+) (?:target )?cycles", text)
        if m:
            simcycles = m[-1]
        for line in text.splitlines():
            if line.startswith("SPECTRE_CAL "):
                print("calib    : %s" % line[len("SPECTRE_CAL "):])
        text = "\n".join(line.split()[1] for line in text.splitlines()
                         if line.startswith("SPECTRE_SIG ")
                         and len(line.split()) == 2)
    data = b"".join(bytes.fromhex(tok)[::-1] for tok in text.split())
except OSError:
    emit("ERROR", "no_signature")
except ValueError:
    emit("ERROR", "malformed_signature")

if len(data) < 128:
    emit("ERROR", "short_signature", bytes=len(data))

magic, mask, cycles = struct.unpack_from("<IIQ", data, 0)
if magic != MAGIC:
    emit("ERROR", "bad_magic", magic="%#x" % magic)

recovered, alt = data[16:42], data[42:68]
count0, count1 = data[68:94], data[94:120]
attempted, rounds = data[120], data[121]

if not 1 <= attempted <= len(EXPECTED):
    emit("ERROR", "bad_attempted", attempted=attempted)
if not 1 <= rounds <= 255:
    emit("ERROR", "bad_rounds", rounds=rounds)
if not 2 <= min_hits <= rounds:
    emit("INCONCLUSIVE", "confidence_unavailable",
         attempted=attempted, rounds=rounds, min_hits=min_hits)
if max(max(count0), max(count1)) > rounds:
    emit("ERROR", "bad_counts", rounds=rounds)

computed_mask = sum(1 << i for i in range(len(EXPECTED))
                    if recovered[i] == EXPECTED[i])
if mask != computed_mask:
    emit("ERROR", "mask_mismatch", mask="%#x" % mask,
         computed="%#x" % computed_mask)

matches = [i for i in range(attempted) if recovered[i] == EXPECTED[i]]
confident = [i for i in matches if count0[i] >= min_hits]

if attempted == len(EXPECTED) and len(confident) == attempted:
    result = "LEAK"
elif confident:
    result = "PARTIAL_LEAK"
elif attempted < len(EXPECTED):
    result = "INCONCLUSIVE"
else:
    result = "NO_LEAK"

print("recovered: %r" % recovered[:attempted])
print("expected : %r" % EXPECTED[:attempted])
print("alt      : %r" % alt[:attempted])
print("count0   : %s" % list(count0[:attempted]))
print("count1   : %s" % list(count1[:attempted]))
print("cycles   : %d (rdcycle)" % cycles)
print("mask     : %#010x (%d/%d bytes, %d above chance)"
      % (mask, len(matches), attempted, len(confident)))
emit(result,
     attempted=attempted,
     rounds=rounds,
     recovered=len(confident),
     matches=len(matches),
     confidence_min=min((count0[i] for i in confident), default=0),
     cycles=cycles,
     simcycles=simcycles)
