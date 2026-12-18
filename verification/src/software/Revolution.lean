import software.HAL

/-Minimal abstract model of one Revolution node.
   Source: whitepaper/struct/technology/revolution/architecture.md -/

namespace Revolution

structure Routine where
  id : Nat
  memory : List Nat       -- segments explicitly provided by Owner
  devices : List Nat      -- devices explicitly provided by Owner
  deriving Repr

inductive MemoryRight where
  | read
  | write
  | execute
  deriving Repr, BEq

-- A memory object associates a segment with the Owner domain.
structure MemoryObject where
  segmentId : Nat
  ownerId : Nat
  deriving Repr

structure MemoryGrant where
  routineId : Nat
  segmentId : Nat
  rights : List MemoryRight
  deriving Repr

structure DeviceGrant where
  routineId : Nat
  deviceId : Nat
  deriving Repr

-- The child domain and its limits are only described here, not verified.
structure OwnerDomain where
  id : Nat
  parentId : Option Nat
  memory : List MemoryObject
  deriving Repr

structure Owner where
  routines : List Routine
  deriving Repr

structure Reactor where
  logicalCPU : Nat
  ready : List Routine
  deriving Repr

-- Revolution OS status on one computer.
structure OS where
  hal : HAL.Adapter
  owner : Owner
  reactors : List Reactor
  deriving Repr

structure Message where
  sender : Nat
  recipient : Nat
  value : Nat
  deriving Repr

-- Ring here is an abstract message queue, without a slot or capacity model.
abbrev Ring := List Message

-- The Owner prepares the routine; the availability and limits of resources here are given externally.
def prepare (id : Nat) (memory devices : List Nat) : Routine :=
  ⟨id, memory, devices⟩

-- Reactor executes one ready context, placing it at the end of the queue.
def step (reactor : Reactor) : Option (Nat × Reactor) :=
  match reactor.ready with
  | [] => none
  | routine :: rest => some (routine.id, { reactor with ready := rest ++ [routine] })

def send (ring : Ring) (message : Message) : Ring := ring ++ [message]

def canAccessMemory (routine : Routine) (segment : Nat) : Bool :=
  routine.memory.contains segment

-- The warranty only applies to this model verification and not to the actual MMU.
theorem no_ungranted_memory (routine : Routine) (segment : Nat)
    (h : segment ∉ routine.memory) : canAccessMemory routine segment = false := by
  simp [canAccessMemory, h]

end Revolution

