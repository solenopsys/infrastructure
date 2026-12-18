import software.Expansion
import software.BuddyBlocks

/-Abstract entities Evolution. Source:
   whitepaper/struct/technology/evolution/{subject,structure}.md -/
namespace Evolution

-- The values ​​of keys, signatures and hashes are conditional strings here.
structure Validator where
  publicKey : String
  deriving Repr

-- Accounting for rights and settlements: lines and quantities are conditional values.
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

-- The contract type specifies the composition of the executable RutineSet.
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

-- Links to results form inferred dependencies; DAG is not checked.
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
