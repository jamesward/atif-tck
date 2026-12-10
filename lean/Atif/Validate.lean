import Atif.Json
import Atif.Model
import Atif.Spec
import Atif.Interp
import Atif.Timestamp

/-!
# JSON-level validation

Walks a JSON document, reports structural violations against the rule IDs in
`spec/rules.json`, and decodes the semantic core (`Atif.Model`). The cross-field rules
are then decided with the `Prop`s from `Atif.Spec`.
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

abbrev Obj := Std.TreeMap.Raw String Json compare

/-- AMB-013: an explicit `null` on an optional field is the same as leaving it out. -/
def field (o : Obj) (k : String) : Option Json :=
  match o.get? k with
  | some .null => none
  | x => x

structure Ctx where
  minor  : Nat
  interp : Interp
  /-- `trajectory_id`s of the root's `subagent_trajectories`, for AMB-006 = root. -/
  rootSubIds : List String := []

/-- Is field `since` (minor version) available under the declared version? -/
def Ctx.has (c : Ctx) (since : Nat) : Bool := !c.interp.versionGating || c.minor ≥ since

/-- ATIF-SCHEMA-001 / ATIF-SCHEMA-002: only defined fields, and only from their version. -/
def checkKeys (c : Ctx) (ptr : String) (o : Obj) (allowed : List (String × Nat)) : M Unit := do
  if !c.interp.rejectUnknownFields then return
  for k in o.keys do
    match allowed.lookup k with
    | none => fail "ATIF-SCHEMA-001" s!"{ptr}/{k}" s!"field '{k}' is not defined by the RFC"
    | some since =>
      if !c.has since then
        fail "ATIF-SCHEMA-002" s!"{ptr}/{k}" s!"field '{k}' requires ATIF-v1.{since}, document declares ATIF-v1.{c.minor}"

def asInt? (c : Ctx) : Json → Option Int
  | .num n =>
    if n.exponent == 0 then some n.mantissa
    else if c.interp.integralFloatIsInt && n.mantissa % (10 ^ n.exponent : Nat) == 0 then
      some (n.mantissa / (10 ^ n.exponent : Nat))
    else none
  | _ => none

def isNum : Json → Bool | .num _ => true | _ => false

def optStr (rule ptr : String) (o : Obj) (k : String) : M (Option String) := do
  match field o k with
  | none => return none
  | some (.str s) => return some s
  | some _ => fail rule s!"{ptr}/{k}" s!"'{k}' must be a string"; return none

def optObj (rule ptr : String) (o : Obj) (k : String) : M (Option Obj) := do
  match field o k with
  | none => return none
  | some (.obj m) => return some m
  | some _ => fail rule s!"{ptr}/{k}" s!"'{k}' must be an object"; return none

def optArr (rule ptr : String) (o : Obj) (k : String) : M (Option (Array Json)) := do
  match field o k with
  | none => return none
  | some (.arr a) => return some a
  | some _ => fail rule s!"{ptr}/{k}" s!"'{k}' must be an array"; return none

def optBool (rule ptr : String) (o : Obj) (k : String) : M (Option Bool) := do
  match field o k with
  | none => return none
  | some (.bool b) => return some b
  | some _ => fail rule s!"{ptr}/{k}" s!"'{k}' must be a boolean"; return none

def optNum (rule ptr : String) (o : Obj) (k : String) : M (Option JsonNumber) := do
  match field o k with
  | none => return none
  | some (.num n) => return some n
  | some _ => fail rule s!"{ptr}/{k}" s!"'{k}' must be a number"; return none

def optInt (c : Ctx) (rule ptr : String) (o : Obj) (k : String) : M (Option Int) := do
  match field o k with
  | none => return none
  | some j =>
    match asInt? c j with
    | some i => return some i
    | none => fail rule s!"{ptr}/{k}" s!"'{k}' must be an integer"; return none

