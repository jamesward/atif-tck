import Atif.V1.Validate

/-!
# The validator rules, as a specification

Every validator rule of `spec/v1.8/rules.json` as one condition on one place in a document. This is
the specification the suite is proved sound against (`Atif.Soundness`), and the oracle's checker
(`Atif.V1.Validate`) is compared with it on every case (`atif-check-cases`).

It is written to be read against the RFC, not to be fast or to explain a failure:

* `nodes` lists the places the rules talk about (trajectories, the agent, steps, tool calls,
  observations and their results, message and content values, content parts, media sources,
  subagent refs, metrics), each with what its rules need to know about where it is: the declared
  version of its trajectory, its position, the tool calls of its step, the trajectories a ref may
  name.
* `violatedAt` gives, for one place, the rules it breaks: one line per rule.

Each fault belongs to one rule. Where two rule texts could both claim a fault, the line says
which one takes it, and `spec/v1.8/rules.json` says so too:

* a field that is present but of the wrong type breaks the type rule (`ATIF-ROOT-005`,
  `ATIF-REF-003`, …), not the rule that requires it (`ATIF-ROOT-002`, `ATIF-SUB-002`,
  `ATIF-REF-001`, `ATIF-REF-002`): those apply only when the field is absent;
* a field or a content array used before its version breaks `ATIF-SCHEMA-002`, not the type rule;
* a negative `llm_call_count` breaks `ATIF-STEP-008`, not `ATIF-NUM-001`;
* an image `media_type` on an audio source, or the reverse, breaks `ATIF-CP-004`, not
  `ATIF-AUD-001` / `ATIF-IMG-001`.

Interpretations (`Atif.V1.Interp`) are parameters: the rules are stated under every answer to the
open questions at once. An explicit `null` is the same as an absent field (AMB-013).
-/
namespace Atif.V1.Rules
open Atif

/-- The kinds of places in a document that rules talk about. -/
inductive Kind
  | trajectory | agent | step | toolCall | observation | result | content | part | source | ref
  | metrics | finalMetrics
  deriving DecidableEq, Repr

/-- A place in a document, with its context. -/
structure Node where
  kind : Kind
  json : Json
  /-- The declared minor version of the enclosing trajectory (8 when it declares none it knows). -/
  minor : Nat
  /-- Trajectories: inside `subagent_trajectories`. -/
  embedded : Bool := false
  /-- Steps: the position in `steps`, from 0. -/
  index : Nat := 0
  /-- Results: the `tool_call_id`s of the enclosing step. -/
  callIds : List String := []
  /-- Refs: the `trajectory_id`s an embedded ref may name (AMB-006 decides which). -/
  available : List String := []
  /-- Sources: `"image"` or `"audio"`. -/
  media : String := ""
  /-- Content values: the rule a value that is neither a string nor an array breaks. -/
  rule : String := ""

/-- What the filesystem profile needs: whether to check media files, and which exist. -/
structure Env where
  filesystem : Bool := false
  /-- Does this media path (relative to the document) name an existing file? -/
  fileExists : String → Bool := fun _ => true

/-! ## Reading fields -/

def obj? : Json → Option Obj
  | .obj o => some o
  | _ => none

def present (o : Obj) (k : String) : Bool := (field o k).isSome
def absent (o : Obj) (k : String) : Bool := (field o k).isNone

def str? (o : Obj) (k : String) : Option String :=
  match field o k with
  | some (.str s) => some s
  | _ => none

def arr (o : Obj) (k : String) : List Json :=
  match field o k with
  | some (.arr a) => a.toList
  | _ => []

def isStr : Json → Bool | .str _ => true | _ => false
def isObj : Json → Bool | .obj _ => true | _ => false
def isArr : Json → Bool | .arr _ => true | _ => false
def isBool : Json → Bool | .bool _ => true | _ => false

/-- Present and not satisfying `ok`. -/
def bad (ok : Json → Bool) (o : Obj) (k : String) : Bool :=
  match field o k with
  | some j => !ok j
  | none => false

