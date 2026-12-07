import software.Expansion
import software.BuddyBlocks

/- Абстрактные сущности Evolution. Источник:
   whitepaper/struct/technology/evolution/{subject,structure}.md -/
namespace Evolution

-- Значения ключей, подписей и хешей здесь условные строки.
structure Validator where
  publicKey : String
  deriving Repr

-- Учёт прав и расчётов: строки и количества являются условными значениями.
structure Ownership where
  subjectKey : String
  resourceId : String
  deriving Repr

structure Payment where
  payerKey : String
  recipientKey : String
  asset : String
  amount : Nat
  deriving Repr

-- Тип контракта задаёт состав исполняемого RutineSet.
structure Contract where
  id : String
  tree : Detonation.RutineSet
  deriving Repr

structure Transaction where
  id : String
  senderKey : String
  signature : String
  contractId : String
  input : BuddyBlocks.Block
  deriving Repr

-- Ссылки на результаты образуют предполагаемые зависимости; DAG не проверяется.
structure Result where
  transactionId : String
  output : BuddyBlocks.Block
  stateRoot : String
  dependencies : List String
  deriving Repr

structure Ledger where
  validators : List Validator
  contracts : List Contract
  transactions : List Transaction
  results : List Result
  deriving Repr



end Evolution
