import Atif.Json
import Atif.V2.Types
import Atif.V2.Schema
import Atif.V2.Rfc3339

/-!
# The ATIF v2.0 validator rules, as a specification

Every rule of `spec/v2.0/rules.json` as conditions on places in a document. This is what the v2
suite is proved sound against (`Atif.Soundness.V2`), and the oracle's checker (`Atif.V2.Check`)
is compared with it on every v2 case and on mutations of every v2 case (`atif-check-cases`).

It is written to be read against SPEC.md and the normative JSON Schemas, not to be fast or to
explain a failure. It does not import the checker. It shares with it only the generated schema
tables (`Atif.V2.Schema`, a mechanical copy of the JSON Schemas and `atif.proto`), the RFC 3339
grammar (`Atif.V2.Rfc3339`) and the JSON parser.

The document is read in four layers, each a section below:

1. **Framing**: the lines, and which of them are JSON objects.
2. **Places**: every value inside every record, with the type its schema declares, and every
   object with its schema definition. `valueRules` and `objectRules` say which rules one place
   breaks.
3. **Records**: line 1 (the `meta` header) and the record types allowed after it.
4. **Across records**: ordering, identity and lineage in trajectories documents; event identity
   and the consolidation algorithm (Phases 1 and 2) in events documents; the manifest.

`violations` collects the rules a document breaks, as a sorted list without repeats. Each fault
belongs to one rule; where two could claim it, the precedence is the one in `Atif.V2.Check`'s
header and `spec/v2.0/rules.json`, and the line that decides it says so.

Interpretations (`Interp2`, AMB-101 to AMB-110) are parameters, so the rules are stated under
every answer to the v2 open questions at once. Warnings (`duplicate-event-id` under AMB-106 =
warn, `chronology-inversion`) are not rules a document breaks, and are left out.
-/
namespace Atif.V2.Rules
open Atif

/-! ## Reading values -/

/-- How a document is read: the answers to the open questions, and whether names the reader does
not know are allowed (AMB-105 = lenient, on a document declaring `ATIF-v2.<n>`, `n > 0`). -/
structure Reading where
  i : Interp2
  lenient : Bool := false

def obj? : Json → Option Obj | .obj o => some o | _ => none
def str? : Json → Option String | .str s => some s | _ => none

/-- A field's value. An explicit `null` is a value (which no typed field accepts) under AMB-101 =
reject, and the same as an absent field under AMB-101 = absent. -/
def val (r : Reading) (o : Obj) (k : String) : Option Json :=
  match o.get? k with
  | some .null => if r.i.rejectNull then some .null else none
  | x => x

def has (r : Reading) (o : Obj) (k : String) : Bool := (val r o k).isSome
def strAt (r : Reading) (o : Obj) (k : String) : Option String := (val r o k).bind str?

/-- A field's raw string value (identifiers that rules compare, whatever AMB-101 says). -/
def rawStr (o : Obj) (k : String) : Option String := (o.get? k).bind str?
def rawObj (o : Obj) (k : String) : Option Obj := (o.get? k).bind obj?

def allDigits (s : String) : Bool := !s.isEmpty && s.all Char.isDigit

/-- The integer a JSON value stands for. A number with a fractional part stands for one only when
the part is zero and AMB-102 = accept; a decimal string only under AMB-103 = accept. -/
def int? (r : Reading) : Json → Option Int
  | .num n =>
    if n.exponent == 0 then some n.mantissa
    else if r.i.integralFloatIsInt && n.mantissa % ((10 ^ n.exponent : Nat) : Int) == 0 then
      some (n.mantissa / ((10 ^ n.exponent : Nat) : Int))
    else none
  | .str s =>
    if r.i.rejectIntStrings then none
    else
      let neg := s.startsWith "-"
      let ds := String.ofList (if neg then s.toList.drop 1 else s.toList)
      if !allDigits ds then none
      else ds.toNat?.map fun n => if neg then -(n : Int) else (n : Int)
  | _ => none

def intAt (r : Reading) (o : Obj) (k : String) : Option Int := (val r o k).bind (int? r)

/-- The wire range of an integer field (atif.proto): int32, or int64 when `wide`. -/
def inWireRange (wide : Bool) (v : Int) : Bool :=
  if wide then -(2 ^ 63 : Nat) ≤ v && v ≤ (2 ^ 63 - 1 : Nat)
  else -(2 ^ 31 : Nat) ≤ v && v ≤ (2 ^ 31 - 1 : Nat)

/-- `Sha256Urn`: `urn:sha256:` and 64 lowercase hex digits. -/
def isDigest (s : String) : Bool :=
  let cs := s.toList
  cs.take 11 == "urn:sha256:".toList && cs.length == 75 &&
    (cs.drop 11).all fun c => c.isDigit || ('a' ≤ c && c ≤ 'f')

/-- AMB-109 = rdns-or-uri (the only answer modelled), as `spec/v2.0/ambiguities.md` states it: two
or more dot-separated labels of letters, digits, `-` and `_`, starting with a letter; or a URI
scheme (a letter, then letters, digits, `+`, `-`, `.`), `:`, and at least one URI character. -/
def isNamespace (s : String) : Bool :=
  let cs := s.toList
  let labels := s.splitOn "."
  let rdns := labels.length ≥ 2 && cs.head?.any Char.isAlpha &&
    labels.all fun l => !l.isEmpty && l.all fun c => c.isAlphanum || c == '-' || c == '_'
  let scheme := cs.takeWhile (· != ':')
  let rest := cs.drop (scheme.length + 1)
  let uri := cs.contains ':' && scheme.head?.any Char.isAlpha &&
    scheme.all (fun c => c.isAlphanum || c == '+' || c == '-' || c == '.') &&
    !rest.isEmpty && rest.all fun c => c.isAlphanum || "-._~:/?#[]@!$&'()*+,;=%".toList.contains c
  rdns || uri

