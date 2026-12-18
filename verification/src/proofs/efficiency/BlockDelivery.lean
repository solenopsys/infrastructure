import proofs.efficiency.BlockReplication

/-Abstract delivery by hashes; delays and events are specified by the model.
   There is no content of blocks and concepts of the video or application. -/
namespace EfficiencyProofs.BlockDelivery

abbrev BlockId := String
abbrev Region := String
abbrev NodeId := Nat
abbrev Hits := BlockReplication.Hits

structure NetworkState where
  hits : Hits
  copies : BlockId → List NodeId

-- Expansion answer: sources for a specific block; decision on client requests.
def sources (state : NetworkState) (block : BlockId) : List NodeId :=
  state.copies block

def recordRequest (state : NetworkState) (block : BlockId) (region : Region) : NetworkState :=
  { state with hits := BlockReplication.recordHit state.hits block region }

-- Indicates completed copying. Network,failures and node selection are not implemented.
def addCopy (state : NetworkState) (block : BlockId) (target : NodeId) : NetworkState :=
  { state with copies := fun b => if b = block then target :: state.copies b else state.copies b }

-- Solution condition: there is demand, the donor already has the block, a new copy
-- no further from the consumer according to the chosen metric and does not exist in advance.
def canReplicate (state : NetworkState) (distance : NodeId → Region → Nat)
    (block : BlockId) (region : Region) (donor target : NodeId) : Prop :=
  state.hits block region > 0 ∧ donor ∈ sources state block ∧
  target ∉ sources state block ∧ distance target region ≤ distance donor region

-- The query entry does not change the sources of any block.
theorem request_preserves_sources (state : NetworkState) (block queried : BlockId) (region : Region) :
    sources (recordRequest state block region) queried = sources state queried := rfl

-- Adding a copy of one block does not change the sources of other blocks.
theorem copy_does_not_change_other_block (state : NetworkState) (block other : BlockId)
    (target : NodeId) (different : other ≠ block) :
    sources (addCopy state block target) other = sources state other := by
  simp [sources, addCopy, different]

-- After a successful copy, the donor is saved and a new copy is available.
theorem copy_preserves_donor (state : NetworkState) (block : BlockId) (donor target : NodeId)
    (existsBefore : donor ∈ sources state block) :
    donor ∈ sources (addCopy state block target) block := by
  simp [sources, addCopy] at *
  exact Or.inr existsBefore

theorem new_copy_available (state : NetworkState) (block : BlockId) (target : NodeId) :
    target ∈ sources (addCopy state block target) block := by
  simp [sources, addCopy]

-- If the authorized copy has completed, there is an available source no further than the donor.
theorem replica_no_farther (state : NetworkState) (distance : NodeId → Region → Nat)
    (block : BlockId) (region : Region) (donor target : NodeId)
    (allowed : canReplicate state distance block region donor target) :
    ∃ source ∈ sources (addCopy state block target) block,
      distance source region ≤ distance donor region := by
  exact ⟨target, new_copy_available state block target, allowed.2.2.2⟩

-- Ideal concurrency timing model: independent sources,
-- start simultaneously, the time of each transmission is known in advance.
def parallelTime : List Nat → Nat
  | [] => 0
  | t :: ts => max t (parallelTime ts)

def sequentialTime : List Nat → Nat
  | [] => 0
  | t :: ts => t + sequentialTime ts

theorem parallel_no_slower_than_sequential (times : List Nat) :
    parallelTime times ≤ sequentialTime times := by
  induction times with
  | nil => simp [parallelTime, sequentialTime]
  | cons t ts ih =>
    simp only [parallelTime, sequentialTime]
    apply Nat.max_le.mpr
    constructor
    · omega
    · omega

-- One example: a block request in a region, donor 0 and closer node 1.
def exampleState : NetworkState := ⟨fun _ _ => 0, fun b => if b = "block-A" then [0] else []⟩
def exampleDistance (node : NodeId) (_region : Region) : Nat := if node = 0 then 100 else 20

example : canReplicate (recordRequest exampleState "block-A" "region-X")
    exampleDistance "block-A" "region-X" 0 1 := by
  simp [canReplicate, recordRequest, BlockReplication.recordHit, exampleState,
    exampleDistance, sources]

example : parallelTime [10, 10, 10, 10] = 10 ∧ sequentialTime [10, 10, 10, 10] = 40 := by
  decide

end EfficiencyProofs.BlockDelivery
