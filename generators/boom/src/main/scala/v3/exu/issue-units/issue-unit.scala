//******************************************************************************
// Copyright (c) 2015 - 2018, The Regents of the University of California (Regents).
// All Rights Reserved. See LICENSE and LICENSE.SiFive for license details.
//------------------------------------------------------------------------------

//------------------------------------------------------------------------------
//------------------------------------------------------------------------------
// RISCV Processor Issue Logic
//------------------------------------------------------------------------------
//------------------------------------------------------------------------------

package boom.v3.exu

import chisel3._
import chisel3.util._

import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.util.{Str}

import boom.v3.common._
import boom.v3.exu.FUConstants._
import boom.v3.util.{BoolToChar}

/**
 * Class used for configurations
 *
 * @param issueWidth amount of things that can be issued
 * @param numEntries size of issue queue
 * @param iqType type of issue queue
 */
case class IssueParams(
  dispatchWidth: Int = 1,
  issueWidth: Int = 1,
  numEntries: Int = 8,
  iqType: BigInt
)

/**
 * Constants for knowing about the status of a MicroOp
 */
trait IssueUnitConstants
{
  // invalid  : slot holds no valid uop.
  // s_valid_1: slot holds a valid uop.
  // s_valid_2: slot holds a store-like uop that may be broken into two micro-ops.
  val s_invalid :: s_valid_1 :: s_valid_2 :: Nil = Enum(3)
}

/**
 * What physical register is broadcasting its wakeup?
 * Is the physical register poisoned (aka, was it woken up by a speculative issue)?
 *
 * @param pregSz size of physical destination register
 */
class IqWakeup(val pregSz: Int) extends Bundle
{
  val pdst = UInt(width=pregSz.W)
  val poisoned = Bool()
}

/**
 * IO bundle to interact with the issue unit
 *
 * @param issueWidth amount of operations that can be issued at once
 * @param numWakeupPorts number of wakeup ports for issue unit
 */
class IssueUnitIO(
  val issueWidth: Int,
  val numWakeupPorts: Int,
  val dispatchWidth: Int)
  (implicit p: Parameters) extends BoomBundle
{
  val dis_uops         = Vec(dispatchWidth, Flipped(Decoupled(new MicroOp)))

  val iss_valids       = Output(Vec(issueWidth, Bool()))
  val iss_uops         = Output(Vec(issueWidth, new MicroOp()))
  val wakeup_ports     = Flipped(Vec(numWakeupPorts, Valid(new IqWakeup(maxPregSz))))
  val pred_wakeup_port = Flipped(Valid(UInt(log2Ceil(ftqSz).W)))

  val spec_ld_wakeup   = Flipped(Vec(memWidth, Valid(UInt(width=maxPregSz.W))))

  // tell the issue unit what each execution pipeline has in terms of functional units
  val fu_types         = Input(Vec(issueWidth, Bits(width=FUC_SZ.W)))

  val brupdate         = Input(new BrUpdateInfo())
  val flush_pipeline   = Input(Bool())
  val ld_miss          = Input(Bool())
  val stt_block        = if (usingSTTGate) Some(Input(Bool())) else None // [boom-ustt]
  val stt_vp           = if (enableSTT) Some(Input(Valid(UInt(robAddrSz.W)))) else None // [boom-ustt]
  val stt_head         = if (enableSTT) Some(Input(UInt(robAddrSz.W))) else None // [boom-ustt]
  val impede_release   = if (impedeUop) Some(Input(UInt(numImpedeEntries.W))) else None // [boom-ustt] #8
  val impede_tags      = if (impedeUop) Some(Input(Vec(numImpedeEntries, Valid(UInt(robAddrSz.W))))) else None // [boom-ustt] checks only

  val event_empty      = Output(Bool()) // used by HPM events; is the issue unit empty?

  val tsc_reg          = Input(UInt(width=xLen.W))
}

/**
 * Abstract top level issue unit
 *
 * @param numIssueSlots depth of issue queue
 * @param issueWidth amoutn of operations that can be issued at once
 * @param numWakeupPorts number of wakeup ports for issue unit
 * @param iqType type of issue queue (mem, int, fp)
 */
