import Atif.Json
import Atif.Interp
import Atif.Validate

/-!
# The oracle's side of the adapter protocol

`protocol/adapter-protocol.md`: one request in, one response out. `atif-lean` (`Main.lean`) runs
it over stdin and stdout; the runner links this library and calls `atif_oracle_handle` in-process.
-/
namespace Atif.Adapter
open Atif

def isUrl (p : String) : Bool :=
  let lower := p.toLower
  (lower.splitOn "://").length > 1 || lower.startsWith "data:"

def readDoc (path : System.FilePath) : IO (Except String (System.FilePath × Json)) := do
  let file ← if ← path.isDir then pure (path / "trajectory.json") else pure path
  let text ← IO.FS.readFile file
  return (Json.parse text).map (fun j => (file, j))

/-- The violations and warnings for a document read by `readDoc` (`file` locates its media files). -/
def check (interp : Interp) (doc : Except String (System.FilePath × Json)) (filesystem : Bool) :
    IO (Array Violation × Array Violation) := do
  match doc with
  | .error e => return (#[⟨"ATIF-JSON-001", "", s!"not valid JSON: {e}"⟩], #[])
  | .ok (file, j) =>
    let (_, out) := (validateTrajectory interp [] "" false j).run {}
    let mut violations := out.violations
    if filesystem then
      let dir := file.parent.getD "."
      for m in out.media do
        if !isUrl m.path then
          let p : System.FilePath := m.path
          let full := if p.isAbsolute then p else dir / p
          if !(← full.pathExists) then
            violations := violations.push ⟨"ATIF-MEDIA-001", m.pointer, s!"media file not found: {m.path}"⟩
    return (violations, out.warnings)

def validate (interp : Interp) (path : String) (filesystem : Bool) : IO Json := do
  let (violations, warnings) ← check interp (← readDoc path) filesystem
  return Json.mkObj [
    ("valid", violations.isEmpty),
    ("violations", Json.arr (violations.map (·.toJson))),
    ("warnings", Json.arr (warnings.map (·.toJson)))]

def sftFilterOp (interp : Interp) (path : String) : IO Json := do
  match ← readDoc path with
  | .error e => throw (IO.userError e)
  | .ok (_, j) =>
    let (t, out) := (validateTrajectory interp [] "" false j).run {}
    if !out.violations.isEmpty then throw (IO.userError "document is not valid; sft_filter is undefined")
    let some t := t | throw (IO.userError "document is not valid")
    let ids := (sftFilter t.steps).filterMap (·.stepId)
    return Json.mkObj [("step_ids", Json.arr (ids.toArray.map (fun (i : Int) => (i : Json))))]

def capabilities (version : String) (interp : Interp) : Json :=
  Json.mkObj [
    ("name", "atif-lean"),
    ("version", version),
    ("description", "Lean 4 reference model of the ATIF RFC (oracle)"),
    ("spec_versions", Json.arr ((List.range 9).toArray.map (fun i => Json.str s!"1.{i}"))),
    ("roles", Json.arr #["validator", "consumer"]),
    ("ops", Json.arr #["capabilities", "validate", "sft_filter", "shutdown"]),
    ("profiles", Json.arr #["core", "multimodal", "audio", "subagents", "filesystem", "consumer-semantics"]),
    ("reports_rule_ids", true),
    ("interpretations", interp.toJson)]

/-- What the command-line arguments set: how to answer the open questions, and the version
`capabilities` reports (the atif-tck release the oracle ships in; "dev" otherwise). -/
structure Options where
  interp : Interp := {}
  version : String := "dev"

def handle (o : Options) (req : Json) : IO Json := do
  let interp := o.interp
  let op := (req.getObjStr? "op").getD ""
  let path := (req.getObjStr? "path").getD ""
  let fs := ((req.getObjValD "options").getObjBool? "filesystem").getD false
  match op with
  | "capabilities" => return capabilities o.version interp
  | "validate" => validate interp path fs
  | "sft_filter" => sftFilterOp interp path
  | "shutdown" => return Json.mkObj []
  | other => throw (IO.userError s!"unsupported op '{other}'")

/-- Answers one request line: the response line, without the trailing newline. -/
def respond (o : Options) (line : String) : IO String := do
  match Json.parse line with
  | .error e => return (Json.mkObj [("id", Json.null), ("ok", false), ("error", s!"bad request: {e}")]).compress
  | .ok req =>
    let id := req.getObjValD "id"
    try
      let r ← handle o req
      return (Json.mkObj [("id", id), ("ok", true), ("result", r)]).compress
    catch e =>
      return (Json.mkObj [("id", id), ("ok", false), ("error", toString e)]).compress

/-- With `--lenient`, settings the oracle cannot emulate are skipped; `capabilities` then reports
the oracle's own answer for them, so the runner can tell which cases are inconclusive. -/
def parseArgs (lenient : Bool) : List String → Options → Except String Options
  | [], o => pure o
  | "--lenient" :: rest, o => parseArgs true rest o
  | "--tck-version" :: v :: rest, o => parseArgs lenient rest { o with version := v }
  | "--interp" :: kv :: rest, o =>
    match o.interp.parseSetting kv with
    | .ok i' => parseArgs lenient rest { o with interp := i' }
    | .error e => if lenient then parseArgs lenient rest o else throw e
  | a :: _, _ => throw s!"unknown argument {a}"


/-- The oracle as a C function: `args` holds the command-line arguments (`--interp AMB-xxx=value`,
`--lenient`, `--tck-version V`), one per line, and `line` one request; the result is the response line. -/
@[export atif_oracle_handle]
def handleLine (args : String) (line : String) : IO String := do
  let argv := (args.splitOn "\n").filter (!·.isEmpty)
  match parseArgs (argv.contains "--lenient") argv {} with
  | .error e => return (Json.mkObj [("id", Json.null), ("ok", false), ("error", e)]).compress
  | .ok o => respond o line

end Atif.Adapter
