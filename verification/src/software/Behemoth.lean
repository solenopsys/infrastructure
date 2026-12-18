import software.BuddyBlocks
import software.Detonation

/-Simplified model of Behemoth. Source:
   whitepaper/struct/technology/behemoth/{subject,structure,mechanism}.md -/
namespace Behemoth

-- Other views can be added without changing the base options.
inductive Representation where
  | table
  | column
  | treeKV
  | other (name : String)
  deriving Repr, BEq

-- A sheet references a block; Guidelines for block selection have not yet been described.
inductive MetadataTree where
  | empty
  | block (data : BuddyBlocks.Block)
  | branch (left right : MetadataTree)
  deriving Repr, BEq

-- The name identifies the data set, not the individual record within it.
structure Entity where
  name : String
  definitionHash : String
  representation : Representation
  root : MetadataTree
  deriving Repr, BEq

-- The snapshot of an entity's state is separated from the hash of its definition.
structure EntityVersion where
  entityName : String
  root : MetadataTree
  deriving Repr

-- The index is itself an entity and refers to the entity being indexed.
structure Index where
  entity : Entity
  targetName : String
  deriving Repr, BEq

structure Relation where
  sourceName : String
  targetName : String
  deriving Repr, BEq

-- A shard is a computational RutineSet, not a piece of stored data.
structure Shard where
  tree : Detonation.RutineSet
  nodeId : Nat
  coreId : Nat
  deriving Repr

structure Engine where
  entities : List Entity
  indexes : List Index
  relations : List Relation
  shards : List Shard
  deriving Repr

-- New meaning with new root; block writing and publishing are not modeled.
def withRoot (entity : Entity) (root : MetadataTree) : Entity :=
  { entity with root := root }

end Behemoth
