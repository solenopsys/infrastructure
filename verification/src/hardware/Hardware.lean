import hardware.Capabilities

/- Минимальное описание оборудования одного узла. -/
namespace Revolution

-- Целевые 64-битные ISA; поддержка конкретной платформы проверяется отдельно.
inductive Architecture where
  | x86_64
  | arm64
  | riscv64
  deriving Repr, BEq

structure Core where
  id : Nat
  logicalCPUs : List Nat
  deriving Repr

structure Processor where
  architecture : Architecture
  cores : List Core
  deriving Repr

-- Отдельные структуры можно расширять свойствами и операциями каждого устройства.
structure Disk where
  capacityGiB : Nat
  deriving Repr

structure NetworkCard where
  speedMbps : Nat
  deriving Repr

structure GPU where
  memoryGiB : Nat
  deriving Repr

-- Протоколы работы устройств пока не моделируются.
inductive DeviceKind where
  | disk (device : Disk)
  | networkCard (device : NetworkCard)
  | gpu (device : GPU)
  deriving Repr

structure Device where
  id : Nat
  kind : DeviceKind
  deriving Repr

structure Hardware where
  processor : Processor
  memorySegments : List Nat
  devices : List Device
  capabilities : Platform.Capabilities
  deriving Repr

end Revolution
