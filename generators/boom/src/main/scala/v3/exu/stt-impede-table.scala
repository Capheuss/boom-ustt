//------------------------------------------------------------------------------
// [boom-ustt] #8 impede table (project-docs/impede-uop.md section 4).
//
// A transmitter whose YRoT is valid at dispatch joins the entry for that root, or
// gets a new one. Its issue slot holds only a busy bit and the entry index; the
// entry holds the tag and is the only place its age is compared against the VP.
// Once the tag is safe the entry broadcasts a release bit and frees itself, for
// every sharer at once. A safe tag never becomes unsafe again, so a release is final.
//
// An entry keeps its first (oldest) holder's branch mask and ROB index. Every later
// sharer is younger, so a branch that kills the oldest holder kills them all, and the
// oldest holder cannot issue, so it is live, until the entry releases.
//------------------------------------------------------------------------------

package boom.v3.exu

import chisel3._
import chisel3.util._

import org.chipsalliance.cde.config.Parameters

import boom.v3.common._
import boom.v3.util._

class STTImpedeLane(implicit p: Parameters) extends BoomBundle
{
  val need    = Bool() // a valid, tainted transmitter that enters an issue queue
  val fire    = Bool() // the lane dispatches this cycle
  val yrot    = Valid(UInt(robAddrSz.W))
  val br_mask = UInt(maxBrCount.W)
  val rob_idx = UInt(robAddrSz.W)
}

class STTImpedeTable(implicit p: Parameters) extends BoomModule
{
  val io = IO(new Bundle {
    val lanes    = Input(Vec(coreWidth, new STTImpedeLane))
    // Lane w needs a new entry and none is left after the older lanes take theirs.
    val full     = Output(Vec(coreWidth, Bool()))
    // The entry lane w waits on when it needs one and fires.
    val idx      = Output(Vec(coreWidth, UInt(impedeIdxSz.W)))
    // Bit i: entry i's tag is safe this cycle. Its waiters may issue now.
    val release  = Output(UInt(numImpedeEntries.W))
    // Each entry's tag, for the issue queues' same-root check (assertions only).
    val tags     = Output(Vec(numImpedeEntries, Valid(UInt(robAddrSz.W))))

    val vp       = Input(Valid(UInt(robAddrSz.W)))
    val head     = Input(UInt(robAddrSz.W))
    val brupdate = Input(new BrUpdateInfo)
    val flush    = Input(Bool()) // same cycle as the issue-queue kill
  })

  class Entry extends Bundle {
    val yrot    = UInt(robAddrSz.W)
    val br_mask = UInt(maxBrCount.W)
    val rob_idx = UInt(robAddrSz.W) // the transmitter; for the lifetime check only
  }

  val valid   = RegInit(VecInit(Seq.fill(numImpedeEntries)(false.B)))
  val entries = Reg(Vec(numImpedeEntries, new Entry))

  // Release: N age compares against the VP, instead of one per issue slot. An entry
  // is valid from the cycle after dispatch, when an older branch in the same dispatch
  // group is already part of the VP.
  val release = VecInit((0 until numImpedeEntries).map { i =>
    val tag = Wire(Valid(UInt(robAddrSz.W)))
    tag.valid := true.B
    tag.bits  := entries(i).yrot
    valid(i) && STTIsSafe(tag, io.vp, io.head)
  })
  io.release := release.asUInt

  val killed = VecInit((0 until numImpedeEntries).map(i => IsKilledByBranch(io.brupdate, entries(i).br_mask)))

  // Sharing: a lane joins a valid entry with the same root. An entry that releases or is
  // killed this cycle frees at this edge, so a uop written now would miss its release; such
  // a lane takes a new entry instead. Joinable entries have distinct roots.
  val joinable = VecInit((0 until numImpedeEntries).map(i => valid(i) && !release(i) && !killed(i) && !io.flush))
  val hits     = (0 until coreWidth).map(w => VecInit((0 until numImpedeEntries).map(i =>
                   joinable(i) && entries(i).yrot === io.lanes(w).yrot.bits)))
  val joins    = Wire(Vec(coreWidth, Bool())) // joins an existing entry
  val follows  = Wire(Vec(coreWidth, Bool())) // shares the new entry of an older lane in this group
  val allocs   = Wire(Vec(coreWidth, Bool())) // takes a new entry