/-- ATIF-NUM-001 under AMB-012. `kind` is `count`, `harborCount` (also constrained by Harbor),
or `duration`. -/
def nonneg (c : Ctx) (ptr k : String) (constrainedInHarbor : Bool) (v : Option Int) : M Unit := do
  let applies := match c.interp.negatives with
    | .allow => false
    | .countsNonneg => true
    | .harborSubset => constrainedInHarbor
  if let some i := v then
    if applies && i < 0 then fail "ATIF-NUM-001" s!"{ptr}/{k}" s!"'{k}' must be non-negative"

def negNum (n : JsonNumber) : Bool := n.mantissa < 0

/-- A media path that is a URL (not checked against the filesystem). -/
def isUrl (p : String) : Bool :=
  let lower := p.toLower
  (lower.splitOn "://").length > 1 || lower.startsWith "data:"

def imageTypes : List String := ["image/jpeg", "image/png", "image/gif", "image/webp"]
def audioTypes : List String :=
  ["audio/wav", "audio/mpeg", "audio/mp4", "audio/aac", "audio/ogg", "audio/flac", "audio/webm", "audio/aiff"]
def audioAliases : List String :=
  ["audio/mp3", "audio/mpga", "audio/x-mpeg", "audio/x-wav", "audio/wave", "audio/vnd.wave",
   "audio/x-m4a", "audio/m4a", "audio/x-aac", "audio/x-flac", "audio/x-aiff"]

def normalizeMime (s : String) : String :=
  String.ofList ((s.toList.dropWhile Char.isWhitespace).reverse.dropWhile Char.isWhitespace |>.reverse |>.map Char.toLower)

def audioTypeOk (c : Ctx) (s : String) : Bool :=
  match c.interp.audioAliases with
  | .exact => audioTypes.contains s
  | .aliases => audioTypes.contains s || audioAliases.contains s
  | .aliasesNormalized =>
    let n := normalizeMime s
    audioTypes.contains n || audioAliases.contains n

def looksAudio (s : String) : Bool := (normalizeMime s).startsWith "audio/"
def looksImage (s : String) : Bool := (normalizeMime s).startsWith "image/"

/-! ## Content -/

def validateSource (c : Ctx) (ptr : String) (kind : String) (o : Obj) : M Unit := do
  let mt? := field o "media_type"
  let isAudio := kind == "audio"
  checkKeys c ptr o (if isAudio then [("media_type", 8), ("path", 8), ("duration_sec", 8)]
                      else [("media_type", 6), ("path", 6)])
  match mt? with
  | none => fail (if isAudio then "ATIF-AUD-001" else "ATIF-IMG-001") s!"{ptr}/media_type" "'media_type' is required"
  | some (.str mt) =>
    if isAudio then
      if looksImage mt then fail "ATIF-CP-004" s!"{ptr}/media_type" s!"type 'audio' with image media_type '{mt}'"
      else if !audioTypeOk c mt then fail "ATIF-AUD-001" s!"{ptr}/media_type" s!"'{mt}' is not an allowed audio media_type"
    else
      if looksAudio mt then fail "ATIF-CP-004" s!"{ptr}/media_type" s!"type 'image' with audio media_type '{mt}'"
      else if !imageTypes.contains mt then fail "ATIF-IMG-001" s!"{ptr}/media_type" s!"'{mt}' is not an allowed image media_type"
  | some _ => fail (if isAudio then "ATIF-AUD-001" else "ATIF-IMG-001") s!"{ptr}/media_type" "'media_type' must be a string"
  match field o "path" with
  | some (.str p) => modify fun out => { out with media := out.media.push ⟨s!"{ptr}/path", p⟩ }
  | some _ => fail (if isAudio then "ATIF-AUD-002" else "ATIF-IMG-002") s!"{ptr}/path" "'path' must be a string"
  | none => fail (if isAudio then "ATIF-AUD-002" else "ATIF-IMG-002") s!"{ptr}/path" "'path' is required"
  if isAudio then
    if let some n ← optNum "ATIF-AUD-003" ptr o "duration_sec" then
      let applies := c.interp.negatives != .allow
      if applies && negNum n then fail "ATIF-NUM-001" s!"{ptr}/duration_sec" "'duration_sec' must be non-negative"

