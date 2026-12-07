import software.Detonation

-- Локальная сеть описывает подключённые узлы, независимо от кластеров.
namespace LocalNetwork

structure Network where
  nodes : List Detonation.Node
  deriving Repr

end LocalNetwork
