import software.Revolution

/-Properties of current model checks, not proof of operation of MMU or HAL. -/
namespace SecurityProofs

-- The general Owner does not expand the list of segments of an individual routine.
theorem shared_owner_does_not_grant_memory
    (owner : Revolution.Owner) (first second : Revolution.Routine) (segment : Nat)
    (_firstBelongs : first ∈ owner.routines)
    (_secondBelongs : second ∈ owner.routines)
    (notGranted : segment ∉ first.memory)
    (_secondHasAccess : Revolution.canAccessMemory second segment = true) :
    Revolution.canAccessMemory first segment = false := by
  exact Revolution.no_ungranted_memory first segment notGranted

-- The HAL check does not declare a capability that is not in the adapter profile.
theorem unsupported_hal_operation
    (adapter : HAL.Adapter) (operation : HAL.Operation)
    (notSupported : HAL.requiredCapability operation ∉ adapter.capabilities.available) :
    HAL.available adapter operation = false := by
  simp [HAL.available, HAL.supports, notSupported]

end SecurityProofs
