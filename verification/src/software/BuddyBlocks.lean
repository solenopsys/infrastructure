/- Упрощённая модель BuddyBlocks и buddy-аллокатора.
   См. whitepaper/struct/technology/buddy/structure.md и
   contexts/buddy-allocation.md. -/
namespace BuddyBlocks

-- Идентификатор здесь условный: вычисление и проверка SHA-256 не моделируются.
structure Block where
  hash : String
  sizeKiB : Nat
  deriving Repr, BEq

-- Политика видимости относится к использованию блока, а не к его хешу.
inductive Visibility where
  | rootOnly (clusterKey : String) (nodeId : Nat)
  | node (clusterKey : String) (nodeId : Nat)
  | cluster (clusterKey : String)
  | network
  deriving Repr, BEq

structure ScopedBlock where
  block : Block
  visibility : Visibility
  deriving Repr, BEq

-- Хранимая копия блока на устройстве отдельного узла кластера.
structure LocalCopy where
  block : Block
  nodeId : Nat
  deviceId : Nat
  deriving Repr

-- Узел дерева представляет область; две ветви — её равные половины.
inductive Area where
  | free
  | used
  | split (left right : Area)
  deriving Repr, BEq

-- false — левая половина, true — правая.
abbrev Path := List Bool

-- Порядок 0 соответствует 4 КиБ, каждый следующий вдвое больше.
def sizeKiB (order : Nat) : Nat := 4 * 2 ^ order

-- Выделить область заданного порядка, разделяя свободные области пополам.
def allocate (order target : Nat) (area : Area) : Option (Area × Path) :=
  if target == order then
    match area with
    | .free => some (.used, [])
    | _ => none
  else
    match order, area with
    | 0, _ => none
    | _ + 1, .used => none
    | n + 1, .free =>
      match allocate n target .free with
      | some (left, path) => some (.split left .free, false :: path)
      | none => none
    | n + 1, .split left right =>
      match allocate n target left with
      | some (left', path) => some (.split left' right, false :: path)
      | none =>
        match allocate n target right with
        | some (right', path) => some (.split left right', true :: path)
        | none => none

-- Освободить выделенную область и объединить свободные половины.
def release (area : Area) (path : Path) : Option Area :=
  match area, path with
  | .used, [] => some .free
  | .split left right, direction :: rest => do
    let left' ← if direction then some left else release left rest
    let right' ← if direction then release right rest else some right
    match left', right' with
    | .free, .free => some .free
    | _, _ => some (.split left' right')
  | _, _ => none

-- 6 КиБ помещаются в 8 КиБ: из 16 КиБ выделяем половину.
example : allocate 2 1 .free = some (.split .used .free, [false]) := rfl
example : release (.split .used .free) [false] = some .free := rfl

end BuddyBlocks
