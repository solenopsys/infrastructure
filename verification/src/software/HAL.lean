import hardware.Hardware

/-HAL Revolution design model: common interface and platform adapters.
   Source: whitepaper/struct/technology/revolution/mechanism_hal.md -/
namespace HAL

inductive Hypervisor where
  | kvmQemu
  | qemu
  | other (name : String)
  deriving Repr

-- The guest has access to virtual CPUs, memory and devices; not host resources directly.
structure VirtualMachine where
  hypervisor : Hypervisor
  guestHardware : Revolution.Hardware
  paravirtualOperations : Bool
  deriving Repr

inductive Target where
  | bareMetal (hardware : Revolution.Hardware) (board : String)
  | virtualMachine (vm : VirtualMachine)
  deriving Repr

inductive PlatformBackend where
  | bareMetal
  | virtualMachine
  deriving Repr, BEq

-- This is a configuration of a statically assembled HAL, not a routine or driver.
structure Adapter where
  arch : Revolution.Architecture
  platform : PlatformBackend
  board : Option String
  capabilities : Platform.Capabilities
  paravirtualOperations : Bool
  deriving Repr

-- Selecting arch, platform and board backend from the target platform description.
def adapt (target : Target) : Adapter :=
  match target with
  | .bareMetal hardware board =>
      ⟨hardware.processor.architecture, .bareMetal, some board, hardware.capabilities, false⟩
  | .virtualMachine vm =>
      ⟨vm.guestHardware.processor.architecture, .virtualMachine, none,
        vm.guestHardware.capabilities, vm.paravirtualOperations⟩

-- Unsupported features are communicated explicitly; hidden emulation is not expected.
def supports (adapter : Adapter) (capability : Platform.Capability) : Bool :=
  adapter.capabilities.available.contains capability

-- Common operation classes for Owner and Reactor; no permission policy is specified here.
inductive Operation where
  | switchContext
  | mapMemory
  | switchAddressSpace
  | invalidateTLB
  | routeInterrupt
  | sendIPI
  | setTimer
  | mapDevice
  | isolateDMA
  deriving Repr

def requiredCapability (operation : Operation) : Platform.Capability :=
  match operation with
  | .switchContext => .contextSwitch
  | .mapMemory | .switchAddressSpace => .virtualMemory
  | .invalidateTLB => .tlbInvalidation
  | .routeInterrupt => .interrupts
  | .sendIPI => .interProcessorInterrupts
  | .setTimer => .timer
  | .mapDevice => .deviceAccessControl
  | .isolateDMA => .dmaIsolation

-- Checking for availability, not performing an operation or checking permissions.
def available (adapter : Adapter) (operation : Operation) : Bool :=
  supports adapter (requiredCapability operation)

end HAL
