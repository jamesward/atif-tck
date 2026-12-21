import Std.Data.HashMap
import Std.Data.HashSet
import Atif.Json
import Atif.Checker
import Atif.V2.Types
import Atif.V2.Schema
import Atif.V2.Rfc3339

/-!
# ATIF v2.0 checker

Validates an ATIF v2.0 NDJSON document (`events` or `trajectories`) against the rules in
`spec/v2.0/rules.json`. Rule IDs are the kebab-case slugs of the upstream conformance registry
(`harbor-framework/atif` `conformance/rules.json`), so implementations that report those slugs
need no mapping; the conditions are taken from `SPEC.md` and the normative schemas, and the TCK
adds rules where the spec states a MUST that the registry has no slug for.

Each fault is reported under one rule. Where two could apply, the precedence is:
- a JSON value of the wrong type is `schema-violation`, whatever the field (`unknown-enum-value`
  is for strings outside a closed vocabulary, `invalid-sha256-urn` for strings that are not a
  digest);
- an integer outside its int32/int64 wire range is `integer-out-of-range`, before `minimum`;
- inside a `ContentPart`, a missing `type` and an `action` part in `Action.output` are
  `invalid-content-part`; inside a `CanonicalAction` (and its variants), a missing `type` or
  required variant field is `invalid-canonical-action`;
- token dependencies (`cache_read_tokens` without `input_tokens`) are `non-inclusive-tokens`;
- `branch` with a `session`, `trajectory` or `action` payload is `invalid-branch`.

Pointers start with the 1-based line number: `/3/step/content/0`.
-/
namespace Atif.V2
open Atif

structure Ctx where
  interp : Interp2
  /-- The document declares `ATIF-v2.<n>` with `n > 0`. -/
  newer : Bool := false
  /-- Under AMB-105 = lenient, names this checker does not know are not errors. -/
  lenient : Bool := false

def lookupObj (name : String) : Option ObjSpec := objects.lookup name

/-- A field's value, with `null` read as absent under AMB-101 = absent. -/
def present (c : Ctx) (o : Obj) (k : String) : Option Json :=
  match o.get? k with
  | some .null => if c.interp.rejectNull then some .null else none
  | x => x

def isPresent (c : Ctx) (o : Obj) (k : String) : Bool := (present c o k).isSome

def strOf? : Json → Option String | .str s => some s | _ => none

-- ---- Numbers ----

def pow10 (e : Nat) : Int := (10 ^ e : Nat)

/-- The integer a JSON value stands for, if it is one (AMB-102, AMB-103); `none` otherwise. -/
def intValue? (c : Ctx) : Json → Option Int
  | .num n =>
    if n.exponent == 0 then some n.mantissa
    else if c.interp.integralFloatIsInt && n.mantissa % pow10 n.exponent == 0 then
      some (n.mantissa / pow10 n.exponent)
    else none
  | .str s =>
    if c.interp.rejectIntStrings then none
    else
      let body := if s.startsWith "-" then s.drop 1 else s
      if body.isEmpty || !body.all Char.isDigit then none
      else (String.toInt? s)
  | _ => none

def int32Min : Int := -(2 ^ 31 : Nat)
def int32Max : Int := (2 ^ 31 - 1 : Nat)
def int64Min : Int := -(2 ^ 63 : Nat)
def int64Max : Int := (2 ^ 63 - 1 : Nat)

/-- `n ≥ m` for a JSON number `n` and an integer `m`. -/
def numGe (n : JsonNumber) (m : Int) : Bool := n.mantissa ≥ m * pow10 n.exponent

-- ---- Strings ----

def isHexLower (c : Char) : Bool := c.isDigit || ('a' ≤ c && c ≤ 'f')

def isSha256Urn (s : String) : Bool :=
  let hex := s.toList.drop 11
  s.startsWith "urn:sha256:" && hex.length == 64 && hex.all isHexLower

/-- AMB-109 = rdns-or-uri: a reverse-DNS domain (two or more dot-separated labels of letters,
digits, `-` and `_`, the first starting with a letter) or an RFC 3986 URI (a scheme, `:`, and at
least one URI character). -/
def isNamespace (s : String) : Bool :=
  let labels := s.splitOn "."
  let label (l : String) := !l.isEmpty && l.all (fun c => c.isAlphanum || c == '-' || c == '_')
  let rdns := labels.length ≥ 2 && labels.all label &&
    s.toList.head?.any Char.isAlpha
  let uriChar (c : Char) := c.isAlphanum || "-._~:/?#[]@!$&'()*+,;=%".contains c
  let uri := match s.splitOn ":" with
    | scheme :: rest =>
      !scheme.isEmpty && scheme.toList.head?.any Char.isAlpha &&
      scheme.all (fun c => c.isAlphanum || c == '+' || c == '-' || c == '.') &&
      let tail := ":".intercalate rest
      !rest.isEmpty && !tail.isEmpty && tail.all uriChar
    | [] => false
  rdns || uri

-- ---- Timestamps, for the chronology warnings ----

private def daysFromCivil (y m d : Int) : Int :=
  let y := if m ≤ 2 then y - 1 else y
  let era := (if y ≥ 0 then y else y - 399) / 400
  let yoe := y - era * 400
  let mp := (m + 9) % 12
  let doy := (153 * mp + 2) / 5 + d - 1
  let doe := yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468

/-- An RFC 3339 timestamp as (UTC seconds, nanoseconds), for ordering. -/
def instant? (s : String) : Option (Int × Nat) := do
  if !Rfc3339.valid s then none
  let cs := s.toList
  let n (a b : Nat) : Int := (String.ofList ((cs.drop a).take b)).toNat!
  let secs := daysFromCivil (n 0 4) (n 5 2) (n 8 2) * 86400 + n 11 2 * 3600 + n 14 2 * 60 + n 17 2
  let rest := cs.drop 19
  let (frac, off) := match rest with
    | '.' :: cs => (cs.takeWhile Char.isDigit, cs.dropWhile Char.isDigit)
    | cs => ([], cs)
  let nanos := (String.ofList ((frac ++ List.replicate 9 '0').take 9)).toNat!
  let offSecs : Int := match off with
    | s :: h1 :: h2 :: _ :: m1 :: m2 :: _ =>
      let v : Int := (String.ofList [h1, h2]).toNat! * 3600 + (String.ofList [m1, m2]).toNat! * 60
      if s == '-' then -v else v
    | _ => 0
  pure (secs - offSecs, nanos)

