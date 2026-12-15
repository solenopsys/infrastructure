import hardware.Capabilities

/- Minimal description of a single node’s hardware. -/
namespace Revolution

-- Target 64-bit ISAs; support for a specific platform is checked separately.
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

-- Individual structures can be extended with properties and operations for each device.
structure Disk where
  capacityGiB : Nat
  deriving Repr

structure NetworkCard where
  speedMbps : Nat
  deriving Repr

structure GPU where
  memoryGiB : Nat
  deriving Repr

-- Device protocols are not yet modeled.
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
