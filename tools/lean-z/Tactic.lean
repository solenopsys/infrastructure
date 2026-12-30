import Checker
namespace Proof

-- Generate one preorder word per query. Query 0 yields the root and size.
-- The caller retains the generated prefix. No proof state is shared between calls.
def word (kind t limit binder : UInt64) :=
  kind + (t <<< 4) + (limit <<< 20) + (binder <<< 42)

-- Introductions form the initial chain of arrows. Search their domains
-- for an exact hypothesis or a function returning the requested type.
partial def lookupHyp (a : @& Array UInt64) (goal wanted index mode : UInt64) : UInt64 :=
  let arrow := shape a goal
  if arrow == 0 then 0
  else
    let t := dom arrow
    let key := if mode == 0 then t else cod (shape a t)
    if key == wanted then word 1 t 0 index
    else lookupHyp a (cod arrow) wanted (index+1) mode

-- Prefer exact, then apply the first matching unary implication. The
-- recursion limit also bounds cyclic hypothesis chains.
partial def derive (a : @& Array UInt64) (wanted pos query fuel : UInt64) : UInt64 :=
  let goal := read a 1
  let exactHyp := lookupHyp a goal wanted 0 0
  if exactHyp != 0 then exactHyp + ((pos+1) <<< 20)
  else if fuel == 0 then 0
  else
    let f := lookupHyp a goal wanted 0 1
    if f == 0 then 0
    else
      let arg := derive a (dom (shape a (ty f))) (pos+2) query (fuel-1)
      if arg == 0 then 0
      else if query <= pos then word 5 wanted (stop arg) 0
      else if query == pos+1 then f + ((pos+2) <<< 20)
      else arg

partial def introduce (a : @& Array UInt64) (goal pos query : UInt64) : UInt64 :=
  if pos >= 128 then 0
  else
    let arrow := shape a goal
    if arrow == 0 then derive a goal pos query 32
    else
      let body := introduce a (cod arrow) (pos+1) query
      if body == 0 then 0
      else if query <= pos then word 2 goal (stop body) 0
      else body

def synthesize (a : @& Array UInt64) : UInt64 :=
  let base := read a 0
  let goal := read a 1
  if base < 3 || base > 65537 || (base+1).toNat != a.size then 0
  else if goal == 0 || goal+1 >= base || shape a 1 != 0 || !table a 1 base then 0
  else introduce a goal 0 (read a base)
end Proof
