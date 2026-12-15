import software.Detonation

-- A local network describes connected nodes independently of clusters.
namespace LocalNetwork

structure Network where
  nodes : List Detonation.Node
  deriving Repr

end LocalNetwork
