/-Formal model of block processing cost:
   Revolution (Thread-per-Core Adaptive-Poll Reactor + Zero-Copy BuddyBlocks)
   vs classic Linux stack (IRQ + syscall + context switch + memcpy + lock)
   and a mathematical explanation of the 200 KB/s ceiling with the old `waitForTimer(10 ms)`. -/

namespace EfficiencyProofs.CostModelVsLinux

/-- Parameters for the cost of processing one block of size `blockBytes` in Linux:
    - `cIrq`: core interrupt handling
    - `cSyscall`: switching user <-> kernel (syscall)
    - `cCtxSwitch`: scheduler context switching
    - `copyCostPerByte`: cost of `memcpy` (user <-> kernel <-> page cache)
    - `cLock`: synchronization / contention on mutexes/spinlocks -/
structure LinuxCost where
  cIrq : Nat
  cSyscall : Nat
  cCtxSwitch : Nat
  copyCostPerByte : Nat
  cLock : Nat
  deriving Repr

/-- Cost parameters for processing a batch of `batchSize` blocks in Revolution:
    - `cDoorbell`: one MMIO record for the entire batch (divided by `batchSize`)
    - `cRingDesc`: writing a descriptor to a lock-free SPSC ring (O(1))
    - `zeroCopy`: `0 * blockBytes` (transfer ownership of BuddyBlock page via MMU) -/
structure RevolutionCost where
  cDoorbell : Nat
  cRingDesc : Nat
  deriving Repr

/-- Total cost of processing `batchSize` blocks of size `blockBytes` in Linux. -/
def linuxBatchCost (l : LinuxCost) (batchSize blockBytes : Nat) : Nat :=
  batchSize * (l.cIrq + l.cSyscall + l.cCtxSwitch + l.copyCostPerByte * blockBytes + l.cLock)

/-- The total cost of processing `batchSize` blocks in Revolution (1 doorbell for the entire batch). -/
def revolutionBatchCost (r : RevolutionCost) (batchSize : Nat) : Nat :=
  r.cDoorbell + batchSize * r.cRingDesc

/-- Theorem 1 (Superiority of the zero-copy Revolution batch reactor over Linux):
    If Linux has a fixed overhead per block (syscall + ctx + copy + lock)
    exceeds the cost of writing a ring descriptor (`cRingDesc`), then with sufficient
    large batch (`batchSize ≥ 1` and depreciation `cDoorbell`) total cost
    Revolution is strictly less than the cost of Linux. -/
theorem revolution_beats_linux_on_batch (l : LinuxCost) (r : RevolutionCost)
    (batchSize blockBytes : Nat)
    (hsave : l.cIrq + l.cSyscall + l.cCtxSwitch + l.copyCostPerByte * blockBytes + l.cLock > r.cRingDesc)
    (hbatch : batchSize * ((l.cIrq + l.cSyscall + l.cCtxSwitch + l.copyCostPerByte * blockBytes + l.cLock) - r.cRingDesc) > r.cDoorbell) :
    revolutionBatchCost r batchSize < linuxBatchCost l batchSize blockBytes := by
  unfold revolutionBatchCost linuxBatchCost
  have hsub : batchSize * ((l.cIrq + l.cSyscall + l.cCtxSwitch + l.copyCostPerByte * blockBytes + l.cLock) - r.cRingDesc) + batchSize * r.cRingDesc
      = batchSize * (l.cIrq + l.cSyscall + l.cCtxSwitch + l.copyCostPerByte * blockBytes + l.cLock) := by
    rw [← Nat.mul_add]
    congr 1
    omega
  omega

/-- Theorem 2 (Linear scaling Thread-per-Core vs single core bottleneck):
    `cores` independent Shared-Nothing reactors without common locks give strictly
    `cores` times more throughput than 1 core (`Core 0`). -/
def singleCoreThroughput (perCore : Nat) : Nat := perCore
def multiCoreThroughput (cores perCore : Nat) : Nat := cores * perCore

theorem multicore_strictly_beats_single_core (cores perCore : Nat)
    (hcores : cores ≥ 2) (hwork : perCore ≥ 1) :
    singleCoreThroughput perCore < multiCoreThroughput cores perCore := by
  unfold singleCoreThroughput multiCoreThroughput
  have h1 : 1 * perCore < cores * perCore := Nat.mul_lt_mul_of_pos_right (by omega) (by omega)
  simpa using h1

/-- Theorem 3 (Mathematical explanation of the 200 KB/s ceiling at `waitForTimer(10 ms)`):
    If between protocol steps the reactor falls asleep on `sleepMs = 10 ms`, then in 1 second
    (`1000 ms`) no more than `1000 / 10 = 100` round trips are performed.
    With block size `blockKiB`, throughput is severely limited
    `100 * blockKiB` (for example, 100 * 1.2 KiB = 120 KB/s per 1 MTU packet!). -/
def maxOpsPerSec (windowMs sleepMs : Nat) : Nat := windowMs / sleepMs

theorem timer_10ms_caps_at_100_ops_per_sec :
    maxOpsPerSec 1000 10 = 100 := by
  decide

/-- Example for 1 MiB zero-copy block on 4 cores:
    With `cDoorbell = 200` cycles, `cRingDesc = 20` cycles, batch `M = 64` and
    Linux costs (syscall + ctx + copy 1 MiB) > 50,000 cycles/block,
    Revolution is orders of magnitude cheaper than Linux. -/
example :
    revolutionBatchCost ⟨200, 20⟩ 64 < linuxBatchCost ⟨500, 1000, 1500, 1, 300⟩ 64 (1024 * 1024) := by
  decide

end EfficiencyProofs.CostModelVsLinux