def validateContentPart (c : Ctx) (ptr : String) (j : Json) : M Unit := do
  let .obj o := j | fail "ATIF-CP-001" ptr "content part must be an object"
  checkKeys c ptr o [("type", 6), ("text", 6), ("source", 6)]
  let ty ← match field o "type" with
    | some (.str "text") => pure "text"
    | some (.str "image") => pure "image"
    | some (.str "audio") =>
      if c.has 8 then pure "audio"
      else do fail "ATIF-SCHEMA-002" s!"{ptr}/type" "content type 'audio' requires ATIF-v1.8"; pure "audio"
    | some (.str t) => do fail "ATIF-CP-001" s!"{ptr}/type" s!"unknown content type '{t}'"; pure ""
    | some _ => do fail "ATIF-CP-001" s!"{ptr}/type" "'type' must be a string"; pure ""
    | none => do fail "ATIF-CP-001" s!"{ptr}/type" "'type' is required"; pure ""
  if ty == "" then return
  let text := field o "text"
  let src := field o "source"
  if ty == "text" then
    match text with
    | some (.str _) => pure ()
    | some _ => fail "ATIF-CP-002" s!"{ptr}/text" "'text' must be a string"
    | none => fail "ATIF-CP-002" s!"{ptr}/text" "'text' is required when type is 'text'"
    if src.isSome then fail "ATIF-CP-003" s!"{ptr}/source" "'source' must be omitted when type is 'text'"
  else
    if text.isSome then fail "ATIF-CP-002" s!"{ptr}/text" s!"'text' must be omitted when type is '{ty}'"
    match src with
    | some (.obj so) => validateSource c s!"{ptr}/source" ty so
    | some _ => fail "ATIF-CP-003" s!"{ptr}/source" "'source' must be an object"
    | none => fail "ATIF-CP-003" s!"{ptr}/source" s!"'source' is required when type is '{ty}'"

/-- A `message` / `content` value: a string or (v1.6+) an array of content parts. -/
def validateContent (c : Ctx) (rule ptr : String) (j : Json) : M Unit := do
  match j with
  | .str _ => pure ()
  | .arr parts =>
    if !c.has 6 then fail "ATIF-SCHEMA-002" ptr "content-part arrays require ATIF-v1.6"
    for h : i in [0:parts.size] do
      validateContentPart c s!"{ptr}/{i}" parts[i]
  | _ => fail rule ptr "must be a string or an array of content parts"

/-! ## Steps -/

def validateRef (c : Ctx) (ptr : String) (j : Json) : M (Option Ref) := do
  let .obj o := j | do fail "ATIF-REF-003" ptr "subagent ref must be an object"; return none
  checkKeys c ptr o [("trajectory_id", 7), ("trajectory_path", 0), ("session_id", 0), ("extra", 0)]
  let tid ← optStr "ATIF-REF-003" ptr o "trajectory_id"
  let tpath ← optStr "ATIF-REF-003" ptr o "trajectory_path"
  let sid ← optStr "ATIF-REF-003" ptr o "session_id"
  let _ ← optObj "ATIF-REF-003" ptr o "extra"
  -- A field of the wrong type is ATIF-REF-003 alone: for the other rules it is set (its value unusable).
  let set (k : String) (v : Option String) : Option String := if (field o k).isSome then some (v.getD "") else none
  let r : Ref := { trajectoryId := tid, trajectoryPath := set "trajectory_path" tpath, sessionId := set "session_id" sid }
  if c.has 7 then
    if !decide (RefValidV17 { r with trajectoryId := set "trajectory_id" tid }) then
      fail "ATIF-REF-001" ptr "ref must set at least one of 'trajectory_id' or 'trajectory_path'"
  else
    if r.sessionId.isNone then fail "ATIF-REF-002" s!"{ptr}/session_id" "'session_id' is required on refs before ATIF-v1.7"
  return some r

