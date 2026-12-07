/- Абстрактные возможности платформы для Revolution.
   Источник: whitepaper/struct/technology/revolution/mechanism_hardware.md -/
namespace Platform

-- Семантические возможности, а не конкретные инструкции определённой ISA.
inductive Capability where
  | cpu64
  | privilegeSeparation       -- привилегированный и ограниченный режимы
  | contextSwitch            -- сохранение и восстановление контекста
  | virtualMemory            -- таблицы страниц и переключение адресных пространств
  | pagePermissions          -- права чтения, записи и исполнения, включая NX/XN
  | tlbInvalidation
  | deviceAccessControl      -- ограничение MMIO и маршрутизации IRQ
  | interrupts               -- обработка и маскирование прерываний
  | timer
  | atomicOperations         -- атомарные load/store, CAS и fetch-add или эквиваленты
  | memoryOrdering           -- acquire/release и барьеры
  | interProcessorInterrupts
  | dmaIsolation             -- IOMMU или эквивалентная защита DMA
  deriving Repr, BEq, DecidableEq, ReflBEq, LawfulBEq

structure Capabilities where
  available : List Capability
  deriving Repr

-- Базовое однопроцессорное исполнение; W^X обеспечивается политикой ОС.
def baseRequirements : List Capability :=
  [.cpu64, .privilegeSeparation, .contextSwitch, .virtualMemory,
   .pagePermissions, .tlbInvalidation, .deviceAccessControl,
   .interrupts, .timer, .atomicOperations, .memoryOrdering]

-- Дополнительные требования зависят от выбранного сценария.
def requirements (multipleCPUs untrustedDMA : Bool) : List Capability :=
  baseRequirements ++
    (if multipleCPUs then [.interProcessorInterrupts] else []) ++
    (if untrustedDMA then [.dmaIsolation] else [])

def missing (capabilities : Capabilities) (multipleCPUs untrustedDMA : Bool) : List Capability :=
  (requirements multipleCPUs untrustedDMA).filter (fun c => !capabilities.available.contains c)

example : missing ⟨baseRequirements⟩ false false = [] := by decide
example : missing ⟨baseRequirements⟩ true true = [.interProcessorInterrupts, .dmaIsolation] := by decide

end Platform
