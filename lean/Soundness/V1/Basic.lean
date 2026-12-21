import Atif.V1.Rules

/-!
# Suite soundness: what is claimed

A case is *fair* when, under every answer to the open questions that the runner does not skip it
for, the document breaks exactly the rules its expectation names: none for a valid case, its one
expected rule for an invalid one (`Fair`).

An implementation is *correct* on a document when it gives the specification's verdict, reports
only rules the document breaks, and, if it reports rule IDs, reports at least one when it rejects
(`Correct`). It may stop at its first violation.

`fair_passes`: on a fair case, every correct answer passes the runner's judgement (`passes`, which
is `Runner.judge`). `Atif.Soundness.sound` (in `Soundness.V1.Theorem`) applies it to every case.

Outside what is proved, and trusted: that `Atif.V1.Rules` says what the RFC says (it is written to
be reviewed against it), that `Atif.Json.parse` reads a document as implementations do, that
`passes` and `Interp.compatible` match the Scala runner's `judge` and `skipReason`, and the Lean
compiler, which `native_decide` uses to decide `Fair` for every case.
-/
namespace Atif.Soundness
open Atif Atif.V1

/-- A case, as `tools/gen_soundness.py` writes it from a manifest entry. -/
structure Case where
  id : String
  /-- The document's text (`trajectory.json`, for a directory case). -/
  text : String
  /-- `options.filesystem`: check that media files exist. -/
  filesystem : Bool := false
  /-- The files beside the document, relative to it. -/
  files : List String := []
  /-- The open-question answers the expectation depends on (`AMB-001 ↦ "reject|ignore"`). -/
  assumes : List (String × String) := []
  /-- `none`: expected valid. `some r`: expected invalid, for rule `r`. -/
  rule : Option String

def Case.doc (c : Case) : Except String Json := Json.parse c.text

def Case.env (c : Case) : Rules.Env :=
  { filesystem := c.filesystem
    fileExists := fun p => c.files.contains (if p.startsWith "./" then (p.drop 2).toString else p) }

/-- The rules the case's document breaks under `i`. -/
def Case.violations (c : Case) (i : Interp) : List String := Rules.violations i c.env c.doc

/-- `Fair`, for the case's document already read (so that deciding it reads the document once). -/
def FairOn (c : Case) (doc : Except String Json) : Prop :=
  ∀ i ∈ Interp.all, Interp.compatible c.assumes i = true → Rules.violations i c.env doc = c.rule.toList

instance (c : Case) (doc : Except String Json) : Decidable (FairOn c doc) := by unfold FairOn; exact inferInstance

/-- Under every interpretation the runner runs the case under, it breaks exactly the expected rules. -/
def Fair (c : Case) : Prop := FairOn c c.doc

instance (c : Case) : Decidable (Fair c) := inferInstanceAs (Decidable (FairOn c c.doc))

/-- What an adapter answers for a document: its verdict and the rule IDs it reports. -/
structure Answer where
  valid : Bool
  rules : List String

/-- An answer a correct implementation may give for a document that breaks exactly `broken`, when
it reports rule IDs (`reportsRules`, from `capabilities`) or not. -/
def Correct (broken : List String) (reportsRules : Bool) (a : Answer) : Prop :=
  (a.valid = true ↔ broken = []) ∧
  (∀ r ∈ a.rules, r ∈ broken) ∧
  (reportsRules = true → a.valid = false → a.rules ≠ [])

/-- The runner's judgement of an answer to a case expecting `rule` (`Runner.judge`): the verdict
must match, and an adapter that reports rule IDs must report the expected rule. -/
def passesRule (rule : Option String) (reportsRules : Bool) (a : Answer) : Bool :=
  a.valid == rule.isNone && (a.valid || !reportsRules || rule.all a.rules.contains)

/-- The judgement of an answer to a case. -/
def passes (c : Case) (reportsRules : Bool) (a : Answer) : Bool := passesRule c.rule reportsRules a

/-- When a document breaks exactly the expected rules, every answer a correct implementation may
give passes. The core of both the v1 and the v2 theorem. -/
theorem correct_passes (rule : Option String) (broken : List String) (hfair : broken = rule.toList)
    (rr : Bool) (a : Answer) (hc : Correct broken rr a) : passesRule rule rr a = true := by
  obtain ⟨hvalid, hsub, hnonempty⟩ := hc
  rw [hfair] at hvalid hsub
  cases hr : rule with
  | none =>
    simp [hr] at hvalid
    simp [passesRule, hvalid]
  | some r =>
    simp [hr] at hvalid hsub
    have hv : a.valid = false := by simpa using hvalid
    simp only [passesRule, hv, Option.isNone_some, Option.all_some]
    cases rr with
    | false => simp
    | true =>
      have hne := hnonempty rfl hv
      obtain ⟨x, hx⟩ := List.exists_mem_of_ne_nil _ hne
      have : x = r := hsub x hx
      subst this
      simp [hx]

/-- On a fair case, every answer a correct implementation may give passes. -/
theorem fair_passes (c : Case) (i : Interp) (hfair : c.violations i = c.rule.toList)
    (rr : Bool) (a : Answer) (hc : Correct (c.violations i) rr a) : passes c rr a = true :=
  correct_passes c.rule _ hfair rr a hc

end Atif.Soundness
