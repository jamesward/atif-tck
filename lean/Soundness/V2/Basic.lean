import Soundness.V1.Basic
import Atif.V2.Rules

/-!
# Suite soundness for ATIF v2: what is claimed

The same claim as for v1 (`Soundness.V1.Basic`), for the v2 cases: a v2 case is *fair* when, under
every combination of v2 answers (`Atif.V2.Interp2.all`, AMB-101 to AMB-110) that the runner does
not skip it for, its document breaks exactly its expected rules according to the declarative v2
specification (`Atif.V2.Rules.violations`). `fair_passes2`: on a fair case every answer a correct
implementation may give passes the runner's judgement. It is `correct_passes`, shared with v1.

Trusted, as for v1: that `Atif.V2.Rules` says what SPEC.md and the schemas say (it is written to
be reviewed against them), that `Atif.Json.parse` reads each line as implementations do, that
`passesRule` and `Interp2.compatible` match the Scala runner, and the Lean compiler.
-/
namespace Atif.Soundness
open Atif Atif.V2

/-- A v2 case, as `tools/gen_soundness.py` writes it from a manifest entry. -/
structure Case2 where
  id : String
  /-- The document's text (NDJSON). -/
  text : String
  /-- The open-question answers the expectation depends on (`AMB-101 ↦ "reject"`). -/
  assumes : List (String × String) := []
  /-- `none`: expected valid. `some r`: expected invalid, for rule `r`. -/
  rule : Option String

/-- The rules the case's document breaks under `i`. -/
def Case2.violations (c : Case2) (i : Interp2) : List String := V2.Rules.violations i c.text

/-- Under every v2 interpretation the runner runs the case under, it breaks exactly the expected
rules. -/
def Fair2 (c : Case2) : Prop :=
  ∀ i ∈ Interp2.all, Interp2.compatible c.assumes i = true → c.violations i = c.rule.toList

instance (c : Case2) : Decidable (Fair2 c) := by unfold Fair2; exact inferInstance

/-- On a fair v2 case, every answer a correct implementation may give passes. -/
theorem fair_passes2 (c : Case2) (i : Interp2) (hfair : c.violations i = c.rule.toList)
    (rr : Bool) (a : Answer) (hc : Correct (c.violations i) rr a) : passesRule c.rule rr a = true :=
  correct_passes c.rule _ hfair rr a hc

end Atif.Soundness
