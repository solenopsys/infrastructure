/-Simplified model of BuddyBlocks and buddy allocator.
   See whitepaper/struct/technology/buddy/structure.md and
   contexts/buddy-allocation.md. -/
namespace BuddyBlocks

-- The identifier here is conditional: SHA-256 calculation and verification are not simulated.
structure Block where
  hash : String
  sizeKiB : Nat
  deriving Repr, BEq

-- The visibility policy refers to the usage of the block, not its hash.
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

-- A stored copy of the block on the device of a separate cluster node.
structure LocalCopy where
  block : Block
  nodeId : Nat
  deviceId : Nat
  deriving Repr

-- A tree node represents a region; two branches are its equal halves.
inductive Area where
  | free
  | used
  | split (left right : Area)
  deriving Repr, BEq

-- false - left half, true - right.
abbrev Path := List Bool

-- Order 0 corresponds to 4 KiB, each subsequent one is twice as large.
def sizeKiB (order : Nat) : Nat := 4 * 2 ^ order

-- Select an area of ​​a given order, dividing the free areas in half.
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

-- Free the selected area and merge the free halves.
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

-- 6 KiB fits into 8 KiB: out of 16 KiB we allocate half.
example : allocate 2 1 .free = some (.split .used .free, [false]) := rfl
example : release (.split .used .free) [false] = some .free := rfl

end BuddyBlocks
