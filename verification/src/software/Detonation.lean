import software.Revolution

/-Minimal cluster model. Source:
   whitepaper/struct/technology/detonation/{structure,mechanism}.md -/
namespace Detonation

-- A node is a physical or virtual platform with an OS running on it.
structure Node where
  id : Nat
  target : HAL.Target
  os : Revolution.OS
  deriving Repr

-- One RutineSet instance resides entirely on one node.
structure RutineSet where
  id : Nat
  routines : List Revolution.Routine
  deriving Repr

structure Placement where
  tree : RutineSet
  nodeId : Nat
  deriving Repr

structure Cluster where
  publicKey : String
  nodes : List Node
  placements : List Placement
  deriving Repr

-- Abstract key mapping, not cryptographic authentication.
def join (cluster : Cluster) (node : Node) (clusterKey : String) : Option Cluster :=
  if clusterKey == cluster.publicKey then
    some { cluster with nodes := cluster.nodes ++ [node] }
  else
    none

-- We fix the placement decision only for the existing node.
-- This is not running routines or checking available resources.
def place (cluster : Cluster) (tree : RutineSet) (nodeId : Nat) : Option Cluster :=
  if cluster.nodes.any (fun node => node.id == nodeId) then
    some { cluster with placements := cluster.placements ++ [⟨tree, nodeId⟩] }
  else
    none

example (tree : RutineSet) : place ⟨"cluster-key", [], []⟩ tree 0 = none := rfl
example (node : Node) : join ⟨"cluster-key", [], []⟩ node "other-key" = none := rfl

end Detonation
