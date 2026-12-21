import Atif.Json

/-!
# ATIF v2.0: field types and the open questions

`Schema.lean` (generated from the normative JSON Schemas) describes every object with these
types; `Check.lean` walks documents against it. `Interp2` holds the answers to the v2 open
questions in `spec/v2.0/ambiguities.md` (AMB-101 onwards), as `Interp` does for v1.
-/
namespace Atif.V2

inductive Ty where
  /-- A string of at least `minLen` code points. -/
  | str (minLen : Nat)
  /-- An integer; `wide` is int64 on the wire (atif.proto), otherwise int32. -/
  | int (min max : Option Int) (wide : Bool)
  | num (min : Option Int)
  | bool
  /-- An array of at least `minItems` items. -/
  | arr (item : Ty) (minItems : Nat)
  /-- An object, by its JSON Schema name in `objects`. -/
  | ref (name : String)
  /-- A closed vocabulary. -/
  | enum (values : List String)
  | const (v : String)
  /-- RFC 3339 date-time. -/
  | timestamp
  /-- `urn:sha256:<64 lowercase hex>`. -/
  | sha256
  /-- Any JSON object (opaque payloads such as `arguments`). -/
  | jsonObj
  /-- Namespaced extensions: keys are reverse-DNS domains or URIs, values objects. -/
  | extensions
  /-- `modified_fields`: values are `FieldModification`. -/
  | modMap
  deriving Repr, Inhabited

/-- The JSON Schema unions, decided by hand in `Check.lean`. -/
inductive Union where
  /-- One payload (`text`, `reasoning`, `data`, `source`, `action_id`) matching `type`;
  `typeRequired` in trajectories documents; `output` parts (`Action.output`) exclude `action`. -/
  | contentPart (typeRequired output : Bool)
  /-- One semantic variant matching `type` (or `mcp` alone, `mcp_tool`). -/
  | canonical
  /-- A `TrajectoryEvent`: one payload, `branch` only alone or with `step`. -/
  | event
  /-- An `EventRecord`: `session_id` and no `trajectory_id` on session events, else `trajectory_id`. -/
  | eventRecord
  /-- A `BlobReference` or `MediaSource`: `digest` or `uri`. -/
  | blob
  deriving Repr, Inhabited, BEq

structure ObjSpec where
  fields   : List (String × Ty)
  required : List String := []
  /-- `(a, b)`: when `a` is present, `b` must be (JSON Schema `dependentRequired`). -/
  depReq   : List (String × String) := []
  /-- The fewest fields it may have (JSON Schema `minProperties`). -/
  minProps : Nat := 0
  union    : Option Union := none
  deriving Repr, Inhabited

/-- Answers to the v2 open questions (`spec/v2.0/ambiguities.md`). The defaults are the oracle's. -/
structure Interp2 where
  rejectNull : Bool := true               -- AMB-101: explicit null on a typed optional field
  integralFloatIsInt : Bool := true       -- AMB-102: 1.0 where an integer is expected
  rejectIntStrings : Bool := true         -- AMB-103: "1200" where an integer is expected
  checkMediaPrefix : Bool := true         -- AMB-104: media type prefix must match the part type
  lenientNewerMinor : Bool := true        -- AMB-105: ATIF-v2.<n>, n > 0: unknown names are not errors
  rejectDuplicateEvents : Bool := false   -- AMB-106: a repeated event_id is an error (else a warning)
  stepScopedActionRefs : Bool := true     -- AMB-107: events: an action marker resolves in its own step
  rejectDuplicateEnvNames : Bool := true  -- AMB-108: environments[].name repeated in one array
  rejectOrphanSteps : Bool := true        -- AMB-110: a step whose trajectory has no record in the file
  deriving Repr, BEq, Inhabited

namespace Interp2

def toJson (i : Interp2) : List (String × Json) :=
  let b (x : Bool) (t f : String) := Json.str (if x then t else f)
  [("AMB-101", b i.rejectNull "reject" "absent"),
   ("AMB-102", b i.integralFloatIsInt "accept" "reject"),
   ("AMB-103", b i.rejectIntStrings "reject" "accept"),
   ("AMB-104", b i.checkMediaPrefix "reject" "ignore"),
   ("AMB-105", b i.lenientNewerMinor "lenient" "strict"),
   ("AMB-106", b i.rejectDuplicateEvents "reject" "warn"),
   ("AMB-107", b i.stepScopedActionRefs "step" "trajectory"),
   ("AMB-108", b i.rejectDuplicateEnvNames "reject" "accept"),
   ("AMB-109", .str "rdns-or-uri"),
   ("AMB-110", b i.rejectOrphanSteps "reject" "accept")]

/-- Apply one `AMB-1xx=value` setting; `none` when `key` is not a v2 question. -/
def set (i : Interp2) (key value : String) : Option (Except String Interp2) :=
  let bool (t f : String) (k : Bool → Interp2) : Except String Interp2 :=
    if value == t then pure (k true) else if value == f then pure (k false)
    else throw s!"{key}: expected {t} or {f}, got {value}"
  match key with
  | "AMB-101" => some (bool "reject" "absent" fun x => { i with rejectNull := x })
  | "AMB-102" => some (bool "accept" "reject" fun x => { i with integralFloatIsInt := x })
  | "AMB-103" => some (bool "reject" "accept" fun x => { i with rejectIntStrings := x })
  | "AMB-104" => some (bool "reject" "ignore" fun x => { i with checkMediaPrefix := x })
  | "AMB-105" => some (bool "lenient" "strict" fun x => { i with lenientNewerMinor := x })
  | "AMB-106" => some (bool "reject" "warn" fun x => { i with rejectDuplicateEvents := x })
  | "AMB-107" => some (bool "step" "trajectory" fun x => { i with stepScopedActionRefs := x })
  | "AMB-108" => some (bool "reject" "accept" fun x => { i with rejectDuplicateEnvNames := x })
  | "AMB-109" => some (if value == "rdns-or-uri" then pure i else throw s!"{key}: only rdns-or-uri is modelled")
  | "AMB-110" => some (bool "reject" "accept" fun x => { i with rejectOrphanSteps := x })
  | _ => none

/-- Every combination of the varied answers (2^9 = 512). -/
def all : List Interp2 :=
  let bs := [true, false]
  bs.flatMap fun a => bs.flatMap fun b => bs.flatMap fun c => bs.flatMap fun d =>
  bs.flatMap fun e => bs.flatMap fun f => bs.flatMap fun g => bs.flatMap fun h =>
  bs.map fun k =>
    { rejectNull := a, integralFloatIsInt := b, rejectIntStrings := c, checkMediaPrefix := d,
      lenientNewerMinor := e, rejectDuplicateEvents := f, stepScopedActionRefs := g,
      rejectDuplicateEnvNames := h, rejectOrphanSteps := k }

/-- The answers as `AMB-xxx` → value, for comparing with a case's `assumes`. -/
def answers (i : Interp2) : List (String × String) :=
  (toJson i).filterMap fun (k, v) => match v with | .str s => some (k, s) | _ => none

/-- Does this interpretation satisfy a case's `assumes` (on the v2 questions; others are ignored)? -/
def compatible (assumes : List (String × String)) (i : Interp2) : Bool :=
  let a := answers i
  assumes.all fun (k, v) => match a.lookup k with
    | some x => (v.splitOn "|").contains x
    | none => true

end Interp2

end Atif.V2