/-- Absent, or not satisfying `ok`. -/
def missingOr (ok : Json → Bool) (o : Obj) (k : String) : Bool :=
  match field o k with
  | some j => !ok j
  | none => true

def int? (c : Ctx) (o : Obj) (k : String) : Option Int := (field o k).bind (asInt? c)

def versionOf : Json → Nat
  | .obj o => ((str? o "schema_version").bind parseVersion).getD 8
  | _ => 8

/-- The `trajectory_id`s of a trajectory's embedded subagents. -/
def subagentIds (o : Obj) : List String :=
  (arr o "subagent_trajectories").filterMap fun s => (obj? s).bind (str? · "trajectory_id")

/-- The `tool_call_id`s of a step. -/
def toolCallIds (step : Json) : List String :=
  match step with
  | .obj o => (arr o "tool_calls").filterMap fun t => (obj? t).bind (str? · "tool_call_id")
  | _ => []

/-! ## The places in a document -/

def partNodes (minor : Nat) (p : Json) : List Node :=
  let part : Node := { kind := .part, json := p, minor }
  match p with
  | .obj o =>
    match str? o "type", field o "source" with
    | some t, some (.obj s) =>
      if t == "image" || t == "audio" then [part, { kind := .source, json := .obj s, minor, media := t }]
      else [part]
    | _, _ => [part]
  | _ => [part]

/-- A `message` or `content` value, and its content parts. -/
def contentNodes (minor : Nat) (rule : String) (v : Json) : List Node :=
  let parts := match v with
    | .arr ps => ps.toList.flatMap (partNodes minor)
    | _ => []
  { kind := .content, json := v, minor, rule } :: parts

def resultNodes (minor : Nat) (callIds available : List String) (r : Json) : List Node :=
  let result : Node := { kind := .result, json := r, minor, callIds }
  match r with
  | .obj o =>
    let content := match field o "content" with
      | some v => contentNodes minor "ATIF-OBS-002" v
      | none => []
    let refs := (arr o "subagent_trajectory_ref").map fun j => { kind := .ref, json := j, minor, available }
    result :: content ++ refs
  | _ => [result]

def stepNodes (minor : Nat) (available : List String) (i : Nat) (s : Json) : List Node :=
  let step : Node := { kind := .step, json := s, minor, index := i }
  match s with
  | .obj o =>
    let message := match field o "message" with
      | some v => contentNodes minor "ATIF-STEP-006" v
      | none => []
    let calls := (arr o "tool_calls").map fun j => { kind := .toolCall, json := j, minor }
    let observation := match field o "observation" with
      | some (.obj ob) =>
        { kind := .observation, json := .obj ob, minor } ::
          (arr ob "results").flatMap (resultNodes minor (toolCallIds s) available)
      | _ => []
    let metrics := match field o "metrics" with
      | some (.obj m) => [{ kind := .metrics, json := .obj m, minor }]
      | _ => []
    step :: message ++ calls ++ observation ++ metrics
  | _ => [step]

/-- Every place in the trajectory `j`, its embedded subagents included. `rootIds` are the
`trajectory_id`s of the root's subagents. -/
partial def trajectoryNodes (interp : Interp) (embedded : Bool) (rootIds : List String) (j : Json) : List Node :=
  let minor := versionOf j
  let traj : Node := { kind := .trajectory, json := j, minor, embedded }
  match j with
  | .obj o =>
    let mine := subagentIds o
    let roots := if embedded then rootIds else mine
    let available := match interp.refScope with
      | .parent => mine
      | .root => roots
    let agent := match field o "agent" with
      | some (.obj a) => [{ kind := .agent, json := .obj a, minor }]
      | _ => []
    let steps := (arr o "steps").zipIdx.flatMap fun (s, i) => stepNodes minor available i s
    let final := match field o "final_metrics" with
      | some (.obj f) => [{ kind := .finalMetrics, json := .obj f, minor }]
      | _ => []
    let subagents := (arr o "subagent_trajectories").flatMap (trajectoryNodes interp true roots)
    traj :: agent ++ steps ++ final ++ subagents
  | _ => [traj]