/-- `ATIF-v2.<minor>`, the minor a decimal number without leading zeros. -/
def minorVersion? (s : String) : Option Nat :=
  let cs := s.toList
  let m := cs.drop 8
  if cs.take 8 != "ATIF-v2.".toList || m.isEmpty || !m.all Char.isDigit || (m.length > 1 && m.head? == some '0')
  then none else (String.ofList m).toNat?

/-! ## Places

A place is a value with the type its schema declares, or an object with its schema definition.
`places` lists every place inside a value, depth first. -/

def defn? (name : String) : Option ObjSpec := objects.lookup name

/-- The payload keys of a content part; exactly one is set (ContentPart). -/
def payloadKeys : List String := ["text", "reasoning", "data", "source", "action_id"]

/-- The keys an object has that its definition does not list (unknown, or from a newer minor). -/
def hasUnlisted (s : ObjSpec) (o : Obj) : Bool := o.keys.any fun k => (s.fields.lookup k).isNone

/-- Keys the content-part rule decides alone: an `action` part inside `Action.output` breaks
`invalid-content-part` as a whole, so its `type` and `action_id` are not also judged as fields. -/
def decidedByUnion (r : Reading) (u : Option Union) (o : Obj) : List String :=
  match u with
  | some (.contentPart _ true) =>
    if has r o "action_id" || strAt r o "type" == some "action" then ["action_id", "type"] else []
  | _ => []

inductive Place where
  | value (ty : Ty) (j : Json)
  | object (name : String) (o : Obj)

mutual

partial def places (r : Reading) (ty : Ty) (j : Json) : List Place :=
  .value ty j :: match ty, j with
    | .arr item _, .arr xs => xs.toList.flatMap (places r item)
    | .ref name, .obj o => objectPlaces r name o
    | .modMap, .obj m => m.toList.flatMap fun (_, v) => places r (.ref "FieldModification") v
    | _, _ => []

partial def objectPlaces (r : Reading) (name : String) (o : Obj) : List Place :=
  match defn? name with
  | none => []
  | some s =>
    let decided := decidedByUnion r s.union o
    .object name o :: s.fields.flatMap fun (k, t) =>
      if decided.contains k then [] else match val r o k with
        | some v => places r t v
        | none => []

end

/-! ### Rules on one value -/

/-- The rules a value breaks against its declared type (the JSON Schema keywords). A value of
the wrong JSON type is `schema-violation` whatever the field; `unknown-enum-value` is a string
outside a closed vocabulary, `invalid-sha256-urn` a string that is not a digest, and
`integer-out-of-range` an integer outside its wire range (which takes it before `minimum`). -/
def valueRules (r : Reading) : Ty → Json → List String
  | _, .null => ["schema-violation"]
  | .str n, .str s => if s.length < n then ["schema-violation"] else []
  | .int lo hi wide, j =>
    match int? r j with
    | none => ["schema-violation"]
    | some v =>
      if !inWireRange wide v then ["integer-out-of-range"]
      else if lo.any (v < ·) || hi.any (v > ·) then ["schema-violation"] else []
  | .num lo, .num n =>
    if lo.any fun m => n.mantissa < m * ((10 ^ n.exponent : Nat) : Int) then ["schema-violation"] else []
  | .bool, .bool _ => []
  | .arr _ n, .arr xs => if xs.size < n then ["schema-violation"] else []
  | .ref _, .obj _ => []
  | .enum vs, .str s => if vs.contains s || r.lenient then [] else ["unknown-enum-value"]
  | .const v, .str s => if s == v then [] else ["schema-violation"]
  | .timestamp, .str s => if Rfc3339.valid s then [] else ["schema-violation"]
  | .sha256, .str s => if isDigest s then [] else ["invalid-sha256-urn"]
  | .jsonObj, .obj _ => []
  -- Extensions: keys are namespaces (AMB-109), values are objects.
  | .extensions, .obj m =>
    if m.toList.all fun (k, v) => isNamespace k && (obj? v).isSome then [] else ["schema-violation"]
  | .modMap, .obj _ => []
  | _, _ => ["schema-violation"]

/-! ### Rules on one object -/

/-- The canonical action variants are `Canonical*` definitions; a missing `type` or required
variant field there is `invalid-canonical-action` (registry: "missing required variant fields").
`CanonicalMcpProvenance` is a leaf value struct (SPEC.md, Extension Layers), not a variant. -/
def isCanonicalDefn (name : String) : Bool :=
  name.startsWith "Canonical" && name != "CanonicalMcpProvenance"

/-- The rule a missing required field breaks. Envelope identifiers (Record Envelope, identifier
rule 1) are `invalid-envelope-id`. -/
def missingRule (name k : String) : String :=
  if isCanonicalDefn name then "invalid-canonical-action"
  else if (k == "trajectory_id" && (name == "TrajectoryRecord" || name == "StepRecord")) ||
      (k == "session_id" && name == "SessionRecord") then "invalid-envelope-id"
  else "schema-violation"

/-- The part types each payload allows (ContentPart). -/
def typesFor : String → List String
  | "text" => ["text"] | "reasoning" => ["reasoning"] | "data" => ["data"]
  | "source" => ["image", "audio", "video", "document"] | "action_id" => ["action"]
  | _ => []

def partTypes : List String := ["text", "reasoning", "data", "image", "audio", "video", "document", "action"]

/-- AMB-104 = reject: a media part's `media_type` has its type's prefix; `document` is anything
that is not image, audio or video. -/
def mediaFitsType (t mt : String) : Bool :=
  let m := mt.toLower
  let img := m.startsWith "image/"; let aud := m.startsWith "audio/"; let vid := m.startsWith "video/"
  match t with
  | "image" => img | "audio" => aud | "video" => vid
  | "document" => !(img || aud || vid)
  | _ => true

def eventPayloadKeys : List String := ["session", "trajectory", "step", "action"]