def before (a b : String) : Bool :=
  match instant? a, instant? b with
  | some x, some y => x.1 < y.1 || (x.1 == y.1 && x.2 < y.2)
  | _, _ => false

-- ---- The schema walk ----

def payloadKeys : List String := ["text", "reasoning", "data", "source", "action_id"]

def partTypeFor (payload : String) : List String :=
  match payload with
  | "text" => ["text"] | "reasoning" => ["reasoning"] | "data" => ["data"]
  | "source" => ["image", "audio", "video", "document"] | "action_id" => ["action"]
  | _ => []

/-- AMB-104: does `media_type` fit the part `type`? Media parts are `image/*`, `audio/*`,
`video/*`, and `document` for anything else. -/
def mediaFits (ty mediaType : String) : Bool :=
  let m := mediaType.toLower
  match ty with
  | "image" => m.startsWith "image/"
  | "audio" => m.startsWith "audio/"
  | "video" => m.startsWith "video/"
  | "document" => !(m.startsWith "image/" || m.startsWith "audio/" || m.startsWith "video/")
  | _ => true

def eventPayloads : List String := ["session", "trajectory", "step", "action"]

/-- Keys of `o` that a union decides, so the generic walk leaves them alone. -/
def unionOwned (c : Ctx) (u : Option Union) (o : Obj) : List String :=
  match u with
  | some (.contentPart _ true) =>
    if isPresent c o "action_id" || (present c o "type").bind strOf? == some "action" then ["action_id", "type"] else []
  | _ => []

/-- Required fields that a union reports under its own rule. -/
def unionRequired (u : Option Union) : List String :=
  match u with
  | some (.contentPart _ _) => ["type"]
  | some .canonical => ["type"]
  | _ => []

/-- The canonical action variants (and the action itself). `CanonicalMcpProvenance` is a leaf value
struct, which SPEC.md (Extensions) lists apart from the `Canonical*` variants: a missing field
there is a plain schema violation. -/
def isCanonicalStruct (name : String) : Bool :=
  name.startsWith "Canonical" && name != "CanonicalMcpProvenance"

mutual

partial def walkTy (c : Ctx) (t : Ty) (ptr : String) (j : Json) : M Unit := do
  match t, j with
  | _, .null => fail "schema-violation" ptr "null where a value is required"
  | .str n, .str s => if s.length < n then fail "schema-violation" ptr s!"string shorter than {n}"
  | .str _, _ => fail "schema-violation" ptr "expected a string"
  | .int lo hi wide, j =>
    match intValue? c j with
    | none => fail "schema-violation" ptr "expected an integer"
    | some v =>
      let (mn, mx) := if wide then (int64Min, int64Max) else (int32Min, int32Max)
      if v < mn || v > mx then
        fail "integer-out-of-range" ptr s!"{v} is outside the {if wide then "int64" else "int32"} wire range"
      else if lo.any (v < ·) || hi.any (v > ·) then
        fail "schema-violation" ptr s!"{v} is out of bounds"
  | .num lo, .num n => if lo.any (!numGe n ·) then fail "schema-violation" ptr "number below its minimum"
  | .num _, _ => fail "schema-violation" ptr "expected a number"
  | .bool, .bool _ => pure ()
  | .bool, _ => fail "schema-violation" ptr "expected a boolean"
  | .arr item n, .arr xs =>
    if xs.size < n then fail "schema-violation" ptr s!"an array of fewer than {n} items"
    for h : i in [0:xs.size] do walkTy c item s!"{ptr}/{i}" xs[i]
  | .arr _ _, _ => fail "schema-violation" ptr "expected an array"
  | .ref name, j => walkObj c name ptr j
  | .enum vs, .str s =>
    if !vs.contains s && !c.lenient then
      fail "unknown-enum-value" ptr s!"'{s}' is not one of {vs}"
  | .enum _, _ => fail "schema-violation" ptr "expected a string"
  | .const v, .str s => if s != v then fail "schema-violation" ptr s!"expected '{v}'"
  | .const _, _ => fail "schema-violation" ptr "expected a string"
  | .timestamp, .str s => if !Rfc3339.valid s then fail "schema-violation" ptr s!"'{s}' is not an RFC 3339 timestamp"
  | .timestamp, _ => fail "schema-violation" ptr "expected a timestamp string"
  | .sha256, .str s => if !isSha256Urn s then fail "invalid-sha256-urn" ptr s!"'{s}' is not urn:sha256:<64 lowercase hex>"
  | .sha256, _ => fail "schema-violation" ptr "expected a digest string"
  | .jsonObj, .obj _ => pure ()
  | .jsonObj, _ => fail "schema-violation" ptr "expected an object"
  | .extensions, .obj m =>
    for (k, v) in m.toList do
      if !isNamespace k then fail "schema-violation" s!"{ptr}/{k}" s!"'{k}' is not a reverse-DNS or URI namespace"
      match v with
      | .obj _ => pure ()
      | _ => fail "schema-violation" s!"{ptr}/{k}" "an extension payload must be an object"
  | .extensions, _ => fail "schema-violation" ptr "expected an object"
  | .modMap, .obj m =>
    for (k, v) in m.toList do walkObj c "FieldModification" s!"{ptr}/{k}" v
  | .modMap, _ => fail "schema-violation" ptr "expected an object"