  // Allocation: a lane that neither joins nor follows takes the lowest entry left free by
  // the older lanes. A lane that cannot get one is a dispatch hazard, so it and the lanes
  // behind it wait. Lane order is age order, so the allocating lane is the oldest holder.
  var avail = VecInit(valid.map(!_)).asUInt
  for (w <- 0 until coreWidth) {
    val lane = io.lanes(w)
    val pick = PriorityEncoderOH(avail)
    val same = (0 until w).map(v => allocs(v) && io.lanes(v).yrot.bits === lane.yrot.bits)
    joins(w)   := lane.need && hits(w).asUInt.orR
    follows(w) := lane.need && !joins(w) && same.foldLeft(false.B)(_||_)
    allocs(w)  := lane.need && !joins(w) && !follows(w)
    io.full(w) := allocs(w) && !avail.orR
    io.idx(w)  := Mux(joins(w), OHToUInt(hits(w)),
                  Mux(follows(w), PriorityMux(same :+ true.B, (0 until w).map(io.idx(_)) :+ 0.U),
                  OHToUInt(pick)))
    avail = avail & ~Mux(allocs(w), pick, 0.U)
  }

  for (i <- 0 until numImpedeEntries) {
    when (valid(i)) {
      entries(i).br_mask := GetNewBrMask(io.brupdate, entries(i).br_mask)
    }
    when (release(i) || killed(i)) {
      valid(i) := false.B
    }
  }

  for (w <- 0 until coreWidth) {
    val lane = io.lanes(w)
    when (allocs(w) && lane.fire) {
      val i = io.idx(w)
      valid(i)           := true.B
      entries(i).yrot    := lane.yrot.bits
      entries(i).br_mask := GetNewBrMask(io.brupdate, lane.br_mask)
      entries(i).rob_idx := lane.rob_idx
    }
  }

  for (i <- 0 until numImpedeEntries) {
    io.tags(i).valid := valid(i)
    io.tags(i).bits  := entries(i).yrot
  }

  when (io.flush) {
    valid.foreach(_ := false.B)
  }

  //-------------------------------------------------------------
  // Checks

  for (w <- 0 until coreWidth) {
    val lane = io.lanes(w)
    assert(!(lane.need && !lane.yrot.valid), "[boom-ustt] impede table: entry requested for an untainted uop")
    assert(!(lane.need && lane.fire && io.full(w)), "[boom-ustt] impede table: lane dispatched without an entry")
    assert(PopCount(hits(w)) <= 1.U, "[boom-ustt] impede table: two joinable entries hold the same root")
    for (v <- 0 until w) {
      assert(!(lane.need && lane.fire && io.lanes(v).need && io.lanes(v).fire && io.idx(w) === io.idx(v) &&
        lane.yrot.bits =/= io.lanes(v).yrot.bits),
        "[boom-ustt] impede table: two lanes share an entry with different roots")
      assert(!(allocs(w) && lane.fire && allocs(v) && io.lanes(v).fire && io.idx(w) === io.idx(v)),
        "[boom-ustt] impede table: two lanes allocated the same entry")
    }
  }
  for (i <- 0 until numImpedeEntries) {
    val tag = Wire(Valid(UInt(robAddrSz.W)))
    tag.valid := valid(i)
    tag.bits  := entries(i).yrot
    STTAssertLive(valid(i), tag, entries(i).rob_idx, io.head, s"impede table entry $i")
  }

  // Trace, with the same switch as the issue queues (+stt_trace=1).
  val stt_trace = freechips.rocketchip.util.PlusArg("stt_trace", width = 1,
    docstring = "Print STT hold and issue events from the issue queues")
  val stt_cycle = RegInit(0.U(64.W))
  stt_cycle := stt_cycle + 1.U
  for (w <- 0 until coreWidth) {
    val lane = io.lanes(w)
    when (stt_trace(0) && allocs(w) && lane.fire) {
      printf("[stt-trace] cycle=%d impede alloc idx=%d rob=%d yrot=%d\n",
        stt_cycle, io.idx(w), lane.rob_idx, lane.yrot.bits)
    }
    when (stt_trace(0) && (joins(w) || follows(w)) && lane.fire) {
      printf("[stt-trace] cycle=%d impede join idx=%d rob=%d yrot=%d\n",
        stt_cycle, io.idx(w), lane.rob_idx, lane.yrot.bits)
    }
  }
  for (i <- 0 until numImpedeEntries) {
    when (stt_trace(0) && release(i)) {
      printf("[stt-trace] cycle=%d impede release idx=%d rob=%d yrot=%d vp=%d:%d\n",
        stt_cycle, i.U, entries(i).rob_idx, entries(i).yrot, io.vp.valid, io.vp.bits)
    }
  }
}
