import Atif.V1.Model

/-!
# ATIF rules as propositions

Every rule here carries the rule ID from `spec/v1.8/rules.json`. Each `Prop` has a `Decidable`
instance, and `Atif.V1.Validate` reports a violation exactly when `decide` says the `Prop` is false,
so what the checker enforces is what is written here.

The theorems at the end are claims the RFC itself makes (or that consumers rely on),
proved against these definitions.
-/
namespace Atif.V1

/-! ## ATIF-STEP-003 — step_id is the ordinal index, starting from 1 (AMB-015 = contiguous) -/

def StepIdsSeq (steps : List Step) : Prop :=
  steps.map (·.stepId) = (List.range steps.length).map (fun (i : Nat) => some ((i : Int) + 1))

instance (steps : List Step) : Decidable (StepIdsSeq steps) :=
  inferInstanceAs (Decidable (_ = _))

/-- Per-index form used for reporting: index `i` holds step_id `i + 1`. -/
def StepIdAt (i : Nat) (s : Step) : Prop := s.stepId = some ((i : Int) + 1)

instance (i : Nat) (s : Step) : Decidable (StepIdAt i s) := inferInstanceAs (Decidable (_ = _))

/-! ## ATIF-STEP-009 — llm_call_count = 0 on an agent step: no metrics, no reasoning_content -/

def NoLlmFieldsOnDispatch (s : Step) : Prop :=
  s.source = some .agent → s.llmCallCount = some 0 →
    s.hasMetrics = false ∧ s.hasReasoning = false

instance (s : Step) : Decidable (NoLlmFieldsOnDispatch s) := by
  unfold NoLlmFieldsOnDispatch; exact inferInstance

/-! ## ATIF-OBS-003 — source_call_id names a tool call of the same step -/

def SourceCallResolves (s : Step) (r : ObsResult) : Prop :=
  r.sourceCallId.all (fun id => decide (id ∈ s.toolCallIds)) = true

instance (s : Step) (r : ObsResult) : Decidable (SourceCallResolves s r) :=
  inferInstanceAs (Decidable (_ = _))

/-! ## ATIF-TC-005 — tool_call_id unique (AMB-003 = step scope) -/

def ToolCallIdsUniqueInStep (s : Step) : Prop := s.toolCallIds.Nodup

instance (s : Step) : Decidable (ToolCallIdsUniqueInStep s) :=
  inferInstanceAs (Decidable (List.Nodup _))

/-! ## ATIF-SUB-002 / ATIF-SUB-003 — embedded subagents carry unique trajectory_ids -/

def SubagentIdsPresent (ids : List (Option String)) : Prop := ∀ x ∈ ids, x.isSome = true

instance (ids : List (Option String)) : Decidable (SubagentIdsPresent ids) := by
  unfold SubagentIdsPresent; exact inferInstance

def SubagentIdsUnique (ids : List (Option String)) : Prop := (ids.filterMap id).Nodup

instance (ids : List (Option String)) : Decidable (SubagentIdsUnique ids) :=
  inferInstanceAs (Decidable (List.Nodup _))

/-! ## ATIF-REF-001 / ATIF-REF-002 — resolvable refs, by version -/

/-- v1.7+: at least one of `trajectory_id` / `trajectory_path`. -/
def RefValidV17 (r : Ref) : Prop := r.trajectoryId.isSome = true ∨ r.trajectoryPath.isSome = true

/-- v1.6 and earlier: `session_id` required; only file refs exist (`trajectory_id` was added in 1.7). -/
def RefValidV16 (r : Ref) : Prop := r.sessionId.isSome = true ∧ r.trajectoryId = none

instance (r : Ref) : Decidable (RefValidV17 r) := by unfold RefValidV17; exact inferInstance
instance (r : Ref) : Decidable (RefValidV16 r) := by unfold RefValidV16; exact inferInstance

/-- A pre-1.7 ref "that is actually resolvable" (RFC, Pre-v1.7 back-compat). -/
def ResolvablePre17 (r : Ref) : Prop := r.trajectoryPath.isSome = true

/-! ## ATIF-REF-004 — embedded refs resolve (AMB-005 = reject dangling) -/

def EmbeddedRefResolves (available : List String) (r : Ref) : Prop :=
  r.trajectoryPath.isNone = true → r.trajectoryId.all (fun id => decide (id ∈ available)) = true

instance (a : List String) (r : Ref) : Decidable (EmbeddedRefResolves a r) := by
  unfold EmbeddedRefResolves; exact inferInstance

/-! ## Consumer semantics: ATIF-SFT-001 / ATIF-SFT-002 -/

/-- A step is SFT-eligible unless it is copied context or a deterministic (non-LLM) dispatch. -/
def sftEligible (s : Step) : Bool :=
  !(s.isCopiedContext == some true) && !(s.source == some .agent && s.llmCallCount == some 0)

def sftFilter (steps : List Step) : List Step := steps.filter sftEligible

/-! ## Theorems -/

/-- A sequential step list starts at 1. -/
theorem stepIdsSeq_head {s : Step} {rest : List Step} (h : StepIdsSeq (s :: rest)) :
    s.stepId = some 1 := by
  unfold StepIdsSeq at h
  rw [List.length_cons, List.range_succ_eq_map] at h
  simp at h
  exact h.1

/-- ATIF-SFT-001: the SFT view never contains copied-context steps. -/
theorem sftFilter_no_copied (steps : List Step) :
    ∀ s ∈ sftFilter steps, s.isCopiedContext ≠ some true := by
  intro s hs h
  simp [sftFilter, sftEligible, h] at hs

/-- ATIF-SFT-002: the SFT view never contains deterministic agent dispatch steps. -/
theorem sftFilter_no_dispatch (steps : List Step) :
    ∀ s ∈ sftFilter steps, ¬ (s.source = some .agent ∧ s.llmCallCount = some 0) := by
  intro s hs ⟨h1, h2⟩
  simp [sftFilter, sftEligible, h1, h2] at hs

/-- Filtering keeps the original order and drops only steps (it is a sublist). -/
theorem sftFilter_sublist (steps : List Step) : (sftFilter steps).Sublist steps :=
  List.filter_sublist

/-- Filtering is idempotent: SFT pipelines may re-apply it safely. -/
theorem sftFilter_idem (steps : List Step) : sftFilter (sftFilter steps) = sftFilter steps := by
  simp [sftFilter, List.filter_filter]

/-- RFC v1.7 back-compat claim: every *resolvable* pre-1.7 ref is still valid in v1.7. -/
theorem ref_backcompat (r : Ref) (_h16 : RefValidV16 r) (hres : ResolvablePre17 r) :
    RefValidV17 r :=
  Or.inr hres

/-- RFC v1.7 breaking-change claim: a ref with only `session_id` was valid in v1.6
and is invalid in v1.7. -/
theorem ref_breaking : ∃ r : Ref, RefValidV16 r ∧ ¬ RefValidV17 r :=
  ⟨{ sessionId := some "s" }, by decide, by decide⟩

/-- In v1.7, `session_id` alone never makes a ref resolvable (ATIF-REFRES-001). -/
theorem session_id_not_resolution_key (r : Ref)
    (h : r.trajectoryId = none ∧ r.trajectoryPath = none) : ¬ RefValidV17 r := by
  simp [RefValidV17, h.1, h.2]

end Atif.V1