def validateObservation (c : Ctx) (ptr : String) (o : Obj) : M (List ObsResult) := do
  checkKeys c ptr o [("results", 0)]
  let some (.arr rs) := field o "results"
    | do fail "ATIF-OBS-001" s!"{ptr}/results" "'results' is required and must be an array"; return []
  let mut out := []
  for h : i in [0:rs.size] do
    let rp := s!"{ptr}/results/{i}"
    let .obj ro := rs[i] | do fail "ATIF-OBS-001" rp "observation result must be an object"; continue
    checkKeys c rp ro [("source_call_id", 0), ("content", 0), ("subagent_trajectory_ref", 0), ("extra", 7)]
    let scid ← optStr "ATIF-OBS-002" rp ro "source_call_id"
    let content := field ro "content"
    if let some cj := content then validateContent c "ATIF-OBS-002" s!"{rp}/content" cj
    let mut refs := []
    if let some ra ← optArr "ATIF-OBS-002" rp ro "subagent_trajectory_ref" then
      for h2 : k in [0:ra.size] do
        if let some r ← validateRef c s!"{rp}/subagent_trajectory_ref/{k}" ra[k] then
          refs := refs ++ [r]
    let _ ← optObj "ATIF-OBS-002" rp ro "extra"
    out := out ++ [{ sourceCallId := scid, hasContent := content.isSome, refs }]
  return out

def validateMetrics (c : Ctx) (ptr : String) (o : Obj) : M Unit := do
  checkKeys c ptr o [("prompt_tokens", 0), ("completion_tokens", 0), ("cached_tokens", 0), ("cost_usd", 0),
    ("prompt_token_ids", 4), ("completion_token_ids", 3), ("logprobs", 0), ("extra", 0)]
  let pt ← optInt c "ATIF-MET-001" ptr o "prompt_tokens"
  let ct ← optInt c "ATIF-MET-001" ptr o "completion_tokens"
  let cached ← optInt c "ATIF-MET-001" ptr o "cached_tokens"
  nonneg c ptr "prompt_tokens" false pt
  nonneg c ptr "completion_tokens" false ct
  nonneg c ptr "cached_tokens" false cached
  let _ ← optNum "ATIF-MET-001" ptr o "cost_usd"
  let intArr (k : String) : M (Option Nat) := do
    match ← optArr "ATIF-MET-001" ptr o k with
    | none => return none
    | some a =>
      for h : i in [0:a.size] do
        if (asInt? c a[i]).isNone then fail "ATIF-MET-001" s!"{ptr}/{k}/{i}" s!"'{k}' elements must be integers"
      return some a.size
  let pids ← intArr "prompt_token_ids"
  let cids ← intArr "completion_token_ids"
  let lps ← match ← optArr "ATIF-MET-001" ptr o "logprobs" with
    | none => pure none
    | some a => do
      for h : i in [0:a.size] do
        if !isNum a[i] then fail "ATIF-MET-001" s!"{ptr}/logprobs/{i}" "'logprobs' elements must be numbers"
      pure (some a.size)
  let _ ← optObj "ATIF-MET-001" ptr o "extra"
  -- SHOULD-level and consistency checks: warnings only.
  if let (some n, some t) := (cids, ct) then
    if (n : Int) != t then warn "ATIF-MET-W01" s!"{ptr}/completion_token_ids" s!"{n} completion_token_ids but completion_tokens = {t}"
  if let (some n, some t) := (lps, ct) then
    if (n : Int) != t then warn "ATIF-MET-W01" s!"{ptr}/logprobs" s!"{n} logprobs but completion_tokens = {t}"
  if let (some n, some t) := (pids, pt) then
    if (n : Int) != t then warn "ATIF-MET-W01" s!"{ptr}/prompt_token_ids" s!"{n} prompt_token_ids but prompt_tokens = {t}"
  if let (some a, some b) := (lps, cids) then
    if a != b then warn "ATIF-MET-W02" s!"{ptr}/logprobs" s!"{a} logprobs vs {b} completion_token_ids"
  if let (some ca, some p) := (cached, pt) then
    if ca > p then warn "ATIF-MET-W03" s!"{ptr}/cached_tokens" s!"cached_tokens {ca} > prompt_tokens {p}"

