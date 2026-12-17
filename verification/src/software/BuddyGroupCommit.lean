/- Abstract sector-device protocol. A root with a torn checksum is ignored.
   A completed data barrier persists every submitted page. Allocator recovery
   traverses the selected tree, so unreferenced staging pages become free.
   This models those assumptions, not the implementation of a disk controller. -/
namespace BuddyGroupCommit

abbrev Page := Nat
abbrev Tree := Page → Prop

structure Mutation where
  old : Tree
  keep : Tree
  fresh : Tree
  shared : ∀ p, keep p → old p
  cow : ∀ p, fresh p → ¬ old p

def next (m : Mutation) : Tree := fun p => m.keep p ∨ m.fresh p

inductive Phase where
  | staging | dataFlushed | rootPending | committed
  deriving DecidableEq

inductive Step : Phase → Phase → Prop where
  | write : Step .staging .staging
  | flushData : Step .staging .dataFlushed
  | publish : Step .dataFlushed .rootPending
  | flushRoot : Step .rootPending .committed

theorem publication_requires_barrier {s} (h : Step s .rootPending) :
    s = .dataFlushed := by cases h; rfl

def useNew (s : Phase) (valid : Bool) : Prop :=
  s = .committed ∨ (s = .rootPending ∧ valid = true)

def recover (m : Mutation) (s : Phase) (valid : Bool) : Tree :=
  if s = .committed ∨ (s = .rootPending ∧ valid = true) then next m else m.old

theorem atomic (m : Mutation) (s : Phase) (valid : Bool) :
    recover m s valid = m.old ∨ recover m s valid = next m := by
  unfold recover
  split <;> simp

theorem old_intact (m : Mutation) (p : Page) (live : m.old p) : ¬ m.fresh p :=
  fun written => m.cow p written live

theorem recovered_durable (m : Mutation) (s : Phase) (valid : Bool) (p : Page)
    (live : recover m s valid p) : m.old p ∨ (s ≠ .staging ∧ m.fresh p) := by
  unfold recover at live
  split at live
  · rename_i published
    rcases live with kept | added
    · exact Or.inl (m.shared p kept)
    · refine Or.inr ⟨?_, added⟩
      intro eq
      simp [eq] at published
  · exact Or.inl live

theorem rollback_releases_all (m : Mutation) (s : Phase) (valid : Bool)
    (rollback : ¬ useNew s valid) (p : Page) (reserved : m.fresh p) :
    ¬ recover m s valid p := by
  unfold useNew at rollback
  simpa [recover, rollback] using m.cow p reserved

end BuddyGroupCommit
