package chipyard

import org.chipsalliance.cde.config.{Config}

// ---------------------
// BOOM V3 Configs
// Performant, stable baseline
// ---------------------

class SmallBoomV3Config extends Config(
  new boom.v3.common.WithNSmallBooms(1) ++                          // small boom config
  new chipyard.config.AbstractConfig)

// BOOM with a tile PMU in each tile, read over MMIO.
class SmallBoomV3PMUConfig extends Config(
  new boom.v3.common.WithTilePMU() ++
  new SmallBoomV3Config)

class DualSmallBoomV3PMUConfig extends Config(
  new boom.v3.common.WithTilePMU() ++
  new DualSmallBoomV3Config)

class MediumBoomV3PMUConfig extends Config(
  new boom.v3.common.WithTilePMU() ++
  new MediumBoomV3Config)

class MediumBoomV3Config extends Config(
  new boom.v3.common.WithNMediumBooms(1) ++                         // medium boom config
  new chipyard.config.AbstractConfig)

class LargeBoomV3Config extends Config(
  new boom.v3.common.WithNLargeBooms(1) ++                          // large boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

class MegaBoomV3Config extends Config(
  new boom.v3.common.WithNMegaBooms(1) ++                           // mega boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

class DualSmallBoomV3Config extends Config(
  new boom.v3.common.WithNSmallBooms(2) ++                          // 2 boom cores
  new chipyard.config.AbstractConfig)

class Cloned64MegaBoomV3Config extends Config(
  new boom.v3.common.WithCloneBoomTiles(63, 0) ++
  new boom.v3.common.WithNMegaBooms(1) ++                           // mega boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

class LoopbackNICLargeBoomV3Config extends Config(
  new chipyard.harness.WithLoopbackNIC ++                        // drive NIC IOs with loopback
  new icenet.WithIceNIC ++                                       // build a NIC
  new boom.v3.common.WithNLargeBooms(1) ++
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

class MediumBoomV3CosimConfig extends Config(
  new chipyard.harness.WithCospike ++                            // attach spike-cosim
  new chipyard.config.WithTraceIO ++                             // enable the traceio
  new boom.v3.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)

// [boom-ustt] Conservative stand-in (#6)
class SmallBoomV3ConservativeConfig extends Config(
  new boom.v3.common.WithConservativeSTT ++
  new SmallBoomV3Config)

class MediumBoomV3ConservativeConfig extends Config(
  new boom.v3.common.WithConservativeSTT ++
  new MediumBoomV3Config)

class MediumBoomV3ConservativeCosimConfig extends Config(
  new boom.v3.common.WithConservativeSTT ++
  new MediumBoomV3CosimConfig)

// [boom-ustt] Baseline STT (project-docs/spec-interface.md section 7)
class SmallBoomV3STTConfig extends Config(
  new boom.v3.common.WithSTT ++
  new SmallBoomV3Config)

class MediumBoomV3STTConfig extends Config(
  new boom.v3.common.WithSTT ++
  new MediumBoomV3Config)

class MediumBoomV3STTCosimConfig extends Config(
  new boom.v3.common.WithSTT ++
  new MediumBoomV3CosimConfig)

// [boom-ustt] STT with the uSTT Age Matrix (#5)
class SmallBoomV3STTAgeMatrixConfig extends Config(
  new boom.v3.common.WithSTTAgeMatrix ++
  new SmallBoomV3Config)

class MediumBoomV3STTAgeMatrixConfig extends Config(
  new boom.v3.common.WithSTTAgeMatrix ++
  new MediumBoomV3Config)

class MediumBoomV3STTAgeMatrixCosimConfig extends Config(
  new boom.v3.common.WithSTTAgeMatrix ++
  new MediumBoomV3CosimConfig)

// [boom-ustt] STT with the impede table (#8, project-docs/impede-uop.md)
class SmallBoomV3STTImpedeConfig extends Config(
  new boom.v3.common.WithSTTImpedeUop(numEntries = 4) ++
  new SmallBoomV3Config)

class MediumBoomV3STTImpedeConfig extends Config(
  new boom.v3.common.WithSTTImpedeUop(numEntries = 4) ++
  new MediumBoomV3Config)

class MediumBoomV3STTImpedeCosimConfig extends Config(
  new boom.v3.common.WithSTTImpedeUop(numEntries = 4) ++
  new MediumBoomV3CosimConfig)

// [boom-ustt] Mega with prefetching off: the reported-results configs (#66, decided on #2).
// The NoPrefetch prefix makes scripts/ustt-regress.sh pair each protected config with this baseline.
class MegaBoomV3NoPrefetchConfig extends Config(
  new boom.v3.common.WithNoBoomPrefetching ++
  new MegaBoomV3Config)

class MegaBoomV3NoPrefetchConservativeConfig extends Config(
  new boom.v3.common.WithConservativeSTT ++
  new MegaBoomV3NoPrefetchConfig)

class MegaBoomV3NoPrefetchSTTConfig extends Config(
  new boom.v3.common.WithSTT ++
  new MegaBoomV3NoPrefetchConfig)

class MegaBoomV3NoPrefetchSTTAgeMatrixConfig extends Config(
  new boom.v3.common.WithSTTAgeMatrix ++
  new MegaBoomV3NoPrefetchConfig)

// uSTT: Age Matrix and impede table, 4 entries as #8's Small/Medium sweep chose. The Mega sweep on F2 (#64) confirmed
// it: 8 entries cut the impede-full stalls but ran slower (geomean 1.180 vs 1.160 of the baseline's cycles). The
// 16-entry point was dropped. Same RTL as MegaBoomV3NoPrefetchUSTT4Config, so it uses USTT4's AGFI.
class MegaBoomV3NoPrefetchUSTTConfig extends Config(
  new boom.v3.common.WithSTTImpedeUop(numEntries = 4) ++
  new boom.v3.common.WithSTTAgeMatrix ++
  new MegaBoomV3NoPrefetchConfig)

// [boom-ustt] The other points of the Mega impede-table sweep (#64). The trailing number is the entry count.
class MegaBoomV3NoPrefetchUSTT4Config extends Config(
  new boom.v3.common.WithSTTImpedeUop(numEntries = 4) ++
  new boom.v3.common.WithSTTAgeMatrix ++
  new MegaBoomV3NoPrefetchConfig)

class MegaBoomV3NoPrefetchUSTT8Config extends Config(
  new boom.v3.common.WithSTTImpedeUop(numEntries = 8) ++
  new boom.v3.common.WithSTTAgeMatrix ++
  new MegaBoomV3NoPrefetchConfig)

class MegaBoomV3NoPrefetchCosimConfig extends Config(
  new chipyard.harness.WithCospike ++
  new chipyard.config.WithTraceIO ++
  new MegaBoomV3NoPrefetchConfig)

class MegaBoomV3NoPrefetchSTTCosimConfig extends Config(
  new boom.v3.common.WithSTT ++
  new MegaBoomV3NoPrefetchCosimConfig)

class MegaBoomV3NoPrefetchConservativeCosimConfig extends Config(
  new boom.v3.common.WithConservativeSTT ++
  new MegaBoomV3NoPrefetchCosimConfig)

class MegaBoomV3NoPrefetchSTTAgeMatrixCosimConfig extends Config(
  new boom.v3.common.WithSTTAgeMatrix ++
  new MegaBoomV3NoPrefetchCosimConfig)

class MegaBoomV3NoPrefetchUSTTCosimConfig extends Config(
  new boom.v3.common.WithSTTImpedeUop(numEntries = 4) ++
  new boom.v3.common.WithSTTAgeMatrix ++
  new MegaBoomV3NoPrefetchCosimConfig)

class dmiCheckpointingMediumBoomV3Config extends Config(
  new chipyard.config.WithNPMPs(0) ++                            // remove PMPs (reduce non-core arch state)
  new chipyard.harness.WithSerialTLTiedOff ++                    // don't attach anything to serial-tl
  new chipyard.config.WithDMIDTM ++                              // have debug module expose a clocked DMI port
  new boom.v3.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)

class dmiMediumBoomV3CosimConfig extends Config(
  new chipyard.harness.WithCospike ++                            // attach spike-cosim
  new chipyard.config.WithTraceIO ++                             // enable the traceio
  new chipyard.harness.WithSerialTLTiedOff ++                    // don't attach anythint to serial-tl
  new chipyard.config.WithDMIDTM ++                              // have debug module expose a clocked DMI port
  new boom.v3.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)

class SimBlockDeviceMegaBoomV3Config extends Config(
  new chipyard.harness.WithSimBlockDevice ++                     // drive block-device IOs with SimBlockDevice
  new testchipip.iceblk.WithBlockDevice ++                       // add block-device module to peripherybus
  new boom.v3.common.WithNMegaBooms(1) ++                        // mega boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

// ---------------------
// BOOM V4 Configs
// Less stable and performant, but with more advanced micro-architecture
// Use for PD exploration
// ---------------------

class SmallBoomV4Config extends Config(
  new boom.v4.common.WithNSmallBooms(1) ++                          // small boom config
  new chipyard.config.AbstractConfig)

class MediumBoomV4Config extends Config(
  new boom.v4.common.WithNMediumBooms(1) ++                         // medium boom config
  new chipyard.config.AbstractConfig)

class LargeBoomV4Config extends Config(
  new boom.v4.common.WithNLargeBooms(1) ++                          // large boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

class MegaBoomV4Config extends Config(
  new boom.v4.common.WithNMegaBooms(1) ++                           // mega boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

class DualSmallBoomV4Config extends Config(
  new boom.v4.common.WithNSmallBooms(2) ++                          // 2 boom cores
  new chipyard.config.AbstractConfig)

class Cloned64MegaBoomV4Config extends Config(
  new boom.v4.common.WithCloneBoomTiles(63, 0) ++
  new boom.v4.common.WithNMegaBooms(1) ++                           // mega boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)

class MediumBoomV4CosimConfig extends Config(
  new chipyard.harness.WithCospike ++                            // attach spike-cosim
  new chipyard.config.WithTraceIO ++                             // enable the traceio
  new boom.v4.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)

class dmiCheckpointingMediumBoomV4Config extends Config(
  new chipyard.config.WithNPMPs(0) ++                            // remove PMPs (reduce non-core arch state)
  new chipyard.harness.WithSerialTLTiedOff ++                    // don't attach anything to serial-tl
  new chipyard.config.WithDMIDTM ++                              // have debug module expose a clocked DMI port
  new boom.v4.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)

class dmiMediumBoomV4CosimConfig extends Config(
  new chipyard.harness.WithCospike ++                            // attach spike-cosim
  new chipyard.config.WithTraceIO ++                             // enable the traceio
  new chipyard.harness.WithSerialTLTiedOff ++                    // don't attach anythint to serial-tl
  new chipyard.config.WithDMIDTM ++                              // have debug module expose a clocked DMI port
  new boom.v4.common.WithNMediumBooms(1) ++
  new chipyard.config.AbstractConfig)

class SimBlockDeviceMegaBoomV4Config extends Config(
  new chipyard.harness.WithSimBlockDevice ++                     // drive block-device IOs with SimBlockDevice
  new testchipip.iceblk.WithBlockDevice ++                       // add block-device module to peripherybus
  new boom.v4.common.WithNMegaBooms(1) ++                        // mega boom config
  new chipyard.config.WithSystemBusWidth(128) ++
  new chipyard.config.AbstractConfig)