/-- Per-step token metrics, for the final_metrics consistency lint. -/
structure StepTokens where
  prompt : Option Int := none
  completion : Option Int := none
  cached : Option Int := none

def readTokens (c : Ctx) (o : Obj) : StepTokens :=
  match field o "metrics" with
  | some (.obj m) =>
    { prompt := (field m "prompt_tokens").bind (asInt? c)
      completion := (field m "completion_tokens").bind (asInt? c)
      cached := (field m "cached_tokens").bind (asInt? c) }
  | _ => {}

def agentOnlyFields : List String := ["model_name", "reasoning_effort", "reasoning_content", "tool_calls", "metrics"]

def validateStep (c : Ctx) (ptr : String) (j : Json) : M (Option Step) := do
  let .obj o := j | do fail "ATIF-STEP-001" ptr "step must be an object"; return none
  checkKeys c ptr o [("step_id", 0), ("timestamp", 0), ("source", 0), ("model_name", 0), ("reasoning_effort", 0),
    ("message", 0), ("reasoning_content", 0), ("tool_calls", 0), ("observation", 0), ("metrics", 0), ("extra", 0),
    ("llm_call_count", 7), ("is_copied_context", c.interp.copiedContextSince)]
  let stepId ← match field o "step_id" with
    | none => do fail "ATIF-STEP-002" s!"{ptr}/step_id" "'step_id' is required"; pure none
    | some sj => match asInt? c sj with
      | some i => pure (some i)
      | none => do fail "ATIF-STEP-002" s!"{ptr}/step_id" "'step_id' must be an integer"; pure none
  if let some ts ← optStr "ATIF-STEP-004" ptr o "timestamp" then
    if !Timestamp.valid ts then fail "ATIF-STEP-004" s!"{ptr}/timestamp" s!"'{ts}' is not an ISO 8601 extended date-time"
  let source ← match field o "source" with
    | some (.str "system") => pure (some Source.system)
    | some (.str "user") => pure (some Source.user)
    | some (.str "agent") => pure (some Source.agent)
    | some _ => do fail "ATIF-STEP-005" s!"{ptr}/source" "'source' must be one of system, user, agent"; pure none
    | none => do fail "ATIF-STEP-005" s!"{ptr}/source" "'source' is required"; pure none
  match field o "message" with
  | none => fail "ATIF-STEP-006" s!"{ptr}/message" "'message' is required"
  | some mj => validateContent c "ATIF-STEP-006" s!"{ptr}/message" mj
  if c.interp.rejectAgentOnlyOnOthers then
    if let some s := source then
      if s != .agent then
        for k in agentOnlyFields do
          if (field o k).isSome then
            fail "ATIF-STEP-007" s!"{ptr}/{k}" s!"'{k}' is only applicable when source is 'agent'"
  let _ ← optStr "ATIF-STEP-008" ptr o "model_name"
  match field o "reasoning_effort" with
  | none | some (.str _) | some (.num _) => pure ()
  | some _ => fail "ATIF-STEP-008" s!"{ptr}/reasoning_effort" "'reasoning_effort' must be a string or a number"
  let _ ← optStr "ATIF-STEP-008" ptr o "reasoning_content"
  let mut toolCallIds := []
  if let some tcs ← optArr "ATIF-STEP-008" ptr o "tool_calls" then
    for h : i in [0:tcs.size] do
      let tp := s!"{ptr}/tool_calls/{i}"
      let .obj to := tcs[i] | do fail "ATIF-STEP-008" tp "tool call must be an object"; continue
      checkKeys c tp to [("tool_call_id", 0), ("function_name", 0), ("arguments", 0), ("extra", 7)]
      match field to "tool_call_id" with
      | some (.str id) => toolCallIds := toolCallIds ++ [id]
      | some _ => fail "ATIF-TC-001" s!"{tp}/tool_call_id" "'tool_call_id' must be a string"
      | none => fail "ATIF-TC-001" s!"{tp}/tool_call_id" "'tool_call_id' is required"
      match field to "function_name" with
      | some (.str _) => pure ()
      | some _ => fail "ATIF-TC-002" s!"{tp}/function_name" "'function_name' must be a string"
      | none => fail "ATIF-TC-002" s!"{tp}/function_name" "'function_name' is required"
      match field to "arguments" with
      | some (.obj _) => pure ()
      | some _ => fail "ATIF-TC-003" s!"{tp}/arguments" "'arguments' must be an object"
      | none => fail "ATIF-TC-003" s!"{tp}/arguments" "'arguments' is required"
      let _ ← optObj "ATIF-TC-004" tp to "extra"
  let results ← match ← optObj "ATIF-STEP-008" ptr o "observation" with
    | some ob => validateObservation c s!"{ptr}/observation" ob
    | none => pure []
  let hasMetrics := (field o "metrics").isSome
  if let some m ← optObj "ATIF-STEP-008" ptr o "metrics" then validateMetrics c s!"{ptr}/metrics" m
  let extra ← optObj "ATIF-STEP-008" ptr o "extra"
  let llm ← optInt c "ATIF-STEP-008" ptr o "llm_call_count"
  if let some n := llm then
    if n < 0 then fail "ATIF-STEP-008" s!"{ptr}/llm_call_count" "'llm_call_count' must be non-negative"
  let copied ← optBool "ATIF-STEP-008" ptr o "is_copied_context"
  let boundaryReplace := match extra.bind (field · "context_management") with
    | some (.obj cm) => field cm "boundary" == some (.str "replace")
    | _ => false
  let step : Step := {
    stepId, source, toolCallIds, results, hasMetrics, hasReasoning := (field o "reasoning_content").isSome,
    llmCallCount := llm.bind (fun n => if n ≥ 0 then some n.toNat else none),
    isCopiedContext := copied, boundaryReplace }
  -- Cross-field rules, decided from Atif.Spec.
  if c.has 7 && !decide (NoLlmFieldsOnDispatch step) then
    fail "ATIF-STEP-009" ptr "metrics and reasoning_content must be absent when llm_call_count is 0 on an agent step"
  for h : i in [0:results.length] do
    let r := results[i]
    if !decide (SourceCallResolves step r) then
      fail "ATIF-OBS-003" s!"{ptr}/observation/results/{i}/source_call_id"
        s!"source_call_id '{r.sourceCallId.getD ""}' does not name a tool call of this step"
  if c.interp.toolCallIdScope == .step && !decide (ToolCallIdsUniqueInStep step) then
    fail "ATIF-TC-005" s!"{ptr}/tool_calls" "tool_call_ids are not unique within the step"
  return some step