partial def walkObj (c : Ctx) (name : String) (ptr : String) (j : Json) : M Unit := do
  let some spec := lookupObj name | fail "schema-violation" ptr s!"internal: no schema for {name}"
  let .obj o := j | fail "schema-violation" ptr s!"expected an object ({name})"
  let owned := unionOwned c spec.union o
  -- Unknown fields.
  for k in o.keys do
    if !owned.contains k && (spec.fields.lookup k).isNone && !c.lenient then
      fail "unknown-field" s!"{ptr}/{k}" s!"'{k}' is not a field of {name}"
  -- Required fields.
  for r in spec.required do
    if !(unionRequired spec.union).contains r && !isPresent c o r then
      let rule :=
        if isCanonicalStruct name then "invalid-canonical-action"
        else if (r == "trajectory_id" && (name == "TrajectoryRecord" || name == "StepRecord")) || (r == "session_id" && name == "SessionRecord") then "invalid-envelope-id"
        else "schema-violation"
      fail rule s!"{ptr}/{r}" s!"{name} requires '{r}'"
  -- Field values.
  for (k, t) in spec.fields do
    if owned.contains k then continue
    match present c o k with
    | none => pure ()
    | some v => walkTy c t s!"{ptr}/{k}" v
  -- The fewest fields (FieldModification: at least one of its keys).
  if (o.keys.filter (isPresent c o ·)).length < spec.minProps then
    fail "schema-violation" ptr s!"{name} needs at least {spec.minProps} field(s)"
  -- Dependent requirements (all of them are token totals).
  for (a, b) in spec.depReq do
    if isPresent c o a && !isPresent c o b then
      fail "non-inclusive-tokens" s!"{ptr}/{a}" s!"'{a}' requires '{b}'"
  checkUnion c spec.union name ptr o
  checkObjRules c name ptr o

partial def checkUnion (c : Ctx) (u : Option Union) (name ptr : String) (o : Obj) : M Unit := do
  match u with
  | none => pure ()
  | some (.contentPart typeRequired output) =>
    let ty := (present c o "type").bind strOf?
    let payloads := payloadKeys.filter (isPresent c o)
    if output && (payloads.contains "action_id" || ty == some "action") then
      fail "invalid-content-part" ptr "action parts are not allowed in Action.output"
    else if payloads.isEmpty && c.lenient &&
        o.keys.any (fun k => !(lookupObj name).any (fun s => (s.fields.lookup k).isSome)) then
      pure ()  -- a payload from a newer minor version (AMB-105)
    else if payloads.length != 1 then
      fail "invalid-content-part" ptr s!"a content part needs exactly one payload, found {payloads}"
    else
      let p := payloads.head!
      match ty with
      | none => if typeRequired then fail "invalid-content-part" s!"{ptr}/type" "content parts in trajectories documents need 'type'"
      | some t =>
        let known := ["text", "reasoning", "data", "image", "audio", "video", "document", "action"]
        if known.contains t then
          if !(partTypeFor p).contains t then
            fail "invalid-content-part" s!"{ptr}/type" s!"type '{t}' does not match payload '{p}'"
          else if p == "source" && c.interp.checkMediaPrefix then
            match present c o "source" with
            | some (.obj s) =>
              match (s.get? "media_type").bind strOf? with
              | some mt => if !mediaFits t mt then
                  fail "invalid-content-part" s!"{ptr}/source/media_type" s!"media type '{mt}' does not fit type '{t}'"
              | none => pure ()
            | _ => pure ()
  | some .canonical =>
    let variants := canonicalTypes.filter (· != "mcp_tool")
    let here := variants.filter (isPresent c o)
    let ty := (present c o "type").bind strOf?
    if here.length > 1 then
      fail "invalid-canonical-action" ptr s!"more than one canonical variant: {here}"
    else
      let eff := match here with
        | v :: _ => some v
        | [] => if isPresent c o "mcp" then some "mcp_tool" else none
      match eff with
      | none =>
        let unknown := o.keys.any (fun k => !(lookupObj name).any (fun s => (s.fields.lookup k).isSome))
        if !(c.lenient && unknown) then fail "invalid-canonical-action" ptr "no canonical variant"
      | some v =>
        match ty with
        | none => if name == "CanonicalActionStrict" then fail "invalid-canonical-action" s!"{ptr}/type" "consolidated canonical actions need 'type'"
        | some t => if canonicalTypes.contains t && t != v then
            fail "invalid-canonical-action" s!"{ptr}/type" s!"type '{t}' does not match variant '{v}'"
  | some .event =>
    let ps := eventPayloads.filter (isPresent c o)
    let branch := isPresent c o "branch"
    if ps.length > 1 then fail "schema-violation" ptr s!"an event carries one payload, found {ps}"
    else if ps.isEmpty && !branch then
      let unknown := o.keys.any (fun k => !(lookupObj "TrajectoryEvent").any (fun s => (s.fields.lookup k).isSome))
      if !(c.lenient && unknown) then fail "schema-violation" ptr "an event needs a payload or a branch"
    else if branch && ps.any (· != "step") then
      fail "invalid-branch" s!"{ptr}/branch" s!"branch cannot be paired with {ps.head!}"
  | some .eventRecord =>
    let session := match o.get? "event" with
      | some (.obj e) => isPresent c e "session"
      | _ => false
    if session then
      if !isPresent c o "session_id" then fail "invalid-envelope-id" s!"{ptr}/session_id" "session events need session_id"
      if isPresent c o "trajectory_id" then fail "invalid-envelope-id" s!"{ptr}/trajectory_id" "session events carry no trajectory_id"
    else if !isPresent c o "trajectory_id" then
      fail "invalid-envelope-id" s!"{ptr}/trajectory_id" "events need trajectory_id"
  | some .blob =>
    if !isPresent c o "digest" && !isPresent c o "uri" then
      fail "schema-violation" ptr "a blob reference needs digest or uri"

