import Atif

/-!
# `atif-lean`: the Lean oracle as a conformance adapter

Speaks the adapter protocol (`protocol/adapter-protocol.md`): one JSON request per line on
stdin, one JSON response per line on stdout.

    atif-lean [--interp AMB-xxx=value]...
-/
open Lean Atif

def isUrl (p : String) : Bool :=
  let lower := p.toLower
  (lower.splitOn "://").length > 1 || lower.startsWith "data:"

def readDoc (path : System.FilePath) : IO (Except String (System.FilePath × Json)) := do
  let file ← if ← path.isDir then pure (path / "trajectory.json") else pure path
  let text ← IO.FS.readFile file
  return (Json.parse text).map (fun j => (file, j))

def validate (interp : Interp) (path : String) (filesystem : Bool) : IO Json := do
  match ← readDoc path with
  | .error e =>
    let v : Violation := ⟨"ATIF-JSON-001", "", s!"not valid JSON: {e}"⟩
    return Json.mkObj [("valid", false), ("violations", Json.arr #[v.toJson]), ("warnings", Json.arr #[])]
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
    return Json.mkObj [
      ("valid", violations.isEmpty),
      ("violations", Json.arr (violations.map (·.toJson))),
      ("warnings", Json.arr (out.warnings.map (·.toJson)))]

def sftFilterOp (interp : Interp) (path : String) : IO Json := do
  match ← readDoc path with
  | .error e => throw (IO.userError e)
  | .ok (_, j) =>
    let (t, out) := (validateTrajectory interp [] "" false j).run {}
    if !out.violations.isEmpty then throw (IO.userError "document is not valid; sft_filter is undefined")
    let some t := t | throw (IO.userError "document is not valid")
    let ids := (sftFilter t.steps).filterMap (·.stepId)
    return Json.mkObj [("step_ids", Json.arr (ids.toArray.map (fun i => toJson i)))]

def capabilities (interp : Interp) : Json :=
  Json.mkObj [
    ("name", "atif-lean"),
    ("version", "0.1.0"),
    ("description", "Lean 4 reference model of the ATIF RFC (oracle)"),
    ("spec_versions", Json.arr ((List.range 9).toArray.map (fun i => Json.str s!"1.{i}"))),
    ("roles", Json.arr #["validator", "consumer"]),
    ("ops", Json.arr #["capabilities", "validate", "sft_filter", "shutdown"]),
    ("profiles", Json.arr #["core", "multimodal", "audio", "subagents", "filesystem", "consumer-semantics"]),
    ("reports_rule_ids", true),
    ("interpretations", interp.toJson)]

def handle (interp : Interp) (req : Json) : IO Json := do
  let op := (req.getObjValAs? String "op").toOption.getD ""
  let path := (req.getObjValAs? String "path").toOption.getD ""
  let fs := (req.getObjValD "options" |>.getObjValAs? Bool "filesystem").toOption.getD false
  match op with
  | "capabilities" => return capabilities interp
  | "validate" => validate interp path fs
  | "sft_filter" => sftFilterOp interp path
  | "shutdown" => return Json.mkObj []
  | other => throw (IO.userError s!"unsupported op '{other}'")

partial def loop (interp : Interp) (stdin : IO.FS.Stream) (stdout : IO.FS.Stream) : IO Unit := do
  let line ← stdin.getLine
  if line.isEmpty then return
  let line := line.trimAscii.toString
  if line.isEmpty then loop interp stdin stdout else
  let resp ← match Json.parse line with
    | .error e => pure (Json.mkObj [("id", Json.null), ("ok", false), ("error", s!"bad request: {e}")])
    | .ok req =>
      let id := req.getObjValD "id"
      try
        let r ← handle interp req
        pure (Json.mkObj [("id", id), ("ok", true), ("result", r)])
      catch e =>
        pure (Json.mkObj [("id", id), ("ok", false), ("error", toString e)])
  stdout.putStrLn resp.compress
  stdout.flush
  let op := match Json.parse line with
    | .ok req => (req.getObjValAs? String "op").toOption.getD ""
    | .error _ => ""
  if op == "shutdown" then return
  loop interp stdin stdout

/-- With `--lenient`, settings the oracle cannot emulate are skipped; `capabilities` then reports
the oracle's own answer for them, so the runner can tell which cases are inconclusive. -/
def parseArgs (lenient : Bool) : List String → Interp → Except String Interp
  | [], i => pure i
  | "--lenient" :: rest, i => parseArgs true rest i
  | "--interp" :: kv :: rest, i =>
    match i.parseSetting kv with
    | .ok i' => parseArgs lenient rest i'
    | .error e => if lenient then parseArgs lenient rest i else throw e
  | a :: _, _ => throw s!"unknown argument {a}"

def main (args : List String) : IO UInt32 := do
  match parseArgs (args.contains "--lenient") args {} with
  | .error e => IO.eprintln e; return 2
  | .ok interp =>
    loop interp (← IO.getStdin) (← IO.getStdout)
    return 0