/-! ## Trajectories -/

def parseVersion (s : String) : Option Nat :=
  match s.splitOn "ATIF-v1." with
  | ["", m] => match m.toNat? with
    | some n => if n ≤ 8 && (toString n == m) then some n else none
    | none => none
  | _ => none

def finalMetricsKeys : List (String × Nat) :=
  [("total_prompt_tokens", 0), ("total_completion_tokens", 0), ("total_cached_tokens", 0),
   ("total_cost_usd", 0), ("total_steps", 0), ("extra", 0)]

partial def validateTrajectory (interp : Interp) (rootSubIds : List String) (ptr : String)
    (embedded : Bool) (j : Json) : M (Option Trajectory) := do
  let .obj o := j
    | do fail (if embedded then "ATIF-SUB-001" else "ATIF-JSON-001") ptr "trajectory must be a JSON object"; return none
  let minor ← match field o "schema_version" with
    | some (.str s) => match parseVersion s with
      | some n => pure n
      | none => do fail "ATIF-ROOT-001" s!"{ptr}/schema_version" s!"unknown schema_version '{s}'"; pure 8
    | some _ => do fail "ATIF-ROOT-001" s!"{ptr}/schema_version" "'schema_version' must be a string"; pure 8
    | none => do fail "ATIF-ROOT-001" s!"{ptr}/schema_version" "'schema_version' is required"; pure 8
  let c : Ctx := { minor, interp, rootSubIds }
  checkKeys c ptr o [("schema_version", 0), ("session_id", 0), ("trajectory_id", 7), ("agent", 0), ("steps", 0),
    ("notes", 0), ("final_metrics", 0), ("continued_trajectory_ref", 0), ("extra", 1), ("subagent_trajectories", 7)]
  let sid ← optStr "ATIF-ROOT-005" ptr o "session_id"
  if interp.versionGating && minor ≤ 6 && (field o "session_id").isNone then
    fail "ATIF-ROOT-002" s!"{ptr}/session_id" "'session_id' is required in ATIF-v1.6 and earlier"
  let tid ← optStr "ATIF-ROOT-005" ptr o "trajectory_id"
  let _ ← optStr "ATIF-ROOT-005" ptr o "notes"
  let _ ← optStr "ATIF-ROOT-005" ptr o "continued_trajectory_ref"
  let _ ← optObj "ATIF-ROOT-005" ptr o "extra"
  -- agent
  match field o "agent" with
  | some (.obj a) =>
    let ap := s!"{ptr}/agent"
    checkKeys c ap a [("name", 0), ("version", 0), ("model_name", 0), ("tool_definitions", 5), ("extra", 0)]
    match field a "name" with
    | some (.str _) => pure ()
    | some _ => fail "ATIF-AGENT-001" s!"{ap}/name" "'name' must be a string"
    | none => fail "ATIF-AGENT-001" s!"{ap}/name" "'name' is required"
    match field a "version" with
    | some (.str _) => pure ()
    | some _ => fail "ATIF-AGENT-002" s!"{ap}/version" "'version' must be a string"
    | none => fail "ATIF-AGENT-002" s!"{ap}/version" "'version' is required"
    let _ ← optStr "ATIF-AGENT-003" ap a "model_name"
    if let some tds ← optArr "ATIF-AGENT-003" ap a "tool_definitions" then
      for h : i in [0:tds.size] do
        match tds[i] with
        | .obj _ => pure ()
        | _ => fail "ATIF-AGENT-003" s!"{ap}/tool_definitions/{i}" "tool definitions must be objects"
    let _ ← optObj "ATIF-AGENT-003" ap a "extra"
  | some _ => fail "ATIF-ROOT-003" s!"{ptr}/agent" "'agent' must be an object"
  | none => fail "ATIF-ROOT-003" s!"{ptr}/agent" "'agent' is required"
  -- subagents first, so their ids are known when checking refs
  let mut subs : List Trajectory := []
  let mut subIds : List (Option String) := []
  if let some sa ← optArr "ATIF-ROOT-005" ptr o "subagent_trajectories" then
    for h : i in [0:sa.size] do
      let sp := s!"{ptr}/subagent_trajectories/{i}"
      let rootIds := if embedded then rootSubIds else
        sa.toList.filterMap (fun s => match s with
          | .obj so => match field so "trajectory_id" with | some (.str x) => some x | _ => none
          | _ => none)
      match ← validateTrajectory interp rootIds sp true sa[i] with
      | some t =>
        subs := subs ++ [t]
        subIds := subIds ++ [t.trajectoryId]
        if (match sa[i] with | .obj so => (field so "trajectory_id").isNone | _ => false) then
          fail "ATIF-SUB-002" s!"{sp}/trajectory_id" "embedded subagents must set 'trajectory_id'"
      | none => pure ()
    if !decide (SubagentIdsUnique subIds) then
      fail "ATIF-SUB-003" s!"{ptr}/subagent_trajectories" "trajectory_ids within subagent_trajectories are not unique"
  -- steps
  let mut steps : List Step := []
  let mut tokens : List StepTokens := []
  match field o "steps" with
  | some (.arr sa) =>
    if sa.size == 0 && interp.rejectEmptySteps then
      fail "ATIF-ROOT-006" s!"{ptr}/steps" "'steps' must contain at least one step"
    for h : i in [0:sa.size] do
      let sp := s!"{ptr}/steps/{i}"
      match ← validateStep c sp sa[i] with
      | some s =>
        steps := steps ++ [s]
        if let some sid := s.stepId then
          if !decide (StepIdAt i s) then
            fail "ATIF-STEP-003" s!"{sp}/step_id" s!"step_id must be {i + 1} (sequential from 1), got {sid}"
        match sa[i] with
        | .obj so => tokens := tokens ++ [readTokens c so]
        | _ => pure ()
      | none => pure ()
  | some _ => fail "ATIF-ROOT-004" s!"{ptr}/steps" "'steps' must be an array"
  | none => fail "ATIF-ROOT-004" s!"{ptr}/steps" "'steps' is required"
  -- tool_call_id uniqueness across the trajectory (AMB-003 = trajectory)
  if interp.toolCallIdScope == .trajectory then
    let all := steps.flatMap (·.toolCallIds)
    if !decide all.Nodup then fail "ATIF-TC-005" s!"{ptr}/steps" "tool_call_ids are not unique within the trajectory"
  -- embedded refs resolve (AMB-005, AMB-006)
  if interp.rejectDanglingRefs && c.has 7 then
    let available := match interp.refScope with
      | .parent => subIds.filterMap id
      | .root => if embedded then rootSubIds else subIds.filterMap id
    for h : si in [0:steps.length] do
      let s := steps[si]
      for h2 : ri in [0:s.results.length] do
        let r := s.results[ri]
        for h3 : k in [0:r.refs.length] do
          let ref := r.refs[k]
          if !decide (EmbeddedRefResolves available ref) then
            fail "ATIF-REF-004" s!"{ptr}/steps/{si}/observation/results/{ri}/subagent_trajectory_ref/{k}/trajectory_id"
              s!"embedded ref '{ref.trajectoryId.getD ""}' matches no entry of subagent_trajectories"
  -- final metrics
  if let some fm ← optObj "ATIF-ROOT-005" ptr o "final_metrics" then
    let fp := s!"{ptr}/final_metrics"
    checkKeys c fp fm finalMetricsKeys
    let tp ← optInt c "ATIF-FM-001" fp fm "total_prompt_tokens"
    let tc ← optInt c "ATIF-FM-001" fp fm "total_completion_tokens"
    let tca ← optInt c "ATIF-FM-001" fp fm "total_cached_tokens"
    let _ ← optNum "ATIF-FM-001" fp fm "total_cost_usd"
    let ts ← optInt c "ATIF-FM-001" fp fm "total_steps"
    let _ ← optObj "ATIF-FM-001" fp fm "extra"
    nonneg c fp "total_prompt_tokens" false tp
    nonneg c fp "total_completion_tokens" false tc
    nonneg c fp "total_cached_tokens" false tca
    nonneg c fp "total_steps" true ts
    let sumIf (f : StepTokens → Option Int) : Option Int :=
      let vs := tokens.filterMap f
      if vs.isEmpty then none else some vs.sum
    let check (name : String) (total : Option Int) (f : StepTokens → Option Int) : M Unit := do
      if let (some t, some s) := (total, sumIf f) then
        if t != s then warn "ATIF-FM-W01" s!"{fp}/{name}" s!"{name} = {t} but the steps sum to {s}"
    check "total_prompt_tokens" tp (·.prompt)
    check "total_completion_tokens" tc (·.completion)
    check "total_cached_tokens" tca (·.cached)
    if let some t := ts then
      if t != steps.length && (field o "notes").isNone then
        warn "ATIF-FM-W02" s!"{fp}/total_steps" s!"total_steps = {t} but there are {steps.length} steps (no notes)"
  return some (.mk tid steps subs)

end Atif