abstract class IssueUnit(
  val numIssueSlots: Int,
  val issueWidth: Int,
  val numWakeupPorts: Int,
  val iqType: BigInt,
  val dispatchWidth: Int)
  (implicit p: Parameters)
  extends BoomModule
  with IssueUnitConstants
{
  val io = IO(new IssueUnitIO(issueWidth, numWakeupPorts, dispatchWidth))

  //-------------------------------------------------------------
  // Set up the dispatch uops
  // special case "storing" 2 uops within one issue slot.

  val dis_uops = Array.fill(dispatchWidth) {Wire(new MicroOp())}
  for (w <- 0 until dispatchWidth) {
    dis_uops(w) := io.dis_uops(w).bits
    dis_uops(w).iw_p1_poisoned := false.B
    dis_uops(w).iw_p2_poisoned := false.B
    dis_uops(w).iw_state := s_valid_1

    if (iqType == IQT_MEM.litValue || iqType == IQT_INT.litValue) {
      // For StoreAddrGen for Int, or AMOAddrGen, we go to addr gen state
      when ((io.dis_uops(w).bits.uopc === uopSTA && io.dis_uops(w).bits.lrs2_rtype === RT_FIX) ||
             io.dis_uops(w).bits.uopc === uopAMO_AG) {
        dis_uops(w).iw_state := s_valid_2
        // For store addr gen for FP, rs2 is the FP register, and we don't wait for that here
      } .elsewhen (io.dis_uops(w).bits.uopc === uopSTA && io.dis_uops(w).bits.lrs2_rtype =/= RT_FIX) {
        dis_uops(w).lrs2_rtype := RT_X
        dis_uops(w).prs2_busy  := false.B
      }
      dis_uops(w).prs3_busy := false.B
    } else if (iqType == IQT_FP.litValue) {
      // FP "StoreAddrGen" is really storeDataGen, and rs1 is the integer address register
      when (io.dis_uops(w).bits.uopc === uopSTA) {
        dis_uops(w).lrs1_rtype := RT_X
        dis_uops(w).prs1_busy  := false.B
      }
    }

    if (iqType != IQT_INT.litValue) {
      assert(!(io.dis_uops(w).bits.ppred_busy && io.dis_uops(w).valid))
      dis_uops(w).ppred_busy := false.B
    }
  }

  //-------------------------------------------------------------
  // Issue Table

  val slots = for (i <- 0 until numIssueSlots) yield { val slot = Module(new IssueSlot(numWakeupPorts)); slot }
  val issue_slots = VecInit(slots.map(_.io))

  for (i <- 0 until numIssueSlots) {
    issue_slots(i).wakeup_ports     := io.wakeup_ports
    issue_slots(i).pred_wakeup_port := io.pred_wakeup_port
    issue_slots(i).spec_ld_wakeup   := io.spec_ld_wakeup
    issue_slots(i).ldspec_miss      := io.ld_miss
    issue_slots(i).brupdate         := io.brupdate
    issue_slots(i).kill             := io.flush_pipeline
    issue_slots(i).stt_block.foreach(_ := io.stt_block.get) // [boom-ustt]
    issue_slots(i).stt_vp.foreach(_ := io.stt_vp.get) // [boom-ustt]
    issue_slots(i).stt_head.foreach(_ := io.stt_head.get) // [boom-ustt]
    issue_slots(i).impede_release.foreach(_ := io.impede_release.get) // [boom-ustt]
    if (enableSTT) { // [boom-ustt] Tag lifetime (spec section 5)
      STTAssertLive(issue_slots(i).valid, issue_slots(i).stt_held.get, issue_slots(i).uop.rob_idx,
        io.stt_head.get, s"IQ type $iqType slot $i")
    }
    if (impedeUop) { // [boom-ustt] #8: a waiting slot's entry is live and holds the slot's own root,
      // so slots that share an entry have the same root. The shadow tag clears in the cycle the entry releases.
      val s = issue_slots(i)
      val e = io.impede_tags.get(s.uop.impede_idx.get)
      assert(!(s.valid && s.uop.impede_busy.get && !(e.valid && s.stt_held.get.valid && s.stt_held.get.bits === e.bits)),
        s"[boom-ustt] IQ type $iqType slot $i waits on an impede entry that is free or holds another root")
    }
  }

  // [boom-ustt] Simulation trace for the STT directed tests, off unless run with +stt_trace=1.
  // One line per cycle a ready transmitter is held by the gate, and one when a transmitter issues.
  if (enableSTT) {
    val stt_trace = freechips.rocketchip.util.PlusArg("stt_trace", width = 1,
      docstring = "Print STT hold and issue events from the issue queues")
    val stt_cycle = RegInit(0.U(64.W))
    stt_cycle := stt_cycle + 1.U
    val vp = io.stt_vp.get
    for (i <- 0 until numIssueSlots) {
      val s = issue_slots(i)
      when (stt_trace(0) && s.stt_wait.get) {
        printf("[stt-trace] cycle=%d iq=%d slot=%d hold pc=0x%x rob=%d yrot=%d:%d vp=%d:%d br_tag=%d\n",
          stt_cycle, iqType.U, i.U, s.uop.debug_pc, s.uop.rob_idx, s.stt_held.get.valid, s.stt_held.get.bits,
          vp.valid, vp.bits, s.uop.br_tag)
      }
      when (stt_trace(0) && s.grant && s.uop.is_transmitter.get) {
        printf("[stt-trace] cycle=%d iq=%d slot=%d issue pc=0x%x rob=%d yrot=%d:%d vp=%d:%d br_tag=%d\n",
          stt_cycle, iqType.U, i.U, s.uop.debug_pc, s.uop.rob_idx, s.stt_held.get.valid, s.stt_held.get.bits,
          vp.valid, vp.bits, s.uop.br_tag)
      }
    }
  }

  io.event_empty := !(issue_slots.map(s => s.valid).reduce(_|_))

  val count = PopCount(slots.map(_.io.valid))
  dontTouch(count)

  //-------------------------------------------------------------

  assert (PopCount(issue_slots.map(s => s.grant)) <= issueWidth.U, "[issue] window giving out too many grants.")


  //-------------------------------------------------------------


  def getType: String =
    if (iqType == IQT_INT.litValue) "int"
    else if (iqType == IQT_MEM.litValue) "mem"
    else if (iqType == IQT_FP.litValue) " fp"
    else "unknown"
}
