import hardware.Hardware

/- Проектная модель HAL Revolution: общий интерфейс и адаптеры платформ.
   Источник: whitepaper/struct/technology/revolution/mechanism_hal.md -/
namespace HAL

inductive Hypervisor where
  | kvmQemu
  | qemu
  | other (name : String)
  deriving Repr

-- Гостю доступны виртуальные CPU, память и устройства; не ресурсы хоста напрямую.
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

-- Это конфигурация статически собираемого HAL, а не рутина или драйвер.
structure Adapter where
  arch : Revolution.Architecture
  platform : PlatformBackend
  board : Option String
  capabilities : Platform.Capabilities
  paravirtualOperations : Bool
  deriving Repr

-- Выбор arch, platform и board backend из описания целевой платформы.
def adapt (target : Target) : Adapter :=
  match target with
  | .bareMetal hardware board =>
      ⟨hardware.processor.architecture, .bareMetal, some board, hardware.capabilities, false⟩
  | .virtualMachine vm =>
      ⟨vm.guestHardware.processor.architecture, .virtualMachine, none,
        vm.guestHardware.capabilities, vm.paravirtualOperations⟩

-- Неподдерживаемые возможности сообщаются явно; скрытая эмуляция не предполагается.
def supports (adapter : Adapter) (capability : Platform.Capability) : Bool :=
  adapter.capabilities.available.contains capability

-- Общие классы операций для Owner и Reactor; политика полномочий здесь не задана.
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

-- Проверка наличия возможности, а не исполнение операции и не проверка прав.
def available (adapter : Adapter) (operation : Operation) : Bool :=
  supports adapter (requiredCapability operation)

end HAL
