import Soundness.V1.Cases

/-!
# Suite soundness: the theorem

No correct implementation fails any case of the suite, under any answers to the open questions
that the runner does not skip the case for.
-/
namespace Atif.Soundness
open Atif Atif.V1

/-- Every case is fair. Decided by evaluation, for every case and every interpretation the case
runs under (`native_decide`: this trusts the Lean compiler). -/
theorem all_fair : ∀ c ∈ cases, Fair c := by native_decide

/-- **Suite soundness.** For every case, every interpretation the runner runs it under, and every
answer a correct implementation may give, the runner passes it. -/
theorem sound : ∀ c ∈ cases, ∀ i ∈ Interp.all, Interp.compatible c.assumes i = true →
    ∀ (rr : Bool) (a : Answer), Correct (c.violations i) rr a → passes c rr a = true :=
  fun c hc i hi hcomp rr a hcorrect => fair_passes c i (all_fair c hc i hi hcomp) rr a hcorrect

end Atif.Soundness