/-- Rules on one object beyond its schema. -/
partial def checkObjRules (c : Ctx) (name ptr : String) (o : Obj) : M Unit := do
  -- Inclusive token accounting.
  let tokens (inp out cr cw rs : String) : M Unit := do
    let get (k : String) := (present c o k).bind (intValue? c)
    if let some i := get inp then
      let reads := (get cr).getD 0 + (get cw).getD 0
      if (isPresent c o cr || isPresent c o cw) && i < reads then
        fail "non-inclusive-tokens" s!"{ptr}/{inp}" s!"{inp} ({i}) < {cr} + {cw} ({reads})"
    if let some out' := get out then
      if let some r := get rs then
        if out' < r then fail "non-inclusive-tokens" s!"{ptr}/{out}" s!"{out} ({out'}) < {rs} ({r})"
  match name with
  | "StepMetrics" | "GranularTokenUsage" =>
    tokens "input_tokens" "output_tokens" "cache_read_tokens" "cache_write_tokens" "reasoning_tokens"
  | "FinalMetrics" =>
    tokens "total_input_tokens" "total_output_tokens" "total_cache_read_tokens" "total_cache_write_tokens" "total_reasoning_tokens"
  | "ExtensionPayload" =>
    if let some (.str ns) := present c o "namespace" then
      if !ns.isEmpty && !isNamespace ns then
        fail "schema-violation" s!"{ptr}/namespace" s!"'{ns}' is not a reverse-DNS or URI namespace"
  | "Trajectory" =>
    if !isPresent c o "parent_trajectory_id" then
      if let some d := (present c o "trajectory_depth").bind (intValue? c) then
        if d != 0 then fail "schema-violation" s!"{ptr}/trajectory_depth" "a root trajectory has depth 0"
      if let some (.arr a) := present c o "ancestor_trajectory_ids" then
        if !a.isEmpty then fail "schema-violation" s!"{ptr}/ancestor_trajectory_ids" "a root trajectory has no ancestors"
  | "Step" =>
    -- Action markers resolve in the same step (trajectories documents).
    let ids : List String := match present c o "actions" with
      | some (.arr as) => as.toList.filterMap fun a => match a with
        | .obj m => (m.get? "action_id").bind strOf?
        | _ => none
      | _ => []
    if let some (.arr parts) := present c o "content" then
      for h : i in [0:parts.size] do
        if let .obj p := parts[i] then
          let other := payloadKeys.any (fun k => k != "action_id" && isPresent c p k)
          if let (some (.str a), false) := (present c p "action_id", other) then
            if !ids.contains a then
              fail "unresolved-action-ref" s!"{ptr}/content/{i}/action_id" s!"no action '{a}' in this step"
  | _ => pure ()
  -- Environments: names are required when there is more than one, and are keys.
  if let some (.arr envs) := present c o "environments" then
    if envs.size > 1 then
      let mut seen : List String := []
      for h : i in [0:envs.size] do
        if let .obj e := envs[i] then
          match present c e "name" with
          | none => fail "invalid-environment-name" s!"{ptr}/environments/{i}" "environments need names when there are several"
          | some (.str n) =>
            if c.interp.rejectDuplicateEnvNames && seen.contains n then
              fail "invalid-environment-name" s!"{ptr}/environments/{i}/name" s!"environment name '{n}' is repeated"
            seen := n :: seen
          | some _ => pure ()
  -- Action ids repeated within one actions[] array.
  if let some (.arr as) := present c o "actions" then
    if name == "Step" || name == "StepEvent" then
      let mut seen : List String := []
      for h : i in [0:as.size] do
        if let .obj a := as[i] then
          if let some (.str id) := a.get? "action_id" then
            if seen.contains id then fail "duplicate-action-id" s!"{ptr}/actions/{i}/action_id" s!"action_id '{id}' repeated"
            seen := id :: seen
  -- Chronology (a warning).
  if ["Session", "Trajectory", "Step", "Action"].contains name then
    if let (some (.str s), some (.str e)) := (o.get? "start_time", o.get? "end_time") then
      if before e s then warn "chronology-inversion" ptr "start_time is after end_time"

end

-- ---- Records ----

structure Rec where
  line : Nat
  kind : String
  obj  : Obj

def ptrOf (line : Nat) : String := s!"/{line}"

def schemaVersionOk (s : String) : Option Nat :=
  if !s.startsWith "ATIF-v2." then none
  else
    let minor := String.ofList (s.toList.drop 8)
    if minor.isEmpty || !minor.all Char.isDigit || (minor.length > 1 && minor.startsWith "0") then none
    else minor.toNat?

def recordSchema (kind : String) : String :=
  match kind with
  | "event" => "EventRecord" | "session" => "SessionRecord" | "trajectory" => "TrajectoryRecord"
  | "step" => "StepRecord" | _ => "ExtensionRecord"

def knownKinds : List String := ["meta", "event", "session", "trajectory", "step", "extension"]

-- ---- Trajectories documents: ordering, identity, lineage ----

structure TrajInfo where
  line : Nat
  sessionId : Option String
  parent : Option String
  excluded : Bool
  firstStepId : Option Int
  stepCount : Option Int
  parentStepId : Option Int
  deriving Inhabited

def objOf? : Json → Option Obj | .obj o => some o | _ => none

