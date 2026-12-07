import software.Detonation
import software.BuddyBlocks

/- Минимальная модель Expansion как сети кластеров.
   Источник: whitepaper/struct/technology/expansion/structure.md -/
namespace Expansion

-- Объявленное размещение копий; доступность и целостность не проверяются.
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

-- Решение Expansion: какому кластеру предложить исполнение RutineSet.
structure Assignment where
  tree : Detonation.RutineSet
  clusterKey : String
  deriving Repr

structure Platform where
  clusters : List Detonation.Cluster
  assignments : List Assignment
  deriving Repr

-- Выбор кластера записывается отдельно от выбора узла внутри него.
def assign (platform : Platform) (tree : Detonation.RutineSet)
    (clusterKey : String) : Option Platform :=
  if platform.clusters.any (fun cluster => cluster.publicKey == clusterKey) then
    some { platform with assignments := platform.assignments ++ [⟨tree, clusterKey⟩] }
  else
    none

example (tree : Detonation.RutineSet) : assign ⟨[], []⟩ tree "missing" = none := rfl

end Expansion
