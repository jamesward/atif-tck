import Atif.Json

/-!
# Interpretations of the RFC's open questions

See `spec/v1.8/ambiguities.md`. The oracle can be run under any combination of answers, so it can
check an implementation *under that implementation's own declared interpretation*: whatever
disagreement is left is then a bug, not a difference of reading.
-/
namespace Atif.V1

inductive ToolCallIdScope | none | step | trajectory deriving DecidableEq, Repr
inductive AudioAliases | exact | aliases | aliasesNormalized deriving DecidableEq, Repr
inductive RefScope | parent | root deriving DecidableEq, Repr
inductive Negatives | allow | countsNonneg | harborSubset deriving DecidableEq, Repr

structure Interp where
  rejectUnknownFields : Bool := true              -- AMB-001
  rejectAgentOnlyOnOthers : Bool := true          -- AMB-002
  toolCallIdScope : ToolCallIdScope := .step      -- AMB-003
  audioAliases : AudioAliases := .aliases         -- AMB-004
  rejectDanglingRefs : Bool := true               -- AMB-005
  refScope : RefScope := .parent                  -- AMB-006
  versionGating : Bool := true                    -- AMB-007 (true = "declared")
  rejectEmptySteps : Bool := false                -- AMB-008
  -- AMB-009: only "iso8601-extended" is implemented
  integralFloatIsInt : Bool := true               -- AMB-010
  copiedContextSince : Nat := 0                   -- AMB-011 (minor version)
  negatives : Negatives := .countsNonneg          -- AMB-012
  deriving Repr

namespace Interp

def toJson (i : Interp) : Json :=
  let b (x : Bool) (t f : String) := Json.str (if x then t else f)
  Json.mkObj [
    ("AMB-001", b i.rejectUnknownFields "reject" "ignore"),
    ("AMB-002", b i.rejectAgentOnlyOnOthers "reject" "ignore"),
    ("AMB-003", .str (match i.toolCallIdScope with | .none => "none" | .step => "step" | .trajectory => "trajectory")),
    ("AMB-004", .str (match i.audioAliases with | .exact => "exact" | .aliases => "aliases" | .aliasesNormalized => "aliases-normalized")),
    ("AMB-005", b i.rejectDanglingRefs "reject" "ignore"),
    ("AMB-006", .str (match i.refScope with | .parent => "parent" | .root => "root")),
    ("AMB-007", b i.versionGating "declared" "latest"),
    ("AMB-008", b i.rejectEmptySteps "reject" "accept"),
    ("AMB-009", .str "iso8601-extended"),
    ("AMB-010", b i.integralFloatIsInt "accept" "reject"),
    ("AMB-011", .str s!"1.{i.copiedContextSince}"),
    ("AMB-012", .str (match i.negatives with | .allow => "allow" | .countsNonneg => "counts-nonneg" | .harborSubset => "harbor-subset")),
    ("AMB-013", .str "null-is-absent"),
    ("AMB-015", .str "contiguous"),
    ("AMB-017", .str "reject")
  ]

/-- Apply one `AMB-xxx=value` setting. -/
def set (i : Interp) (key value : String) : Except String Interp :=
  match key, value with
  | "AMB-001", "reject" => pure { i with rejectUnknownFields := true }
  | "AMB-001", "ignore" => pure { i with rejectUnknownFields := false }
  | "AMB-002", "reject" => pure { i with rejectAgentOnlyOnOthers := true }
  | "AMB-002", "ignore" => pure { i with rejectAgentOnlyOnOthers := false }
  | "AMB-003", "none" => pure { i with toolCallIdScope := .none }
  | "AMB-003", "step" => pure { i with toolCallIdScope := .step }
  | "AMB-003", "trajectory" => pure { i with toolCallIdScope := .trajectory }
  | "AMB-004", "exact" => pure { i with audioAliases := .exact }
  | "AMB-004", "aliases" => pure { i with audioAliases := .aliases }
  | "AMB-004", "aliases-normalized" => pure { i with audioAliases := .aliasesNormalized }
  | "AMB-005", "reject" => pure { i with rejectDanglingRefs := true }
  | "AMB-005", "ignore" => pure { i with rejectDanglingRefs := false }
  | "AMB-006", "parent" => pure { i with refScope := .parent }
  | "AMB-006", "root" => pure { i with refScope := .root }
  | "AMB-007", "declared" => pure { i with versionGating := true }
  | "AMB-007", "latest" => pure { i with versionGating := false }
  | "AMB-008", "reject" => pure { i with rejectEmptySteps := true }
  | "AMB-008", "accept" => pure { i with rejectEmptySteps := false }
  | "AMB-009", "iso8601-extended" => pure i
  | "AMB-010", "accept" => pure { i with integralFloatIsInt := true }
  | "AMB-010", "reject" => pure { i with integralFloatIsInt := false }
  | "AMB-011", v =>
    match v.splitOn "." with
    | ["1", m] => match m.toNat? with
      | some n => pure { i with copiedContextSince := n }
      | none => throw s!"bad version {v}"
    | _ => throw s!"bad version {v}"
  | "AMB-012", "allow" => pure { i with negatives := .allow }
  | "AMB-012", "counts-nonneg" => pure { i with negatives := .countsNonneg }
  | "AMB-012", "harbor-subset" => pure { i with negatives := .harborSubset }
  | "AMB-013", "null-is-absent" => pure i
  | "AMB-015", "contiguous" => pure i
  | "AMB-017", "reject" => pure i
  | k, v => throw s!"unsupported interpretation {k}={v}"

def parseSetting (i : Interp) (kv : String) : Except String Interp :=
  match kv.splitOn "=" with
  | [k, v] => i.set k v
  | _ => throw s!"expected AMB-xxx=value, got {kv}"

/-- Every interpretation the oracle can take (AMB-011 bounded to the RFC's versions, 1.0–1.8):
31,104 in all. -/
def all : List Interp := Id.run do
  let bools := [true, false]
  let mut out : Array Interp := #[]
  for a1 in bools do
   for a2 in bools do
    for a5 in bools do
     for a7 in bools do
      for a8 in bools do
       for a10 in bools do
        for a3 in [ToolCallIdScope.none, .step, .trajectory] do
         for a4 in [AudioAliases.exact, .aliases, .aliasesNormalized] do
          for a6 in [RefScope.parent, .root] do
           for a12 in [Negatives.allow, .countsNonneg, .harborSubset] do
            for a11 in List.range 9 do
              out := out.push { rejectUnknownFields := a1, rejectAgentOnlyOnOthers := a2, toolCallIdScope := a3,
                                audioAliases := a4, rejectDanglingRefs := a5, refScope := a6, versionGating := a7,
                                rejectEmptySteps := a8, integralFloatIsInt := a10, copiedContextSince := a11,
                                negatives := a12 }
  return out.toList

/-- The answers as the adapter protocol declares them (`"AMB-001" ↦ "reject"`, …). -/
def answers (i : Interp) : List (String × String) :=
  match i.toJson with
  | .obj kvs => kvs.toList.filterMap fun (k, v) => match v with | .str s => some (k, s) | _ => none
  | _ => []

/-- Does the runner run a case assuming `assumes` (`"AMB-001" ↦ "reject|ignore"`) against an
adapter declaring `i`? As `Runner.skipReason`: every assumed question must be answered one of
the assumed ways. -/
def compatible (assumes : List (String × String)) (i : Interp) : Bool :=
  let a := answers i
  assumes.all fun (k, v) => match a.lookup k with
    | some x => (v.splitOn "|").contains x
    | none => false

end Interp
end Atif.V1
