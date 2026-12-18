import software.Detonation
import software.BuddyBlocks

/-Minimal model of Expansion as a network of clusters.
   Source: whitepaper/struct/technology/expansion/structure.md -/
namespace Expansion

-- Announced placement of copies; Availability and integrity are not checked.
structure BlockLocation where
  block : BuddyBlocks.Block
  clusterKeys : List String
  deriving Repr

structure ResourceOffer where
  clusterKey : String
  cpuUnits : Nat
  memoryMiB : Nat
  storageGiB : Nat
  deriving Repr

-- Expansion solution: which cluster to offer the execution of RutineSet.
structure Assignment where
  tree : Detonation.RutineSet
  clusterKey : String
  deriving Repr

structure Platform where
  clusters : List Detonation.Cluster
  assignments : List Assignment
  deriving Repr

-- The selection of a cluster is recorded separately from the selection of a node within it.
def assign (platform : Platform) (tree : Detonation.RutineSet)
    (clusterKey : String) : Option Platform :=
  if platform.clusters.any (fun cluster => cluster.publicKey == clusterKey) then
    some { platform with assignments := platform.assignments ++ [⟨tree, clusterKey⟩] }
  else
    none

example (tree : Detonation.RutineSet) : assign ⟨[], []⟩ tree "missing" = none := rfl

end Expansion