def nodes (interp : Interp) (doc : Json) : List Node := trajectoryNodes interp false [] doc

/-! ## The rules -/

/-- The fields an object may have, each with the minor version that introduced it
(ATIF-SCHEMA-001, ATIF-SCHEMA-002). -/
def fields (interp : Interp) (n : Node) : List (String × Nat) :=
  match n.kind with
  | .trajectory => [("schema_version", 0), ("session_id", 0), ("trajectory_id", 7), ("agent", 0), ("steps", 0),
      ("notes", 0), ("final_metrics", 0), ("continued_trajectory_ref", 0), ("extra", 1), ("subagent_trajectories", 7)]
  | .agent => [("name", 0), ("version", 0), ("model_name", 0), ("tool_definitions", 5), ("extra", 0)]
  | .step => [("step_id", 0), ("timestamp", 0), ("source", 0), ("model_name", 0), ("reasoning_effort", 0),
      ("message", 0), ("reasoning_content", 0), ("tool_calls", 0), ("observation", 0), ("metrics", 0), ("extra", 0),
      ("llm_call_count", 7), ("is_copied_context", interp.copiedContextSince)]
  | .toolCall => [("tool_call_id", 0), ("function_name", 0), ("arguments", 0), ("extra", 7)]
  | .observation => [("results", 0)]
  | .result => [("source_call_id", 0), ("content", 0), ("subagent_trajectory_ref", 0), ("extra", 7)]
  | .part => [("type", 6), ("text", 6), ("source", 6)]
  | .source => if n.media == "audio" then [("media_type", 8), ("path", 8), ("duration_sec", 8)]
      else [("media_type", 6), ("path", 6)]
  | .ref => [("trajectory_id", 7), ("trajectory_path", 0), ("session_id", 0), ("extra", 0)]
  | .metrics => [("prompt_tokens", 0), ("completion_tokens", 0), ("cached_tokens", 0), ("cost_usd", 0),
      ("prompt_token_ids", 4), ("completion_token_ids", 3), ("logprobs", 0), ("extra", 0)]
  | .finalMetrics => [("total_prompt_tokens", 0), ("total_completion_tokens", 0), ("total_cached_tokens", 0),
      ("total_cost_usd", 0), ("total_steps", 0), ("extra", 0)]
  | .content => []

