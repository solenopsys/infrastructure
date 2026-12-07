import software.Detonation
import software.Evolution

/- Инфраструктурный узел — кластер с указанной ролью в сети. -/
namespace Infrastructure

inductive NodeType where
  | evolution
  | gate
  | expansion
  | ground
  deriving Repr, BEq


-- Цитадель объединяет Expansion и Evolution, сохраняя их раздельные роли.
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