/-- The rules of a JSON Schema union (decided by hand, as the schemas use `oneOf`). Under AMB-105
= lenient, a part, canonical action or event with no known payload but some unknown key carries
a payload from a newer minor version, and is accepted. -/
def unionRules (r : Reading) (s : ObjSpec) (name : String) (o : Obj) : List String :=
  match s.union with
  | none => []
  -- ContentPart: exactly one payload, matching `type`; `type` is required in trajectories
  -- documents; `Action.output` holds no action parts.
  | some (.contentPart typeRequired output) =>
    let ty := strAt r o "type"
    let ps := payloadKeys.filter (has r o)
    if output && (ps.contains "action_id" || ty == some "action") then ["invalid-content-part"]
    else if ps.isEmpty && r.lenient && hasUnlisted s o then []
    else match ps, ty with
      | [_], none => if typeRequired then ["invalid-content-part"] else []
      | [p], some t =>
        -- A type outside the vocabulary is `unknown-enum-value` (the field's own rule).
        if !partTypes.contains t then []
        else if !(typesFor p).contains t then ["invalid-content-part"]
        else if p == "source" && r.i.checkMediaPrefix then
          match (rawObj o "source").bind (rawStr · "media_type") with
          | some mt => if mediaFitsType t mt then [] else ["invalid-content-part"]
          | none => []
        else []
      | _, _ => ["invalid-content-part"]
  -- CanonicalAction: one semantic variant (or `mcp` alone, type `mcp_tool`), named by `type`;
  -- consolidated actions (CanonicalActionStrict) state `type`.
  | some .canonical =>
    let here := (canonicalTypes.filter (· != "mcp_tool")).filter (has r o)
    let ty := strAt r o "type"
    let active := match here with
      | [v] => some v
      | [] => if has r o "mcp" then some "mcp_tool" else none
      | _ => none
    if here.length > 1 then ["invalid-canonical-action"]
    else match active, ty with
      | none, _ => if r.lenient && hasUnlisted s o then [] else ["invalid-canonical-action"]
      | some _, none => if name == "CanonicalActionStrict" then ["invalid-canonical-action"] else []
      | some v, some t => if canonicalTypes.contains t && t != v then ["invalid-canonical-action"] else []
  -- TrajectoryEvent: one payload, or a standalone branch, or a branch with a step.
  | some .event =>
    let ps := eventPayloadKeys.filter (has r o)
    let branch := has r o "branch"
    if ps.length > 1 then ["schema-violation"]
    else if ps.isEmpty && !branch then
      if r.lenient && hasUnlisted s o then [] else ["schema-violation"]
    else if branch && ps.any (· != "step") then ["invalid-branch"]
    else []
  -- EventRecord (identifier rule 1): session events carry session_id and no trajectory_id, all
  -- other events carry trajectory_id.
  | some .eventRecord =>
    let session := (rawObj o "event").any (has r · "session")
    if session then
      (if has r o "session_id" then [] else ["invalid-envelope-id"]) ++
      (if has r o "trajectory_id" then ["invalid-envelope-id"] else [])
    else if has r o "trajectory_id" then [] else ["invalid-envelope-id"]
  -- BlobReference, MediaSource: `digest` or `uri`.
  | some .blob => if has r o "digest" || has r o "uri" then [] else ["schema-violation"]

/-- Inclusive token accounting (SPEC.md, Inclusive Token Accounting): input covers cache reads and
writes, output covers reasoning. -/
def tokenRule (r : Reading) (o : Obj) (inp out cr cw rs : String) : List String :=
  let inputShort := match intAt r o inp with
    | some i => (has r o cr || has r o cw) && i < (intAt r o cr).getD 0 + (intAt r o cw).getD 0
    | none => false
  let outputShort := match intAt r o out, intAt r o rs with
    | some x, some y => x < y
    | _, _ => false
  if inputShort || outputShort then ["non-inclusive-tokens"] else []

/-- The `action_id`s of the objects in an `actions` array. -/
def actionIds (o : Obj) : List String :=
  match o.get? "actions" with
  | some (.arr as) => as.toList.filterMap fun a => (obj? a).bind (rawStr · "action_id")
  | _ => []

/-- An action marker: a content part whose only payload is `action_id`. -/
def markerOf (p : Json) : Option String :=
  (obj? p).bind fun m =>
    if payloadKeys.any (fun k => k != "action_id" && m.contains k) then none else rawStr m "action_id"

def hasRepeat : List String → Bool
  | [] => false
  | x :: xs => xs.contains x || hasRepeat xs

/-- Rules on one object beyond its schema keywords. -/
def objectExtraRules (r : Reading) (name : String) (o : Obj) : List String :=
  -- Inclusive token accounting.
  (match name with
    | "StepMetrics" | "GranularTokenUsage" =>
      tokenRule r o "input_tokens" "output_tokens" "cache_read_tokens" "cache_write_tokens" "reasoning_tokens"
    | "FinalMetrics" =>
      tokenRule r o "total_input_tokens" "total_output_tokens" "total_cache_read_tokens"
        "total_cache_write_tokens" "total_reasoning_tokens"
    | _ => []) ++
  -- ExtensionPayload.namespace is a namespace (AMB-109).
  (if name == "ExtensionPayload" then
    match val r o "namespace" with
    | some (.str ns) => if ns.isEmpty || isNamespace ns then [] else ["schema-violation"]
    | _ => []
   else []) ++
  -- Transitive Lineage: a root trajectory has depth 0 and no ancestors.
  (if name == "Trajectory" && !has r o "parent_trajectory_id" then
    if (intAt r o "trajectory_depth").any (· != 0) ||
        (match val r o "ancestor_trajectory_ids" with | some (.arr a) => !a.isEmpty | _ => false)
    then ["schema-violation"] else []
   else []) ++
  -- In a trajectories document, an action marker names an action of its own step.
  (if name == "Step" then
    let ids := match val r o "actions" with
      | some (.arr as) => as.toList.filterMap fun a => (obj? a).bind (rawStr · "action_id")
      | _ => []
    let unresolved := match val r o "content" with
      | some (.arr ps) => ps.toList.any fun p =>
          match obj? p with
          | some m =>
            !payloadKeys.any (fun k => k != "action_id" && has r m k) &&
              (match val r m "action_id" with | some (.str a) => !ids.contains a | _ => false)
          | none => false
      | _ => false
    if unresolved then ["unresolved-action-ref"] else []
   else []) ++
  -- Execution Environments: with several environments each has a name, and names are keys
  -- (AMB-108).
  (match val r o "environments" with
    | some (.arr envs) =>
      if envs.size > 1 then
        let es := envs.toList.filterMap obj?
        let unnamed := es.any fun e => !has r e "name"
        let names := es.filterMap fun e => match val r e "name" with | some (.str n) => some n | _ => none
        if unnamed || (r.i.rejectDuplicateEnvNames && hasRepeat names) then ["invalid-environment-name"] else []
      else []
    | _ => []) ++
  -- An action_id is declared once in one actions[] array.
  (if (name == "Step" || name == "StepEvent") && (match val r o "actions" with | some (.arr _) => true | _ => false)
      && hasRepeat (actionIds o) then ["duplicate-action-id"] else [])

/-- The rules one object breaks: unknown fields (unless lenient), missing required fields,
dependent requirements (all of them token totals: `non-inclusive-tokens`), its union, and the
rules beyond its schema. -/
def objectRules (r : Reading) (name : String) (o : Obj) : List String :=
  match defn? name with
  | none => []
  | some s =>
    let decided := decidedByUnion r s.union o
    let unionKeys := match s.union with
      | some (.contentPart _ _) | some .canonical => ["type"]
      | _ => []
    (if !r.lenient && o.keys.any (fun k => !decided.contains k && (s.fields.lookup k).isNone)
     then ["unknown-field"] else []) ++
    ((s.required.filter fun k => !unionKeys.contains k && !has r o k).map (missingRule name)) ++
    (if (o.keys.filter (has r o)).length < s.minProps then ["schema-violation"] else []) ++
    (if s.depReq.any (fun (a, b) => has r o a && !has r o b) then ["non-inclusive-tokens"] else []) ++
    unionRules r s name o ++ objectExtraRules r name o

def placeRules (r : Reading) : Place → List String
  | .value ty j => valueRules r ty j
  | .object name o => objectRules r name o

/-- The rules broken anywhere inside a value of a declared type. -/
def schemaRules (r : Reading) (ty : Ty) (j : Json) : List String :=
  (places r ty j).flatMap (placeRules r)

/-! ## Framing and records -/

/-- The lines that are not blank, numbered from 1, with a trailing CR removed. -/
def contentLines (text : String) : List (Nat × String) :=
  ((text.splitOn "\n").zipIdx.map fun (l, i) =>
    (i + 1, if l.endsWith "\r" then String.ofList l.toList.dropLast else l)).filter
    fun (_, l) => !l.all Char.isWhitespace

/-- A body record: its line, `type`, and object. -/
structure Rec where
  line : Nat
  kind : String
  obj : Obj

def recordDefn : String → String
  | "event" => "EventRecord" | "session" => "SessionRecord" | "trajectory" => "TrajectoryRecord"
  | "step" => "StepRecord" | _ => "ExtensionRecord"

def recordTypes : List String := ["meta", "event", "session", "trajectory", "step", "extension"]

/-- Document Types: the body records each document type allows. -/
def allowedIn : Option String → List String
  | some "events" => ["event", "extension"]
  | some "trajectories" => ["session", "trajectory", "step", "extension"]
  | _ => recordTypes

/-- What line 1, the `meta` record, establishes. -/
structure Header where
  rules : List String := []
  docType : Option String := none
  lenient : Bool := false
  manifest : Option Obj := none

/-- Document Header: line 1 is `type: "meta"`, with `schema_version` `ATIF-v2.<minor>` and
`document_type` `events` or `trajectories`; the rest of `DocumentMeta` follows its schema;
`manifest` is for trajectories documents. -/
def header (i : Interp2) (j : Json) : Header :=
  match obj? j with
  | none => { rules := ["invalid-document-framing"] }
  | some o =>
    if rawStr o "type" != some "meta" then { rules := ["invalid-meta-header"] }
    else match rawObj o "meta" with
    | none => { rules := schemaRules { i } (.ref "MetaRecord") j }
    | some m =>
      let minor := (rawStr m "schema_version").bind minorVersion?
      let lenient := minor.any (· > 0) && i.lenientNewerMinor
      let r : Reading := { i, lenient }
      let versionRules := if minor.isSome then [] else ["invalid-schema-version"]
      let (docType, typeRules) := match m.get? "document_type" with
        | some (.str d) =>
          if d == "events" || d == "trajectories" then (some d, []) else (none, ["unknown-enum-value"])
        | _ => (none, ["schema-violation"])
      let metaSpec := (defn? "DocumentMeta").getD {fields := []}
      let rest := metaSpec.fields.filter fun (k, _) => k != "schema_version" && k != "document_type"
      let restRules :=
        (if !lenient && m.keys.any (fun k => (metaSpec.fields.lookup k).isNone) then ["unknown-field"] else []) ++
        rest.flatMap fun (k, t) => match val r m k with
          | some v => schemaRules r t v
          | none => []
      let recordRules := if !lenient && o.keys.any (fun k => k != "type" && k != "meta") then ["unknown-field"] else []
      let manifest := rawObj m "manifest"
      let manifestRules := if manifest.isSome && docType == some "events" then ["schema-violation"] else []
      { rules := versionRules ++ typeRules ++ restRules ++ recordRules ++ manifestRules,
        docType, lenient, manifest }

/-- Record Envelope and Document Types: a body record has a known string `type` allowed in the
document type (an unknown one is accepted when lenient), is not a second `meta`, and follows its
record's schema. Returns the rules, and the record when it is checked further. -/
def bodyRecord (r : Reading) (docType : Option String) (n : Nat) (j : Json) : List String × Option Rec :=
  match obj? j with
  | none => (["invalid-document-framing"], none)
  | some o =>
    match rawStr o "type" with
    | none => (["schema-violation"], none)
    | some "meta" => (["invalid-meta-header"], none)
    | some k =>
      if !recordTypes.contains k then (if r.lenient then [] else ["invalid-record-type"], none)
      else if !(allowedIn docType).contains k then (["invalid-record-type"], none)
      else (schemaRules r (.ref (recordDefn k)) j, some { line := n, kind := k, obj := o })

/-! ## Trajectories documents: across records -/

def payloadOf (rec : Rec) : Obj := (rawObj rec.obj rec.kind).getD {}

def ofKind (recs : List Rec) (k : String) : List Rec := recs.filter (·.kind == k)

/-- The records of a kind whose identifier (`key`, null read per AMB-101) no earlier record of the
kind has: the ones that define their session or trajectory. -/
def firsts (r : Reading) (recs : List Rec) (k key : String) : List Rec :=
  (ofKind recs k).foldl (init := []) fun acc x =>
    match strAt r x.obj key with
    | some id => if acc.any (fun y => strAt r y.obj key == some id) then acc else acc ++ [x]
    | none => acc

/-- Identifier rules 2 and 4: a session or trajectory id is used by one record. -/
def duplicateIds (r : Reading) (recs : List Rec) : List String :=
  let dup (k key : String) := (ofKind recs k).length >
    (firsts r recs k key).length + ((ofKind recs k).filter (strAt r ·.obj key |>.isNone)).length
  if dup "session" "session_id" || dup "trajectory" "trajectory_id" then ["duplicate-record-id"] else []

/-- Record Ordering 3: a session record precedes the trajectory records carrying its id. -/
def sessionOrder (r : Reading) (recs : List Rec) : List String :=
  let trajs := firsts r recs "trajectory" "trajectory_id"
  let late := (firsts r recs "session" "session_id").any fun s =>
    trajs.any fun t => t.line < s.line && strAt r t.obj "session_id" == strAt r s.obj "session_id"
  if late then ["session-after-trajectory"] else []

/-- The trajectory record defining an id, if any. -/
def trajRecord (r : Reading) (recs : List Rec) (t : String) : Option Rec :=
  (firsts r recs "trajectory" "trajectory_id").find? (strAt r ·.obj "trajectory_id" == some t)

def body (_ : Reading) (t : Rec) : Obj := payloadOf t
def excluded (r : Reading) (t : Rec) : Bool := val r (body r t) "parent_steps_excluded" == some (.bool true)
def parentOf (r : Reading) (t : Rec) : Option String := strAt r (body r t) "parent_trajectory_id"

/-- Record Ordering 5: Delta Mode needs the parent's trajectory record earlier in the file. -/
def deltaParent (r : Reading) (recs : List Rec) : List String :=
  let bad := (firsts r recs "trajectory" "trajectory_id").any fun t =>
    excluded r t && match parentOf r t with
      | none => true
      | some p => !(trajRecord r recs p).any (·.line < t.line)
  if bad then ["missing-delta-parent"] else []

/-- The step records of a trajectory, in file order. -/
def stepsOf (r : Reading) (recs : List Rec) (t : String) : List Rec :=
  (ofKind recs "step").filter (strAt r ·.obj "trajectory_id" == some t)

/-- Record Ordering 4: a trajectory record precedes its steps (AMB-110: and a step's trajectory
has a record in the file). Identifier rule 5: a step's session_id matches its trajectory's. -/
def stepPlacement (r : Reading) (recs : List Rec) : List String :=
  let steps := ofKind recs "step"
  let misplaced := steps.any fun s => match strAt r s.obj "trajectory_id" with
    | none => false
    | some t => match trajRecord r recs t with
      | none => r.i.rejectOrphanSteps
      | some tr => tr.line > s.line
  let mismatched := steps.any fun s => match strAt r s.obj "trajectory_id", strAt r s.obj "session_id" with
    | some t, some sid => (trajRecord r recs t).any fun tr => strAt r tr.obj "session_id" != some sid
    | _, _ => false
  (if misplaced then ["step-before-trajectory"] else []) ++ (if mismatched then ["invalid-envelope-id"] else [])

/-- Identifier: an action_id is declared once in its trajectory (a later step repeating an id
declared by an earlier step of the same trajectory). -/
def actionIdsAcrossSteps (r : Reading) (recs : List Rec) : List String :=
  let steps := (ofKind recs "step").filterMap fun s => (strAt r s.obj "trajectory_id").map (s, ·)
  let declared (s : Rec) : List String :=
    match val r (payloadOf s) "actions" with
    | some (.arr _) => actionIds (payloadOf s)
    | _ => []
  let repeated := steps.any fun (s, t) =>
    (declared s).any fun a => steps.any fun (s', t') => t' == t && s'.line < s.line && (declared s').contains a
  if repeated then ["duplicate-action-id"] else []

/-- Record Ordering 6 and `step_count`: a trajectory's steps run contiguously from `first_step_id`;
`step_count` counts its step records, and `first_step_id` is omitted when it is 0.
`first_step_id` is derived, so it may be absent: a Delta child then starts at its first step
(the prefix it omits is the parent's), and any other trajectory at 1.
In Delta Mode the parent chain supplies the omitted prefix: the steps before the child's first
step (a step-free child: before `first_step_id`, or else up to its `parent_step_id`). The parent
supplies up to its last step (a step-free Delta parent, up to its own `parent_step_id`). -/
def stepNumbering (r : Reading) (recs : List Rec) : List String :=
  let trajs := firsts r recs "trajectory" "trajectory_id"
  let idOf (t : Rec) := (strAt r t.obj "trajectory_id").getD ""
  let ids (t : Rec) : List Int := (stepsOf r recs (idOf t)).filterMap fun s => intAt r (payloadOf s) "step_id"
  let declared (t : Rec) : Option Int := intAt r (body r t) "first_step_id"
  let first (t : Rec) : Int :=
    (declared t).getD (if excluded r t then ((ids t).head?).getD 1 else 1)
  let prefixEnd (t : Rec) : Int := match (ids t).head?, declared t with
    | some s, _ => s - 1
    | none, some f => f - 1
    | none, none => (intAt r (body r t) "parent_step_id").getD 0
  let contiguous (start : Int) : List Int → Bool
    | [] => true
    | x :: xs => x == start && (xs.zip (x :: xs)).all fun (b, a) => b == a + 1
  let gap := trajs.any fun t => !contiguous (first t) (ids t)
  let supplied (p : Rec) : Int := match (ids p).getLast? with
    | some s => s
    | none => if excluded r p then (intAt r (body r p) "parent_step_id").getD 0 else 0
  let uncovered := trajs.any fun t =>
    excluded r t && match parentOf r t with
      | some p => match trajRecord r recs p with
        | some pr => pr.line < t.line && supplied pr < prefixEnd t
        | none => false
      | none => false
  let count := trajs.any fun t => match intAt r (body r t) "step_count" with
    | some sc => sc != (stepsOf r recs (idOf t)).length || (sc == 0 && (intAt r (body r t) "first_step_id").isSome)
    | none => false
  (if gap || uncovered then ["non-contiguous-step-id"] else []) ++ (if count then ["step-count-mismatch"] else [])

/-- Lineage: no trajectory is its own ancestor (following parent_trajectory_id through the
trajectory records of the file). -/
def lineage (r : Reading) (recs : List Rec) : List String :=
  let trajs := firsts r recs "trajectory" "trajectory_id"
  let parent (t : String) : Option String := (trajRecord r recs t).bind (parentOf r)
  let rec ancestors (fuel : Nat) (t : String) : List String :=
    match fuel, parent t with
    | 0, _ => []
    | _, none => []
    | f + 1, some p => p :: ancestors f p
  let cyclic := trajs.any fun t => match strAt r t.obj "trajectory_id" with
    | some id => (ancestors (trajs.length + 1) id).contains id
    | none => false
  if cyclic then ["lineage-cycle"] else []

/-- Manifest fields agree with the body: numbers by value, objects on the fields the manifest
gives, arrays element by element. -/
partial def agrees : Json → Json → Bool
  | .obj m, .obj b => m.toList.all fun (k, v) => (b.get? k).any (agrees v)
  | .arr m, .arr b => m.size == b.size && (m.toList.zip b.toList).all fun (x, y) => agrees x y
  | .num m, .num b =>
    m.mantissa * ((10 ^ b.exponent : Nat) : Int) == b.mantissa * ((10 ^ m.exponent : Nat) : Int)
  | m, b => m == b

def catalogs : List String := ["system_instructions", "tools", "skills", "mcp_servers", "subagents"]

/-- Document Header and Manifest: every populated manifest field agrees with the body record it
previews, and every entry has one (`manifest-mismatch`); entries do not inline large catalogs
(`manifest-inline-catalog`). -/
def manifestRules (r : Reading) (recs : List Rec) (m : Obj) : List String :=
  let find (kind key id : String) : Option Obj :=
    ((ofKind recs kind).find? (rawStr ·.obj key == some id)).map (·.obj)
  let entries (k : String) : List Obj := match val r m k with
    | some (.arr es) => es.toList.filterMap obj?
    | _ => []
  let fieldsAgree (e b : Obj) (k : String) : Bool :=
    let me := (rawObj e k).getD {}
    let be := (rawObj b k).getD {}
    me.toList.all fun (f, v) => (be.get? f).any (agrees v)
  let trajMismatch := (entries "trajectories").any fun e => match rawStr e "trajectory_id" with
    | none => false
    | some id => match find "trajectory" "trajectory_id" id with
      | none => true
      | some b => (e.get? "session_id").any (fun s => b.get? "session_id" != some s) || !fieldsAgree e b "trajectory"
  let sessMismatch := (entries "sessions").any fun e => match rawStr e "session_id" with
    | none => false
    | some id => match find "session" "session_id" id with
      | none => true
      | some b => !fieldsAgree e b "session"
  let inline := (entries "trajectories").any fun e =>
    ((rawObj e "trajectory").bind (rawObj · "agent")).any fun ag => catalogs.any ag.contains
  (if trajMismatch || sessMismatch then ["manifest-mismatch"] else []) ++
  (if inline then ["manifest-inline-catalog"] else [])

def trajectoriesRules (r : Reading) (recs : List Rec) (manifest : Option Obj) : List String :=
  duplicateIds r recs ++ sessionOrder r recs ++ deltaParent r recs ++ stepPlacement r recs ++
  actionIdsAcrossSteps r recs ++ stepNumbering r recs ++ lineage r recs ++
  (manifest.map (manifestRules r recs)).getD []

/-! ## Events documents: across records

Streaming and Branching Rules, and the Stream Consolidation Algorithm, Phases 1 and 2, as far as
the validation rules need them: which step each event folds into. -/

/-- A `step` or `action` event, or a standalone `branch`, of one trajectory. -/
structure Event where
  id : String
  kind : String
  ev : Obj

def Event.payload (e : Event) : Obj := (rawObj e.ev e.kind).getD {}
def Event.responseId (e : Event) : Option String := rawStr e.ev "response_id"

/-- The action ids a step event declares (`step.actions[].action_id`). -/
def Event.declares (e : Event) : List String := if e.kind == "step" then actionIds e.payload else []

/-- The action markers in a step event's content. -/
def Event.markers (e : Event) : List String :=
  if e.kind != "step" then [] else match e.payload.get? "content" with
    | some (.arr ps) => ps.toList.filterMap markerOf
    | _ => []

/-- Phase 1 state for one trajectory: the head, predecessor links, standalone-branch aliases,
displaced tips in order, and the event declaring each action id. -/
structure P1 where
  head : Option String := none
  prev : List (String × Option String) := []
  alias : List (String × Option String) := []
  tips : List String := []
  decl : List (String × String) := []
  unknownTarget : Bool := false

/-- The chain of events from the root to `leaf`. -/
def chainTo (prev : List (String × Option String)) (leaf : Option String) : List String :=
  let rec go (fuel : Nat) (cur : Option String) (acc : List String) : List String :=
    match fuel, cur with
    | 0, _ | _, none => acc
    | f + 1, some x => go f ((prev.lookup x).getD none) (x :: acc)
  go (prev.length + 1) leaf []

/-- Phase 1, step 1, for one event. -/
def phase1Step (s : P1) (e : Event) : P1 :=
  -- Branch jump (standalone, or paired with a step; with other payloads it is ignored). An
  -- unknown after_event_id breaks Streaming rule 5, and consolidators fall back to linear.
  let s := match rawObj e.ev "branch" with
    | some b =>
      if e.kind == "branch" || e.kind == "step" then
        let target : Option (Option String) := match rawStr b "after_event_id" with
          | none => some none
          | some a => if (s.prev.lookup a).isSome then some (some a) else s.alias.lookup a
        match target with
        | none => { s with unknownTarget := true }
        | some t =>
          { s with head := t, tips := if s.head.isSome && s.head != t then s.tips ++ [s.head.get!] else s.tips }
      else s
    | none => s
  match e.kind with
  | "branch" => { s with alias := (e.id, s.head) :: s.alias }
  | "step" =>
    { s with prev := (e.id, s.head) :: s.prev, head := some e.id,
             decl := s.decl ++ (e.declares.filter fun a => (s.decl.lookup a).isNone).map (·, e.id) }
  | _ =>
    let a := (rawStr e.payload "action_id").getD ""
    match s.decl.lookup a with
    | none => { s with prev := (e.id, s.head) :: s.prev, head := some e.id, decl := s.decl ++ [(a, e.id)] }
    | some d =>
      -- An update to an action declared on a displaced branch goes to that branch's tip.
      let onHead := (chainTo s.prev s.head).contains d
      match (if onHead then none else s.tips.find? fun t => (chainTo s.prev (some t)).contains d) with
      | some t => { s with prev := (e.id, some t) :: s.prev, tips := s.tips.map fun x => if x == t then e.id else x }
      | none => { s with prev := (e.id, s.head) :: s.prev, head := some e.id }

/-- Phase 1, steps 2 and 3: the trunk and each displaced branch, as the events from the root to
the leaf (Phase 2 folds a branch from the state after its fork event, which is the same as
folding its whole chain). -/
def linearize (evs : List Event) : P1 × List (List Event) :=
  let s := evs.foldl phase1Step {}
  let byId (x : String) := evs.find? (·.id == x)
  (s, (s.head.toList ++ s.tips).map fun leaf => (chainTo s.prev (some leaf)).filterMap byId)

/-- A logical step during Phase 2. -/
structure Turn where
  source : String
  responseId : Option String := none
  stopped : Bool := false
  compaction : Option Obj := none
  declared : List String := []
  markers : List String := []

/-- Phase 2 state: steps so far, the current step and the turn state, the action index and the
response index. -/
structure P2 where
  turns : Array Turn := #[]
  current : Option Nat := none
  generating : Bool := false
  owner : List (String × Nat) := []
  byResponse : List (String × Nat) := []
  lastAgent : Option Nat := none
  duplicate : Bool := false

/-- R3: a `system` compaction boundary is coalesced with an immediately following summary-only
compaction event (no event or step range, the same `boundary` when both give one). -/
def coalescesCompaction (prev : Turn) (e : Event) (source : String) : Bool :=
  match prev.compaction, rawObj e.payload "compaction" with
  | some pc, some ic =>
    prev.source == "system" && source == "system" && (pc.get? "summary").isNone && (ic.get? "summary").isSome &&
      ["event_id_start", "event_id_end", "step_id_start", "step_id_end"].all (fun k => (ic.get? k).isNone) &&
      !(match rawStr ic "boundary", rawStr pc "boundary" with
        | some a, some b => a != b
        | _, _ => false)
  | _, _ => false

/-- R9: an agent step event with only `metrics` and/or `stop_reason`. -/
def lateMetricsOnly (e : Event) : Bool :=
  let ks := e.payload.keys.filter (· != "source")
  e.kind == "step" && !ks.isEmpty && ks.all fun k => k == "metrics" || k == "stop_reason"

/-- Merge an event into step `k`. -/
def merge (s : P2) (k : Nat) (e : Event) : P2 :=
  let s := match e.responseId with
    | some rid =>
      if (s.byResponse.lookup rid).isSome then s
      else { s with byResponse := (rid, k) :: s.byResponse,
                    turns := s.turns.modify k fun t => if t.responseId.isNone then { t with responseId := some rid } else t }
    | none => s
  if e.kind == "action" then
    let a := (rawStr e.payload "action_id").getD ""
    { s with owner := (a, k) :: s.owner, turns := s.turns.modify k fun t => { t with declared := a :: t.declared } }
  else
    let s := if e.payload.contains "stop_reason" then { s with turns := s.turns.modify k fun t => { t with stopped := true } } else s
    let s := e.declares.foldl (init := s) fun s a =>
      match s.owner.lookup a with
      | some k' => { s with duplicate := s.duplicate || k' != k, turns := s.turns.modify k fun t => { t with declared := a :: t.declared } }
      | none => { s with owner := (a, k) :: s.owner, turns := s.turns.modify k fun t => { t with declared := a :: t.declared } }
    { s with turns := s.turns.modify k fun t => { t with markers := t.markers ++ e.markers } }

/-- Phase 2: the turn state machine, rules in precedence order R2, R3/R4, R5, R9, R6–R10. -/
def phase2Step (s : P2) (e : Event) : P2 :=
  let aid := if e.kind == "action" then (rawStr e.payload "action_id").getD "" else ""
  -- R2: an update to an action already in the index (OBSERVED when it is the current step's).
  if e.kind == "action" && (s.owner.lookup aid).isSome then
    if s.owner.lookup aid == s.current then { s with generating := false } else s
  else
    let source := if e.kind == "action" then "agent" else (rawStr e.payload "source").getD "agent"
    -- R3/R4: a user or system step closes the current step and is its own step.
    if source == "user" || source == "system" then
      match s.turns.back? with
      | some last =>
        if coalescesCompaction last e source then
          merge { s with current := none, generating := false } (s.turns.size - 1) e
        else
          let s := { s with turns := s.turns.push { source, compaction := rawObj e.payload "compaction" },
                            current := none, generating := false }
          merge s (s.turns.size - 1) e
      | none =>
        let s := { s with turns := s.turns.push { source, compaction := rawObj e.payload "compaction" },
                          current := none, generating := false }
        merge s (s.turns.size - 1) e
    -- R5: a response_id already folded into a step.
    else match e.responseId.bind (s.byResponse.lookup ·) with
    | some k => merge s k e
    | none =>
      -- R9: late metrics or stop_reason, onto the current or most recent agent step.
      if lateMetricsOnly e then
        match s.current <|> s.lastAgent with
        | none => s
        | some k =>
          let s := if e.payload.contains "stop_reason" then { s with turns := s.turns.modify k fun t => { t with stopped := true } } else s
          match e.responseId with
          | some rid => if (s.byResponse.lookup rid).isSome then s else { s with byResponse := (rid, k) :: s.byResponse }
          | none => s
      else
        -- R7: coalesce into the current generating step; else R6/R8/R10: open a new agent step.
        let coalesce := match s.current with
          | some k => s.generating && match s.turns[k]? with
            | some t => (e.responseId.isSome && e.responseId == t.responseId) || (e.responseId.isNone && !t.stopped)
            | none => false
          | none => false
        if coalesce then merge s s.current.get! e
        else
          let s := { s with turns := s.turns.push { source := "agent" } }
          let k := s.turns.size - 1
          merge { s with current := some k, generating := true, lastAgent := some k } k e

/-- The rules Phase 2 shows broken on one chain: an action id declared by two steps, and action
markers that do not resolve in their step (or, under AMB-107 = trajectory, in the chain). -/
def chainRules (r : Reading) (chain : List Event) : List String :=
  let s := chain.foldl phase2Step {}
  let all := s.turns.toList.flatMap (·.declared)
  let unresolved := s.turns.toList.any fun t =>
    t.markers.any fun a => !(if r.i.stepScopedActionRefs then t.declared.contains a else all.contains a)
  (if s.duplicate then ["duplicate-action-id"] else []) ++ (if unresolved then ["unresolved-action-ref"] else [])

/-- Event Records: `seq` never decreases across the events that set it (`schema-violation`); an
event_id is unique in its trajectory (or session, for session events), `duplicate-event-id`
under AMB-106 = reject (repeats are dropped before consolidation, first seen wins); and the
consolidation rules on each trajectory's events. -/
def eventsRules (r : Reading) (recs : List Rec) : List String :=
  let evs := (ofKind recs "event").filterMap fun x => (rawObj x.obj "event").map (x, ·)
  let seqs := evs.filterMap fun (_, ev) => intAt r ev "seq"
  let seqDown := (seqs.zip (seqs.drop 1)).any fun (a, b) => b < a
  -- Identity: (scope, event_id).
  let keyed := evs.filterMap fun (x, ev) =>
    let session := has r ev "session"
    let scope := if session then rawStr x.obj "session_id" else rawStr x.obj "trajectory_id"
    match rawStr ev "event_id", scope with
    | some id, some sc => some ((session, sc, id), x, ev)
    | _, _ => none
  let unique := keyed.foldl (init := ([] : List ((Bool × String × String) × Rec × Obj))) fun acc k =>
    if acc.any (·.1 == k.1) then acc else acc ++ [k]
  let repeated := unique.length < keyed.length
  -- Each trajectory's step, action and branch events (trajectory patches are off `prev`).
  let events := unique.filterMap fun ((session, sc, id), _, ev) =>
    if session then none
    else
      let kind := if has r ev "step" then "step" else if has r ev "action" then "action"
        else if has r ev "trajectory" then "trajectory" else if has r ev "branch" then "branch" else ""
      if kind == "" || kind == "trajectory" then none else some (sc, { id, kind, ev : Event })
  let trajIds := events.foldl (init := ([] : List String)) fun acc (t, _) => if acc.contains t then acc else acc ++ [t]
  let consolidation := trajIds.flatMap fun t =>
    let (p1, chains) := linearize ((events.filter (·.1 == t)).map (·.2))
    (if p1.unknownTarget then ["invalid-branch"] else []) ++ chains.flatMap (chainRules r)
  (if seqDown then ["schema-violation"] else []) ++
  (if repeated && r.i.rejectDuplicateEvents then ["duplicate-event-id"] else []) ++
  consolidation

/-! ## The document -/

/-- The rules a v2 document breaks under `i`: sorted, each once. -/
def violations (i : Interp2) (text : String) : List String :=
  let found : List String :=
    let ls := contentLines text
    if ls.isEmpty then ["invalid-document-framing"]
    else
      let parsed := ls.map fun (n, l) => (n, Json.parse l)
      let bad := parsed.filter fun (_, p) => !p.isOk
      -- A pretty-printed document (one JSON value over several lines) is a framing fault alone.
      if (Json.parse text).isOk && !bad.isEmpty then ["invalid-document-framing"]
      else
        let records := parsed.filterMap fun (n, p) => match p with | .ok j => some (n, j) | .error _ => none
        let firstLine := ls.head!.1
        let h : Header := match records.find? (·.1 == firstLine) with
          | some (_, j) => header i j
          | none => {}
        let r : Reading := { i, lenient := h.lenient }
        let body := (records.filter (·.1 != firstLine)).map fun (n, j) => bodyRecord r h.docType n j
        let recs := body.filterMap (·.2)
        bad.map (fun _ => "invalid-json") ++ h.rules ++ body.flatMap (·.1) ++
          match h.docType with
          | some "trajectories" => trajectoriesRules r recs h.manifest
          | some "events" => eventsRules r recs
          | _ => []
  (found.eraseDups).mergeSort (· ≤ ·)

end Atif.V2.Rules
