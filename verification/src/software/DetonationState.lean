import software.Behemoth

/-Detonation condition and components. Source:
   whitepaper/struct/technology/detonation/structure.md -/
namespace Detonation

-- Logical roles; There is no assumption of a separate process on each node.
inductive Component where
  | ptah
  | bootstrap
  | monitor
  | hostRouter
  | gates
  | mosaic
  | dataEngine
  deriving Repr, BEq

-- The desired configuration is stored in the Behemoth KV entity.
-- The fields below are an abstract transcript; block serialization is not specified.
structure Configuration where
  entity : Behemoth.Entity
  members : List Nat
  desiredTrees : List RutineSet
  placements : List Placement
  deriving Repr

def configEntity (definitionHash : String) (root : Behemoth.MetadataTree) : Behemoth.Entity :=
  ⟨"cluster-configuration", definitionHash, .treeKV, root⟩

-- A local snapshot may not be present and is not necessarily the same as others.
structure Snapshot where
  revision : Nat
  config : Configuration
  deriving Repr

inductive BootstrapState where
  | notStarted
  | discovering
  | joined
  deriving Repr

structure LocalState where
  nodeId : Nat
  bootstrap : BootstrapState
  snapshot : Option Snapshot
  deriving Repr

-- The solution here is provided externally; the VSR implementation and its guarantees are not specified.
structure ConsensusDecision where
  snapshot : Snapshot
  deriving Repr

-- Applies an already trusted solution to a local snapshot, without checking the protocol.
def applyTrustedDecision (localState : LocalState) (decision : ConsensusDecision) : LocalState :=
  { localState with snapshot := some decision.snapshot }

end Detonation