def checkTrajectories (c : Ctx) (recs : List Rec) : M Unit := do
  let intOf (o : Obj) (k : String) := (present c o k).bind (intValue? c)
  let strField (o : Obj) (k : String) := (present c o k).bind strOf?
  -- Every trajectory record's line, to tell a step before its trajectory from an orphan.
  let trajLines : Std.HashMap String Nat := recs.foldl (init := {}) fun m r =>
    if r.kind == "trajectory" then
      match strField r.obj "trajectory_id" with
      | some t => if m.contains t then m else m.insert t r.line
      | none => m
    else m
  let mut sessions : Std.HashSet String := {}
  let mut sessionsWithTraj : Std.HashSet String := {}
  let mut trajs : Std.HashMap String TrajInfo := {}
  let mut order : Array String := #[]
  -- Per trajectory: (line, step_id) of its step records, and its action ids.
  let mut steps : Std.HashMap String (Array (Nat × Option Int)) := {}
  let mut actions : Std.HashMap String (Std.HashSet String) := {}
  let mut lastStart : Std.HashMap String String := {}
  for r in recs do
    let p := ptrOf r.line
    match r.kind with
    | "session" =>
      if let some s := strField r.obj "session_id" then
        if sessions.contains s then fail "duplicate-record-id" s!"{p}/session_id" s!"session '{s}' is repeated"
        else if sessionsWithTraj.contains s then
          fail "session-after-trajectory" p s!"session '{s}' comes after one of its trajectories"
        sessions := sessions.insert s
    | "trajectory" =>
      let some t := strField r.obj "trajectory_id" | continue
      if trajs.contains t then
        fail "duplicate-record-id" s!"{p}/trajectory_id" s!"trajectory '{t}' is repeated"
        continue
      let body := ((r.obj.get? "trajectory").bind objOf?).getD {}
      let sid := strField r.obj "session_id"
      if let some s := sid then sessionsWithTraj := sessionsWithTraj.insert s
      let parent := strField body "parent_trajectory_id"
      let excluded := (present c body "parent_steps_excluded") == some (.bool true)
      if excluded then
        match parent with
        | some par => if !trajs.contains par then
            fail "missing-delta-parent" s!"{p}/trajectory/parent_steps_excluded" s!"Delta Mode needs parent '{par}' earlier in the file"
        | none => fail "missing-delta-parent" s!"{p}/trajectory/parent_steps_excluded" "Delta Mode needs a parent_trajectory_id"
      trajs := trajs.insert t {
        line := r.line, sessionId := sid, parent, excluded,
        firstStepId := intOf body "first_step_id", stepCount := intOf body "step_count",
        parentStepId := intOf body "parent_step_id" }
      order := order.push t
    | "step" =>
      let some t := strField r.obj "trajectory_id" | continue
      let step := ((r.obj.get? "step").bind objOf?).getD {}
      match trajLines.get? t with
      | none =>
        if c.interp.rejectOrphanSteps then
          fail "step-before-trajectory" p s!"no trajectory record for '{t}'"
      | some tl =>
        if tl > r.line then fail "step-before-trajectory" p s!"step of '{t}' comes before its trajectory record"
      steps := steps.insert t ((steps.getD t #[]).push (r.line, intOf step "step_id"))
      -- The envelope session_id matches the trajectory's.
      if let some s := strField r.obj "session_id" then
        let tsid := (recs.find? (fun x => x.kind == "trajectory" && strField x.obj "trajectory_id" == some t)).bind
          (fun x => strField x.obj "session_id")
        if trajLines.contains t && tsid != some s then
          fail "invalid-envelope-id" s!"{p}/session_id" s!"session_id '{s}' does not match trajectory '{t}'"
      -- action_id is unique within the trajectory.
      let mut seen := actions.getD t {}
      if let some (.arr as) := present c step "actions" then
        let mut inStep : List String := []
        for h : i in [0:as.size] do
          if let .obj a := as[i] then
            if let some id := (a.get? "action_id").bind strOf? then
              if seen.contains id && !inStep.contains id then
                fail "duplicate-action-id" s!"{p}/step/actions/{i}/action_id" s!"action_id '{id}' is declared by an earlier step"
              inStep := id :: inStep
              seen := seen.insert id
      actions := actions.insert t seen
      -- Step start times do not go backwards (a warning).
      if let some (.str st) := step.get? "start_time" then
        if let some prev := lastStart.get? t then
          if before st prev then warn "chronology-inversion" s!"{p}/step/start_time" "step start_time goes backwards"
        lastStart := lastStart.insert t st
    | _ => pure ()
  -- Contiguous ascending steps, from first_step_id; step_count.
  for t in order do
    let info := trajs.getD t default
    let ss := steps.getD t #[]
    -- An absent (derived) first_step_id: a Delta child starts at its first step, others at 1.
    let firstSerialized := (ss.filterMap (·.2))[0]?
    let mut expected := info.firstStepId.getD (if info.excluded then firstSerialized.getD 1 else 1)
    for (line, sid) in ss do
      if let some s := sid then
        if s != expected then
          fail "non-contiguous-step-id" s!"/{line}/step/step_id" s!"expected step_id {expected}, found {s}"
        expected := s + 1
    if let some sc := info.stepCount then
      if sc != ss.size then
        fail "step-count-mismatch" s!"/{info.line}/trajectory/step_count" s!"step_count {sc}, but {ss.size} step records"
      else if sc == 0 && info.firstStepId.isSome then
        fail "step-count-mismatch" s!"/{info.line}/trajectory/first_step_id" "first_step_id is omitted when step_count is 0"
  -- Delta Mode: the parent chain supplies the omitted prefix: the steps before the child's first
  -- step (with no steps, before first_step_id, or else up to parent_step_id).
  let lastStep (t : String) : Int :=
    match ((steps.getD t #[]).filterMap (fun (x : Nat × Option Int) => x.2)).back? with
    | some s => s
    | none => if (trajs.getD t default).excluded then (trajs.getD t default).parentStepId.getD 0 else 0
  for t in order do
    let info := trajs.getD t default
    if info.excluded then
      if let some par := info.parent then
        -- Only a parent earlier in the file supplies steps (else missing-delta-parent takes it).
        if (trajs.get? par).any (·.line < info.line) then
          let prefixEnd := match ((steps.getD t #[]).filterMap (·.2))[0]?, info.firstStepId with
            | some s, _ => s - 1
            | none, some f => f - 1
            | none, none => info.parentStepId.getD 0
          if lastStep par < prefixEnd then
            fail "non-contiguous-step-id" s!"/{info.line}/trajectory/first_step_id"
              s!"steps 1 .. {prefixEnd} are omitted, but parent '{par}' supplies steps only to {lastStep par}"
  -- Lineage is acyclic.
  let mut reported : Std.HashSet String := {}
  for t in order do
    let mut cur := t
    let mut path : List String := [t]
    let mut cyc := false
    for _ in [0:order.size + 1] do
      match (trajs.getD cur default).parent with
      | some par =>
        if !trajs.contains par then break
        if par == t then cyc := true; break
        if path.contains par then break
        path := par :: path
        cur := par
      | none => break
    if cyc && !path.any reported.contains then
      fail "lineage-cycle" s!"/{(trajs.getD t default).line}/trajectory/parent_trajectory_id" s!"'{t}' is its own ancestor"
      reported := path.foldl (·.insert ·) reported

-- ---- meta.manifest ----

/-- Every field the manifest populates agrees with the body (objects compared field by field). -/
partial def agrees : Json → Json → Bool
  | .obj m, .obj b => m.toList.all fun (k, v) => (b.get? k).any (agrees v)
  | .arr m, .arr b => m.size == b.size && (m.zip b).all fun (x, y) => agrees x y
  | .num m, .num b => m.mantissa * pow10 b.exponent == b.mantissa * pow10 m.exponent
  | m, b => m == b

def catalogKeys : List String := ["system_instructions", "tools", "skills", "mcp_servers", "subagents"]

def checkManifest (c : Ctx) (manifest : Obj) (recs : List Rec) : M Unit := do
  let p := "/1/meta/manifest"
  let body (kind idKey id : String) : Option Obj :=
    (recs.find? fun r => r.kind == kind && (r.obj.get? idKey).bind strOf? == some id).map (·.obj)
  if let some (.arr ts) := present c manifest "trajectories" then
    for h : i in [0:ts.size] do
      let .obj e := ts[i] | continue
      let some id := (e.get? "trajectory_id").bind strOf? | continue
      match body "trajectory" "trajectory_id" id with
      | none => fail "manifest-mismatch" s!"{p}/trajectories/{i}" s!"no trajectory record '{id}'"
      | some b =>
        if let some s := e.get? "session_id" then
          if b.get? "session_id" != some s then
            fail "manifest-mismatch" s!"{p}/trajectories/{i}/session_id" "session_id disagrees with the body"
        let mt := ((e.get? "trajectory").bind objOf?).getD {}
        let bt := ((b.get? "trajectory").bind objOf?).getD {}
        for (k, v) in mt.toList do
          if !(bt.get? k).any (agrees v) then
            fail "manifest-mismatch" s!"{p}/trajectories/{i}/trajectory/{k}" s!"'{k}' disagrees with the body"
        if let some (.obj ag) := mt.get? "agent" then
          for k in catalogKeys do
            if ag.contains k then
              fail "manifest-inline-catalog" s!"{p}/trajectories/{i}/trajectory/agent/{k}" s!"the manifest must not inline '{k}'"
  if let some (.arr ss) := present c manifest "sessions" then
    for h : i in [0:ss.size] do
      let .obj e := ss[i] | continue
      let some id := (e.get? "session_id").bind strOf? | continue
      match body "session" "session_id" id with
      | none => fail "manifest-mismatch" s!"{p}/sessions/{i}" s!"no session record '{id}'"
      | some b =>
        let ms := ((e.get? "session").bind objOf?).getD {}
        let bs := ((b.get? "session").bind objOf?).getD {}
        for (k, v) in ms.toList do
          if !(bs.get? k).any (agrees v) then
            fail "manifest-mismatch" s!"{p}/sessions/{i}/session/{k}" s!"'{k}' disagrees with the body"

-- ---- Events documents: event ids, seq, branches, and the turn model ----

/-- One `step` or `action` event (or a standalone `branch`) of a trajectory. -/
structure Ev where
  id : String
  line : Nat
  /-- `step`, `action` or `branch` (standalone). -/
  kind : String
  ev : Obj
  deriving Inhabited

def Ev.payload (e : Ev) : Obj := ((e.ev.get? e.kind).bind objOf?).getD {}
def Ev.responseId (e : Ev) : Option String := (e.ev.get? "response_id").bind strOf?
def Ev.branch (e : Ev) : Option Obj := (e.ev.get? "branch").bind objOf?

def Ev.declared (e : Ev) : List String :=
  match e.payload.get? "actions" with
  | some (.arr as) => as.toList.filterMap fun a => (objOf? a).bind fun m => (m.get? "action_id").bind strOf?
  | _ => []

def Ev.refs (e : Ev) : List (String × String) :=
  match e.payload.get? "content" with
  | some (.arr ps) => (ps.toList.zipIdx).filterMap fun (p, i) =>
      (objOf? p).bind fun m =>
        if payloadKeys.any (fun k => k != "action_id" && m.contains k) then none
        else ((m.get? "action_id").bind strOf?).map (·, s!"/{e.line}/event/step/content/{i}/action_id")
  | _ => []

/-- Phase 1 (SPEC.md, Stream Consolidation): link each step/action event to its predecessor,
following branch jumps, and return every root-to-leaf chain (the trunk and each displaced tip). -/
def phase1 (evs : List Ev) : M (List (List Ev)) := do
  let mut prev : Std.HashMap String (Option String) := {}
  let mut byId : Std.HashMap String Ev := {}
  let mut alias : Std.HashMap String (Option String) := {}
  let mut head : Option String := none
  let mut tips : Array String := #[]
  let mut decl : Std.HashMap String String := {}
  let chain (prev : Std.HashMap String (Option String)) (leaf : Option String) : List String := Id.run do
    let mut out := []
    let mut cur := leaf
    for _ in [0:prev.size + 1] do
      match cur with
      | some x => out := x :: out; cur := (prev.getD x none)
      | none => break
    return out
  for e in evs do
    let mut jumped := false
    -- Branch jumps (standalone, or with a step).
    if let some b := e.branch then
      if e.kind == "branch" || e.kind == "step" then
        let target? : Option (Option String) := match (b.get? "after_event_id").bind strOf? with
          | none => some none
          | some a =>
            if prev.contains a then some (some a)
            else if let some t := alias.get? a then some t
            else none
        match target? with
        | none =>
          fail "invalid-branch" s!"/{e.line}/event/branch/after_event_id" "after_event_id is not an earlier step, action or branch event of this trajectory"
        | some target =>
          if head.isSome && head != target then tips := tips.push head.get!
          head := target
          jumped := true
    match e.kind with
    | "branch" =>
      alias := alias.insert e.id head
    | "step" =>
      prev := prev.insert e.id head
      byId := byId.insert e.id e
      head := some e.id
      for a in e.declared do
        if !decl.contains a then decl := decl.insert a e.id
    | _ => -- action
      let a := (e.payload.get? "action_id").bind strOf? |>.getD ""
      let onHead := (chain prev head).contains
      match decl.get? a with
      | some d =>
        if !onHead d then
          match (tips.toList.zipIdx).find? (fun (t, _) => (chain prev (some t)).contains d) with
          | some (t, i) =>
            prev := prev.insert e.id (some t)
            byId := byId.insert e.id e
            tips := tips.set! i e.id
            continue
          | none => pure ()
        prev := prev.insert e.id head
        byId := byId.insert e.id e
        head := some e.id
      | none =>
        prev := prev.insert e.id head
        byId := byId.insert e.id e
        head := some e.id
        decl := decl.insert a e.id
    let _ := jumped
  let leaves := (head.toList ++ tips.toList)
  return leaves.map fun l => (chain prev (some l)).filterMap byId.get?

/-- A logical step during Phase 2. -/
structure Turn where
  source : String
  /-- The `compaction` of the system step that opened this step. -/
  compaction : Option Obj := none
  responseId : Option String := none
  stopped : Bool := false
  declared : List String := []
  refs : List (String × String) := []
  deriving Inhabited

inductive TState | idle | generating | observed deriving BEq

def isR9 (e : Ev) : Bool :=
  let ks := e.payload.keys.filter (· != "source")
  !ks.isEmpty && ks.all (fun k => k == "metrics" || k == "stop_reason")

/-- Phase 2 over one chain: which events fold into which step. Reports action ids declared by
two steps, and action markers that do not resolve in their step (AMB-107). -/
def phase2 (c : Ctx) (chain : List Ev) : M Unit := do
  let mut turns : Array Turn := #[]
  let mut current : Option Nat := none
  let mut state := TState.idle
  let mut owner : Std.HashMap String Nat := {}
  let mut byResp : Std.HashMap String Nat := {}
  let mut lastAgent : Option Nat := none
  for e in chain do
    let resp := e.responseId
    let isAction := e.kind == "action"
    let aid := if isAction then (e.payload.get? "action_id").bind strOf? |>.getD "" else ""
    -- R2: an update to a declared action.
    if isAction && owner.contains aid then
      if owner.get? aid == current then state := .observed
      continue
    let source := if isAction then "agent" else (e.payload.get? "source").bind strOf? |>.getD "agent"
    -- Which turn does the event fold into?
    let mut target : Nat := 0
    if source == "user" || source == "system" then
      -- R3: a system compaction boundary coalesces with an immediately following summary-only
      -- compaction event (no event or step range, and no conflicting boundary).
      let incoming := (e.payload.get? "compaction").bind objOf?
      let coalesce := match turns.back?, incoming with
        | some last, some ic =>
          match last.compaction with
          | some pc =>
            last.source == "system" && source == "system" && (pc.get? "summary").isNone && (ic.get? "summary").isSome &&
              ["event_id_start", "event_id_end", "step_id_start", "step_id_end"].all (fun k => (ic.get? k).isNone) &&
              !(match (ic.get? "boundary").bind strOf?, (pc.get? "boundary").bind strOf? with
                | some a, some b => a != b
                | _, _ => false)
          | none => false
        | _, _ => false
      if coalesce then target := turns.size - 1
      else
        turns := turns.push { source, compaction := incoming }
        target := turns.size - 1
      current := none
      state := .idle
    else if let some k := resp.bind byResp.get? then
      target := k  -- R5
    else if !isAction && isR9 e then
      -- R9: late metrics or stop_reason for the current or latest agent step.
      if let some k := current <|> lastAgent then
        if e.payload.contains "stop_reason" then
          turns := turns.modify k fun t => { t with stopped := true }
        -- Events sharing a response_id consolidate into the same step (Streaming rule 7).
        if let some r := resp then
          if !byResp.contains r then byResp := byResp.insert r k
      continue
    else
      let coalesce := match state, current with
        | .generating, some k =>
          let t := turns[k]!
          (resp.isSome && resp == t.responseId) || (resp.isNone && !t.stopped)
        | _, _ => false
      if coalesce then target := current.get!  -- R7
      else
        turns := turns.push { source := "agent" }  -- R6 / R8 / R10
        target := turns.size - 1
        current := some target
        state := .generating
        lastAgent := some target
    -- Merge the event into the turn.
    if let some r := resp then
      if !byResp.contains r then
        byResp := byResp.insert r target
        turns := turns.modify target fun t => if t.responseId.isNone then { t with responseId := some r } else t
    if isAction then
      owner := owner.insert aid target
      turns := turns.modify target fun t => { t with declared := aid :: t.declared }
    else
      if e.payload.contains "stop_reason" then turns := turns.modify target fun t => { t with stopped := true }
      let declared := e.declared
      for h : i in [0:declared.length] do
        let a := declared[i]
        match owner.get? a with
        | some k =>
          if k != target then
            fail "duplicate-action-id" s!"/{e.line}/event/step/actions/{i}/action_id" s!"action_id '{a}' is declared by another step"
        | none => owner := owner.insert a target
        turns := turns.modify target fun t => { t with declared := a :: t.declared }
      turns := turns.modify target fun t => { t with refs := t.refs ++ e.refs }
  -- Action markers resolve in their own step (or anywhere in the trajectory, AMB-107).
  let all := turns.toList.flatMap (·.declared)
  for t in turns do
    for (a, p) in t.refs do
      let ok := if c.interp.stepScopedActionRefs then t.declared.contains a else all.contains a
      if !ok then fail "unresolved-action-ref" p s!"no action '{a}' in {if c.interp.stepScopedActionRefs then "this step" else "this trajectory"}"

def checkEvents (c : Ctx) (recs : List Rec) : M Unit := do
  let mut seen : Std.HashSet (String × String) := {}
  let mut lastSeq : Option Int := none
  let mut byTraj : Std.HashMap String (Array Ev) := {}
  let mut trajOrder : Array String := #[]
  for r in recs do
    if r.kind != "event" then continue
    let some ev := (r.obj.get? "event").bind objOf? | continue
    let p := ptrOf r.line
    -- seq never decreases across the events that set it.
    if let some s := (present c ev "seq").bind (intValue? c) then
      if let some l := lastSeq then
        if s < l then fail "schema-violation" s!"{p}/event/seq" s!"seq {s} is below the previous {l}"
      lastSeq := some s
    let some id := (ev.get? "event_id").bind strOf? | continue
    let isSession := isPresent c ev "session"
    let scope := if isSession then (r.obj.get? "session_id").bind strOf? else (r.obj.get? "trajectory_id").bind strOf?
    let some sc := scope | continue
    let key := (if isSession then "s:" ++ sc else "t:" ++ sc, id)
    if seen.contains key then
      if c.interp.rejectDuplicateEvents then fail "duplicate-event-id" s!"{p}/event/event_id" s!"event_id '{id}' is repeated"
      else warn "duplicate-event-id" s!"{p}/event/event_id" s!"event_id '{id}' is repeated (deduplicated)"
      continue
    seen := seen.insert key
    if isSession then continue
    let kind :=
      if isPresent c ev "step" then "step"
      else if isPresent c ev "action" then "action"
      else if isPresent c ev "trajectory" then "trajectory"
      else if isPresent c ev "branch" then "branch"
      else ""
    if kind == "" || kind == "trajectory" then continue
    if !byTraj.contains sc then trajOrder := trajOrder.push sc
    byTraj := byTraj.insert sc ((byTraj.getD sc #[]).push { id, line := r.line, kind, ev })
  for t in trajOrder do
    let chains ← phase1 (byTraj.getD t #[]).toList
    for ch in chains do phase2 c ch

-- ---- The document ----

def dedupe (vs : Array Violation) : Array Violation :=
  vs.foldl (init := #[]) fun acc v =>
    if acc.any (fun w => w.rule == v.rule && w.pointer == v.pointer) then acc else acc.push v

def check (interp : Interp2) (text : String) : Array Violation × Array Violation :=
  let (_, out) := (go).run {}
  (dedupe out.violations, dedupe out.warnings)
where
  go : M Unit := do
    let rawLines := (text.splitOn "\n").zipIdx.map fun (l, i) =>
      (i + 1, if l.endsWith "\r" then String.ofList (l.toList.dropLast) else l)
    let lines := rawLines.filter fun (_, l) => !l.all Char.isWhitespace
    if lines.isEmpty then
      fail "invalid-document-framing" "" "the document is empty"
      return
    let wholeIsJson := (Json.parse text).isOk
    let mut parsed : List (Nat × Json) := []
    for (n, l) in lines do
      match Json.parse l with
      | .ok j => parsed := parsed ++ [(n, j)]
      | .error e =>
        if wholeIsJson then fail "invalid-document-framing" (ptrOf n) "a record spans several lines (NDJSON has one record per line)"
        else fail "invalid-json" (ptrOf n) s!"not valid JSON: {e}"
    if wholeIsJson && lines.length > 1 && parsed.length < lines.length then return
    -- Line 1 is the meta record.
    let firstLine := (lines.head!).1
    let mut c : Ctx := { interp }
    let mut docType : Option String := none
    let mut manifest : Option Obj := none
    let mut recs : List Rec := []
    for (n, j) in parsed do
      let p := ptrOf n
      let .obj o := j | fail "invalid-document-framing" p "a record is a JSON object"; continue
      let kind := (o.get? "type").bind strOf?
      if n == firstLine then
        if kind != some "meta" then
          fail "invalid-meta-header" p "line 1 must be a meta record"
        else
          let md := (o.get? "meta").bind objOf?
          match md with
          | none => walkObj c "MetaRecord" p j
          | some m =>
            match m.get? "schema_version" with
            | some (.str v) =>
              match schemaVersionOk v with
              | some minor =>
                c := { c with newer := minor > 0, lenient := minor > 0 && interp.lenientNewerMinor }
              | none => fail "invalid-schema-version" s!"{p}/meta/schema_version" s!"'{v}' is not ATIF-v2.<minor>"
            | _ => fail "invalid-schema-version" s!"{p}/meta/schema_version" "schema_version is missing or not a string"
            match m.get? "document_type" with
            | some (.str d) =>
              if d == "events" || d == "trajectories" then docType := some d
              else fail "unknown-enum-value" s!"{p}/meta/document_type" s!"'{d}' is not events or trajectories"
            | some _ => fail "schema-violation" s!"{p}/meta/document_type" "document_type must be a string"
            | none => fail "schema-violation" s!"{p}/meta/document_type" "meta requires document_type"
            -- The rest of the meta record (schema_version and document_type are checked above).
            let m' := (m.erase "schema_version").erase "document_type"
            let spec := (lookupObj "DocumentMeta").get!
            for k in m'.keys do
              if (spec.fields.lookup k).isNone && !c.lenient then
                fail "unknown-field" s!"{p}/meta/{k}" s!"'{k}' is not a field of DocumentMeta"
            for (k, t) in spec.fields do
              if k == "schema_version" || k == "document_type" then continue
              if let some v := present c m k then walkTy c t s!"{p}/meta/{k}" v
            for k in o.keys do
              if k != "type" && k != "meta" && !c.lenient then
                fail "unknown-field" s!"{p}/{k}" s!"'{k}' is not a field of MetaRecord"
            manifest := ((m.get? "manifest").bind objOf?)
            if manifest.isSome && docType == some "events" then
              fail "schema-violation" s!"{p}/meta/manifest" "manifest is for trajectories documents"
        continue
      match kind with
      | none => fail "schema-violation" s!"{p}/type" "a record needs a string type"
      | some "meta" => fail "invalid-meta-header" p "only line 1 is a meta record"
      | some k =>
        if !knownKinds.contains k then
          if !c.lenient then fail "invalid-record-type" s!"{p}/type" s!"unknown record type '{k}'"
          continue
        let allowed := match docType with
          | some "events" => ["event", "extension"]
          | some "trajectories" => ["session", "trajectory", "step", "extension"]
          | _ => knownKinds
        if !allowed.contains k then
          fail "invalid-record-type" s!"{p}/type" s!"'{k}' records are not allowed in {docType.getD "this"} documents"
          continue
        walkObj c (recordSchema k) p j
        recs := recs ++ [{ line := n, kind := k, obj := o }]
    match docType with
    | some "trajectories" =>
      checkTrajectories c recs
      if let some m := manifest then checkManifest c m recs
    | some "events" => checkEvents c recs
    | _ => pure ()

end Atif.V2
