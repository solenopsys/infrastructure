import software.Detonation
import software.Evolution

/-An infrastructure node is a cluster with a specified role in the network. -/
namespace Infrastructure

inductive NodeType where
  | evolution
  | gate
  | expansion
  | ground
  deriving Repr, BEq


-- Citadel combines Expansion and Evolution while maintaining their separate roles.
structure Citadel where
  expansion : Expansion.Platform
  evolution : Evolution.Ledger
  deriving Repr

structure Node where
  cluster : Detonation.Cluster
  kind : NodeType
  deriving Repr

structure Network where
  nodes : List Node
  deriving Repr

end Infrastructure
