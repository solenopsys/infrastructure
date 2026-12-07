import software.Revolution

/- Минимальная модель кластера. Источник:
   whitepaper/struct/technology/detonation/{structure,mechanism}.md -/
namespace Detonation

-- Узел — физическая или виртуальная платформа с работающей на ней ОС.
structure Node where
  id : Nat
  target : HAL.Target
  os : Revolution.OS
  deriving Repr

-- Один экземпляр RutineSet размещается целиком на одном узле.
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

-- Абстрактное сопоставление ключа, не криптографическая аутентификация.
def join (cluster : Cluster) (node : Node) (clusterKey : String) : Option Cluster :=
  if clusterKey == cluster.publicKey then
    some { cluster with nodes := cluster.nodes ++ [node] }
  else
    none

-- Фиксируем решение о размещении только для существующего узла.
-- Это не запуск рутин и не проверка доступных ресурсов.
def place (cluster : Cluster) (tree : RutineSet) (nodeId : Nat) : Option Cluster :=
  if cluster.nodes.any (fun node => node.id == nodeId) then
    some { cluster with placements := cluster.placements ++ [⟨tree, nodeId⟩] }
  else
    none

example (tree : RutineSet) : place ⟨"cluster-key", [], []⟩ tree 0 = none := rfl
example (node : Node) : join ⟨"cluster-key", [], []⟩ node "other-key" = none := rfl

end Detonation
