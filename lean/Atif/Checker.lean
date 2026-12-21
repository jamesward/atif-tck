import Atif.Json

/-!
# What a checker reports

The state both checkers (`Atif.V1.Validate`, `Atif.V2.Check`) write into: violations, warnings,
and the media files a v1 document refers to (checked against the filesystem by `Atif.Adapter`).
-/
namespace Atif

structure Violation where
  rule    : String
  pointer : String
  message : String
  deriving Repr

def Violation.toJson (v : Violation) : Json :=
  Json.mkObj [("rule", v.rule), ("pointer", v.pointer), ("message", v.message)]

structure MediaRef where
  pointer : String
  path    : String

structure Out where
  violations : Array Violation := #[]
  warnings   : Array Violation := #[]
  media      : Array MediaRef := #[]

abbrev M := StateM Out

def fail (rule ptr msg : String) : M Unit :=
  modify fun o => { o with violations := o.violations.push ⟨rule, ptr, msg⟩ }

def warn (rule ptr msg : String) : M Unit :=
  modify fun o => { o with warnings := o.warnings.push ⟨rule, ptr, msg⟩ }

end Atif
