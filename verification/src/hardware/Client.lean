/- Устройства пользователя, на которых может отображаться интерфейс. -/
namespace ClientHardware

inductive Device where
  | desktop
  | laptop
  | smartphone
  | tablet
  | embedded
  deriving Repr, BEq

end ClientHardware
