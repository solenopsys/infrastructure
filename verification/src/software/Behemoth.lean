import software.BuddyBlocks
import software.Detonation

/- Упрощённая модель Behemoth. Источник:
   whitepaper/struct/technology/behemoth/{subject,structure,mechanism}.md -/
namespace Behemoth

-- Другие представления могут быть добавлены без изменения базовых вариантов.
inductive Representation where
  | table
  | column
  | treeKV
  | other (name : String)
  deriving Repr, BEq

-- Лист ссылается на блок; ориентиры для отбора блоков пока не описаны.
inductive MetadataTree where
  | empty
  | block (data : BuddyBlocks.Block)
  | branch (left right : MetadataTree)
  deriving Repr, BEq

-- Имя идентифицирует набор данных, а не отдельную запись внутри него.
structure Entity where
  name : String
  definitionHash : String
  representation : Representation
  root : MetadataTree
  deriving Repr, BEq

-- Снимок состояния сущности отделён от хеша её определения.
structure EntityVersion where
  entityName : String
  root : MetadataTree
  deriving Repr

-- Индекс сам является сущностью и ссылается на индексируемую сущность.
structure Index where
  entity : Entity
  targetName : String
  deriving Repr, BEq

structure Relation where
  sourceName : String
  targetName : String
  deriving Repr, BEq

-- Шард — вычислительный RutineSet, а не часть хранимых данных.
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

-- Новое значение с новым корнем; запись блоков и публикация не моделируются.
def withRoot (entity : Entity) (root : MetadataTree) : Entity :=
  { entity with root := root }

end Behemoth
