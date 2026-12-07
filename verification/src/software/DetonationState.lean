import software.Behemoth

/- Состояние и компоненты Detonation. Источник:
   whitepaper/struct/technology/detonation/structure.md -/
namespace Detonation

-- Логические роли; не предполагается отдельный процесс на каждом узле.
inductive Component where
  | ptah
  | bootstrap
  | monitor
  | hostRouter
  | gates
  | mosaic
  | dataEngine
  deriving Repr, BEq

-- Желаемая конфигурация хранится в KV-сущности Behemoth.
-- Поля ниже — абстрактная расшифровка; сериализация в блоки не задана.
structure Configuration where
  entity : Behemoth.Entity
  members : List Nat
  desiredTrees : List RutineSet
  placements : List Placement
  deriving Repr

def configEntity (definitionHash : String) (root : Behemoth.MetadataTree) : Behemoth.Entity :=
  ⟨"cluster-configuration", definitionHash, .treeKV, root⟩

-- Локальный снимок может отсутствовать и не обязательно совпадает с другими.
structure Snapshot where
  revision : Nat
  config : Configuration
  deriving Repr

inductive BootstrapState where
  | notStarted
  | discovering
  | joined
  deriving Repr

structure LocalState where
  nodeId : Nat
  bootstrap : BootstrapState
  snapshot : Option Snapshot
  deriving Repr

-- Решение здесь предоставляется извне; реализация VSR и его гарантии не заданы.
structure ConsensusDecision where
  snapshot : Snapshot
  deriving Repr

-- Применяет уже доверенное решение к локальному снимку, без проверки протокола.
def applyTrustedDecision (localState : LocalState) (decision : ConsensusDecision) : LocalState :=
  { localState with snapshot := some decision.snapshot }

end Detonation
