/-Abstract platform capabilities for Revolution.
   Source: whitepaper/struct/technology/revolution/mechanism_hardware.md -/
namespace Platform

-- Semantic capabilities rather than specific instructions of a particular ISA.
inductive Capability where
  | cpu64
  | privilegeSeparation       -- privileged and restricted modes
  | contextSwitch            -- saving and restoring context
  | virtualMemory            -- page tables and address space switching
  | pagePermissions          -- read, write and execute rights, including NX/XN
  | tlbInvalidation
  | deviceAccessControl      -- limiting MMIO and IRQ routing
  | interrupts               -- interrupt processing and masking
  | timer
  | atomicOperations         -- atomic load/store, CAS and fetch-add or equivalents
  | memoryOrdering           -- acquire/release and barriers
  | interProcessorInterrupts
  | dmaIsolation             -- IOMMU or equivalent DMA protection
  deriving Repr, BEq, DecidableEq, ReflBEq, LawfulBEq

structure Capabilities where
  available : List Capability
  deriving Repr

-- Basic single-processor execution; W^X is enforced by OS policy.
def baseRequirements : List Capability :=
  [.cpu64, .privilegeSeparation, .contextSwitch, .virtualMemory,
   .pagePermissions, .tlbInvalidation, .deviceAccessControl,
   .interrupts, .timer, .atomicOperations, .memoryOrdering]

-- Additional requirements depend on the selected scenario.
def requirements (multipleCPUs untrustedDMA : Bool) : List Capability :=
  baseRequirements ++
    (if multipleCPUs then [.interProcessorInterrupts] else []) ++
    (if untrustedDMA then [.dmaIsolation] else [])

def missing (capabilities : Capabilities) (multipleCPUs untrustedDMA : Bool) : List Capability :=
  (requirements multipleCPUs untrustedDMA).filter (fun c => !capabilities.available.contains c)

example : missing ⟨baseRequirements⟩ false false = [] := by decide
example : missing ⟨baseRequirements⟩ true true = [.interProcessorInterrupts, .dmaIsolation] := by decide

end Platform
