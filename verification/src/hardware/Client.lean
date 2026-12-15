/- User devices on which the interface can be displayed. -/
namespace ClientHardware

inductive Device where
  | desktop
  | laptop
  | smartphone
  | tablet
  | embedded
  deriving Repr, BEq

end ClientHardware
