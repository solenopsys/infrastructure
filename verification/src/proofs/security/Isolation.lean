import software.Revolution

/- Свойства текущих проверок модели, не доказательство работы MMU или HAL. -/
namespace SecurityProofs

-- Общий Owner не расширяет список сегментов отдельной рутины.
theorem shared_owner_does_not_grant_memory
    (owner : Revolution.Owner) (first second : Revolution.Routine) (segment : Nat)
    (_firstBelongs : first ∈ owner.routines)
    (_secondBelongs : second ∈ owner.routines)
    (notGranted : segment ∉ first.memory)
    (_secondHasAccess : Revolution.canAccessMemory second segment = true) :
    Revolution.canAccessMemory first segment = false := by
  exact Revolution.no_ungranted_memory first segment notGranted

-- Проверка HAL не заявляет возможность, которой нет в профиле адаптера.
theorem unsupported_hal_operation
    (adapter : HAL.Adapter) (operation : HAL.Operation)
    (notSupported : HAL.requiredCapability operation ∉ adapter.capabilities.available) :
    HAL.available adapter operation = false := by
  simp [HAL.available, HAL.supports, notSupported]

end SecurityProofs
