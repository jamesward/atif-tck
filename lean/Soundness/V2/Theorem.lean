import Soundness.V2.Cases

/-!
# Suite soundness for ATIF v2: the theorem

No correct v2 implementation fails any v2 case of the suite, under any combination of v2 answers
that the runner does not skip the case for.
-/
namespace Atif.Soundness
open Atif Atif.V2

/-- Every v2 case is fair. Decided by evaluation (`native_decide`: this trusts the Lean compiler). -/
theorem all_fair2 : ∀ c ∈ cases2, Fair2 c := by native_decide

/-- **Suite soundness, v2.** For every v2 case, every interpretation the runner runs it under, and
every answer a correct implementation may give, the runner passes it. -/
theorem sound2 : ∀ c ∈ cases2, ∀ i ∈ Interp2.all, Interp2.compatible c.assumes i = true →
    ∀ (rr : Bool) (a : Answer), Correct (c.violations i) rr a → passesRule c.rule rr a = true :=
  fun c hc i hi hcomp rr a hcorrect => fair_passes2 c i (all_fair2 c hc i hi hcomp) rr a hcorrect

end Atif.Soundness