/-- The rules broken at one place: each entry is a rule and whether this place breaks it. -/
def conditions (interp : Interp) (env : Env) (n : Node) : List (String × Bool) :=
  let c : Ctx := { minor := n.minor, interp }
  let negativeCounts := interp.negatives == .countsNonneg
  let schema (o : Obj) : List (String × Bool) :=
    let allowed := fields interp n
    [("ATIF-SCHEMA-001", interp.rejectUnknownFields && o.keys.any (fun k => (allowed.lookup k).isNone)),
     ("ATIF-SCHEMA-002", interp.rejectUnknownFields && o.keys.any (fun k =>
        match allowed.lookup k with
        | some since => !c.has since
        | none => false))]
  match n.kind, n.json with
  | .trajectory, .obj o =>
    let steps := arr o "steps"
    let ids := steps.flatMap toolCallIds
    schema o ++
    [("ATIF-ROOT-001", match field o "schema_version" with
        | some (.str s) => (parseVersion s).isNone
        | _ => true),
     ("ATIF-ROOT-002", interp.versionGating && n.minor ≤ 6 && absent o "session_id"),
     ("ATIF-ROOT-003", missingOr isObj o "agent"),
     ("ATIF-ROOT-004", missingOr isArr o "steps"),
     ("ATIF-ROOT-005", bad isStr o "session_id" || bad isStr o "trajectory_id" || bad isStr o "notes" ||
        bad isStr o "continued_trajectory_ref" || bad isObj o "final_metrics" || bad isObj o "extra" ||
        bad isArr o "subagent_trajectories"),
     ("ATIF-ROOT-006", interp.rejectEmptySteps && field o "steps" == some (.arr #[])),
     ("ATIF-SUB-002", n.embedded && absent o "trajectory_id"),
     ("ATIF-SUB-003", !(subagentIds o).Nodup),
     ("ATIF-TC-005", interp.toolCallIdScope == .trajectory && !ids.Nodup)]
  | .trajectory, _ => [(if n.embedded then "ATIF-SUB-001" else "ATIF-JSON-001", true)]
  | .agent, .obj o =>
    schema o ++
    [("ATIF-AGENT-001", missingOr isStr o "name"),
     ("ATIF-AGENT-002", missingOr isStr o "version"),
     ("ATIF-AGENT-003", bad isStr o "model_name" || bad isArr o "tool_definitions" ||
        (arr o "tool_definitions").any (!isObj ·) || bad isObj o "extra")]
  | .step, .obj o =>
    let source := str? o "source"
    let llm := int? c o "llm_call_count"
    let ids := toolCallIds n.json
    schema o ++
    [("ATIF-STEP-002", (int? c o "step_id").isNone),
     ("ATIF-STEP-003", match int? c o "step_id" with
        | some i => i ≠ (n.index : Int) + 1
        | none => false),
     ("ATIF-STEP-004", match field o "timestamp" with
        | some (.str t) => !Timestamp.valid t
        | some _ => true
        | none => false),
     ("ATIF-STEP-005", !(source == some "system" || source == some "user" || source == some "agent")),
     ("ATIF-STEP-006", absent o "message"),
     ("ATIF-STEP-007", interp.rejectAgentOnlyOnOthers && (source == some "system" || source == some "user") &&
        agentOnlyFields.any (present o)),
     ("ATIF-STEP-008", bad isStr o "model_name" || bad (fun j => isStr j || isNum j) o "reasoning_effort" ||
        bad isStr o "reasoning_content" || bad isArr o "tool_calls" || bad isObj o "observation" ||
        bad isObj o "metrics" || bad isObj o "extra" || bad (fun j => (asInt? c j).isSome) o "llm_call_count" ||
        llm.any (· < 0) || bad isBool o "is_copied_context"),
     ("ATIF-STEP-009", c.has 7 && source == some "agent" && llm == some 0 &&
        (present o "metrics" || present o "reasoning_content")),
     ("ATIF-TC-005", interp.toolCallIdScope == .step && !ids.Nodup)]
  | .step, _ => [("ATIF-STEP-001", true)]
  | .toolCall, .obj o =>
    schema o ++
    [("ATIF-TC-001", missingOr isStr o "tool_call_id"),
     ("ATIF-TC-002", missingOr isStr o "function_name"),
     ("ATIF-TC-003", missingOr isObj o "arguments"),
     ("ATIF-TC-004", bad isObj o "extra")]
  | .toolCall, _ => [("ATIF-STEP-008", true)]
  | .observation, .obj o => schema o ++ [("ATIF-OBS-001", missingOr isArr o "results")]
  | .result, .obj o =>
    schema o ++
    [("ATIF-OBS-002", bad isStr o "source_call_id" || bad isArr o "subagent_trajectory_ref" || bad isObj o "extra"),
     ("ATIF-OBS-003", match str? o "source_call_id" with
        | some id => !n.callIds.contains id
        | none => false)]
  | .result, _ => [("ATIF-OBS-001", true)]
  | .content, v =>
    [(n.rule, !(isStr v || isArr v)),
     ("ATIF-SCHEMA-002", isArr v && !c.has 6)]
  | .part, .obj o =>
    match field o "type" with
    | some (.str "text") =>
      schema o ++
      [("ATIF-CP-002", missingOr isStr o "text"),
       ("ATIF-CP-003", present o "source")]
    | some (.str t) =>
      if t == "image" || t == "audio" then
        schema o ++
        [("ATIF-SCHEMA-002", t == "audio" && !c.has 8),
         ("ATIF-CP-002", present o "text"),
         ("ATIF-CP-003", missingOr isObj o "source")]
      else schema o ++ [("ATIF-CP-001", true)]
    | _ => schema o ++ [("ATIF-CP-001", true)]
  | .part, _ => [("ATIF-CP-001", true)]
  | .source, .obj o =>
    let audio := n.media == "audio"
    let (typeRule, pathRule) := if audio then ("ATIF-AUD-001", "ATIF-AUD-002") else ("ATIF-IMG-001", "ATIF-IMG-002")
    let mt := str? o "media_type"
    let crossed := mt.any fun t => if audio then looksImage t else looksAudio t
    schema o ++
    [("ATIF-CP-004", crossed),
     (typeRule, !crossed && match mt with
        | some t => if audio then !audioTypeOk c t else !imageTypes.contains t
        | none => true),
     (pathRule, missingOr isStr o "path"),
     ("ATIF-AUD-003", audio && bad isNum o "duration_sec"),
     ("ATIF-NUM-001", audio && interp.negatives != .allow && match field o "duration_sec" with
        | some (.num d) => negNum d
        | _ => false),
     ("ATIF-MEDIA-001", env.filesystem && match str? o "path" with
        | some p => !isUrl p && !env.fileExists p
        | none => false)]
  | .ref, .obj o =>
    schema o ++
    [("ATIF-REF-001", c.has 7 && absent o "trajectory_id" && absent o "trajectory_path"),
     ("ATIF-REF-002", !c.has 7 && absent o "session_id"),
     ("ATIF-REF-003", bad isStr o "trajectory_id" || bad isStr o "trajectory_path" || bad isStr o "session_id" ||
        bad isObj o "extra"),
     ("ATIF-REF-004", interp.rejectDanglingRefs && c.has 7 && absent o "trajectory_path" &&
        match str? o "trajectory_id" with
        | some id => !n.available.contains id
        | none => false)]
  | .ref, _ => [("ATIF-REF-003", true)]
  | .metrics, .obj o =>
    let counts := ["prompt_tokens", "completion_tokens", "cached_tokens"]
    let intArray (k : String) := bad (fun j => match j with
      | .arr xs => xs.all (fun x => (asInt? c x).isSome)
      | _ => false) o k
    schema o ++
    [("ATIF-MET-001", counts.any (bad (fun j => (asInt? c j).isSome) o) || bad isNum o "cost_usd" ||
        intArray "prompt_token_ids" || intArray "completion_token_ids" ||
        bad (fun j => match j with | .arr xs => xs.all isNum | _ => false) o "logprobs" || bad isObj o "extra"),
     ("ATIF-NUM-001", negativeCounts && counts.any (fun k => (int? c o k).any (· < 0)))]
  | .finalMetrics, .obj o =>
    let tokens := ["total_prompt_tokens", "total_completion_tokens", "total_cached_tokens"]
    schema o ++
    [("ATIF-FM-001", (tokens ++ ["total_steps"]).any (bad (fun j => (asInt? c j).isSome) o) ||
        bad isNum o "total_cost_usd" || bad isObj o "extra"),
     ("ATIF-NUM-001", (negativeCounts && tokens.any (fun k => (int? c o k).any (· < 0))) ||
        (interp.negatives != .allow && (int? c o "total_steps").any (· < 0)))]
  | _, _ => [] -- agents, observations, metrics and sources are only listed when they are objects

def violatedAt (interp : Interp) (env : Env) (n : Node) : List String :=
  (conditions interp env n).filterMap fun (r, b) => if b then some r else none

/-- The rules a document breaks, under `interp`, each once. A text that is not JSON breaks only
ATIF-JSON-001. -/
def violations (interp : Interp) (env : Env) : Except String Json → List String
  | .error _ => ["ATIF-JSON-001"]
  | .ok doc => ((nodes interp doc).flatMap (violatedAt interp env)).eraseDups

/-- A document is valid when it breaks no rule. -/
def Valid (interp : Interp) (env : Env) (doc : Except String Json) : Prop := violations interp env doc = []

/-- A document breaks rule `r`. -/
def Violates (interp : Interp) (env : Env) (doc : Except String Json) (r : String) : Prop :=
  r ∈ violations interp env doc

instance : Decidable (Valid i e d) := inferInstanceAs (Decidable (_ = _))
instance : Decidable (Violates i e d r) := inferInstanceAs (Decidable (_ ∈ _))

end Atif.V1.Rules
