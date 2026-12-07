import software.HAL

/- Минимальная абстрактная модель одного узла Revolution.
   Источник: whitepaper/struct/technology/revolution/architecture.md -/

namespace Revolution

structure Routine where
  id : Nat
  memory : List Nat       -- сегменты, явно предоставленные Owner
  devices : List Nat      -- устройства, явно предоставленные Owner
  deriving Repr

inductive MemoryRight where
  | read
  | write
  | execute
  deriving Repr, BEq

-- Объект памяти связывает сегмент с доменом Owner.
structure MemoryObject where
  segmentId : Nat
  ownerId : Nat
  deriving Repr

structure MemoryGrant where
  routineId : Nat
  segmentId : Nat
  rights : List MemoryRight
  deriving Repr

structure DeviceGrant where
  routineId : Nat
  deviceId : Nat
  deriving Repr

-- Дочерний домен и его пределы здесь только описаны, не проверяются.
structure OwnerDomain where
  id : Nat
  parentId : Option Nat
  memory : List MemoryObject
  deriving Repr

structure Owner where
  routines : List Routine
  deriving Repr

structure Reactor where
  logicalCPU : Nat
  ready : List Routine
  deriving Repr

-- Состояние Revolution OS на одном компьютере.
structure OS where
  hal : HAL.Adapter
  owner : Owner
  reactors : List Reactor
  deriving Repr

structure Message where
  sender : Nat
  recipient : Nat
  value : Nat
  deriving Repr

-- Ring здесь — абстрактная очередь сообщений, без модели слотов и ёмкости.
abbrev Ring := List Message

-- Owner подготавливает рутину; наличие и пределы ресурсов здесь заданы извне.
def prepare (id : Nat) (memory devices : List Nat) : Routine :=
  ⟨id, memory, devices⟩

-- Reactor исполняет один готовый контекст, помещая его в конец очереди.
def step (reactor : Reactor) : Option (Nat × Reactor) :=
  match reactor.ready with
  | [] => none
  | routine :: rest => some (routine.id, { reactor with ready := rest ++ [routine] })

def send (ring : Ring) (message : Message) : Ring := ring ++ [message]

def canAccessMemory (routine : Routine) (segment : Nat) : Bool :=
  routine.memory.contains segment

-- Гарантия относится только к этой проверке модели, а не к реальной MMU.
theorem no_ungranted_memory (routine : Routine) (segment : Nat)
    (h : segment ∉ routine.memory) : canAccessMemory routine segment = false := by
  simp [canAccessMemory, h]

end Revolution

