import Atif.Adapter
import Atif.V1.Rules
import Atif.V2.Rules

/-!
# `atif-check-cases`: is every expected verdict fair to every correct implementation?

    atif-check-cases [CASES_DIR]

The runner skips a case only when an adapter's answer to an open question contradicts the case's
`assumes`. So a case is fair only if, under *every* combination of answers it does not skip, the
oracle

1. gives the expected verdict (else some correct implementation fails it), and
2. for an invalid case, reports every expected rule ID (else an implementation that reports rule
   IDs fails it), and
3. for an invalid case, reports no rule beyond the expected ones. Every invalid case expects one
   rule, so this lets an implementation stop at its first violation (the protocol allows it).

This checks all three exhaustively, over every interpretation the oracle can take (31,104 of them).
Questions the oracle answers only one way, or not at all, cannot be varied; the output lists them.

Exit status: 0 when every case passes all three, 1 otherwise, 2 for a usage or read error.
-/
open Atif Atif.V1 Atif.Adapter

structure Case where
  id : String
  status : String
  input : System.FilePath
  filesystem : Bool
  assumes : List (String × String)
  valid : Bool
  rules : List String

def strings : Json → List String
  | .arr xs => xs.toList.filterMap fun | .str s => some s | _ => none
  | _ => []

def readCases (manifest : System.FilePath) : IO (List Case) := do
  let j ← IO.ofExcept (Json.parse (← IO.FS.readFile manifest))
  let dir := manifest.parent.getD "."
  let .arr cs := j.getObjValD "cases" | throw (IO.userError s!"{manifest}: no cases")
  return cs.toList.filterMap fun c =>
    let expect := c.getObjValD "expect"
    match c.getObjStr? "id", c.getObjStr? "input", expect.getObjBool? "valid" with
    | some id, some input, some valid =>
      let assumes := match c.getObjValD "assumes" with
        | .obj kvs => kvs.toList.filterMap fun (k, v) => match v with | .str s => some (k, s) | _ => none
        | _ => []
      some { id, input := dir / input, valid, assumes,
             status := (c.getObjStr? "status").getD "verified",
             filesystem := ((c.getObjValD "options").getObjBool? "filesystem").getD false,
             rules := strings (expect.getObjValD "violations") }
    | _, _, _ => none

/-- The answers shared by every interpretation in `failing` that some passing one does not share:
where the problem lies. -/
def culprits (failing passing : Array Interp) : List String :=
  let keys := (Interp.answers {}).map (·.1)
  keys.filterMap fun k =>
    let vals (is : Array Interp) := (is.toList.filterMap fun i => (Interp.answers i).lookup k).eraseDups
    let f := vals failing
    let p := vals passing
    if f.all p.contains && p.all f.contains then none
    else some s!"{k}∈\{{",".intercalate f}}"

def describe (failing passing : Array Interp) : String :=
  match culprits failing passing with
  | cs@(_ :: _) => if passing.isEmpty then "under every interpretation" else s!"when {" ".intercalate cs}"
  | [] => "under every interpretation"

inductive Section | unfair | multi | spec
  deriving BEq

structure Finding where
  part : Section
  text : String

/-- The files beside a directory case's `trajectory.json`, relative to it: what the filesystem
profile can find. -/
def filesBeside (input : System.FilePath) : IO (List String) := do
  if !(← input.isDir) then return []
  let pre := input.toString ++ "/"
  return (← input.walkDir).toList.filterMap fun p =>
    if p.toString.startsWith pre then some (p.toString.drop pre.length).toString else none

def caseEnv (c : Case) (files : List String) : Rules.Env :=
  { filesystem := c.filesystem
    fileExists := fun p => files.contains (if p.startsWith "./" then (p.drop 2).toString else p) }

/-- An ATIF v2.0 case: the same fairness checks over the v2 interpretations (`Interp2.all`), and
the checker compared with the v2 specification (`Atif.V2.Rules`). -/
def checkCaseV2 (c : Case) : IO (List Finding) := do
  let interps := V2.Interp2.all.filter (V2.Interp2.compatible c.assumes)
  if interps.isEmpty then
    return [⟨.unfair, s!"{c.id}: no interpretation the oracle can take satisfies assumes {c.assumes}"⟩]
  let text ← IO.FS.readFile c.input
  let mut wrong : Array V2.Interp2 := #[]; let mut right : Array V2.Interp2 := #[]
  let mut missing : Array V2.Interp2 := #[]; let mut complete : Array V2.Interp2 := #[]
  let mut extra : List String := []
  let mut differ : Array V2.Interp2 := #[]; let mut same : Array V2.Interp2 := #[]
  let mut onlyChecker : List String := []; let mut onlySpec : List String := []
  for i in interps do
    let (vs, _) := V2.check i text
    let reported := (vs.toList.map (·.rule)).eraseDups
    let specified := V2.Rules.violations i text
    if reported.all specified.contains && specified.all reported.contains then same := same.push i
    else
      differ := differ.push i
      onlyChecker := (onlyChecker ++ reported.filter (!specified.contains ·)).eraseDups
      onlySpec := (onlySpec ++ specified.filter (!reported.contains ·)).eraseDups
    if vs.isEmpty != c.valid then wrong := wrong.push i else right := right.push i
    if !c.valid && !vs.isEmpty then
      if c.rules.all reported.contains then complete := complete.push i else missing := missing.push i
      extra := (extra ++ reported.filter (!c.rules.contains ·)).eraseDups
  let verdict := if c.valid then "valid" else "invalid"
  let mut out := []
  if !differ.isEmpty then
    out := out ++ [⟨.spec, s!"{c.id}: the oracle reports {onlyChecker} and the specification {onlySpec} beyond each other {describe2 differ same} ({differ.size}/{interps.length})"⟩]
  if !wrong.isEmpty then
    out := out ++ [⟨.unfair, s!"{c.id} [{c.status}]: expected {verdict}, but the oracle disagrees {describe2 wrong right} ({wrong.size}/{interps.length} interpretations)"⟩]
  if !missing.isEmpty then
    out := out ++ [⟨.unfair, s!"{c.id} [{c.status}]: rejected without the expected {c.rules} {describe2 missing complete} ({missing.size}/{interps.length})"⟩]
  if !extra.isEmpty then
    out := out ++ [⟨.multi, s!"{c.id} [{c.status}]: also breaks {extra.mergeSort} besides the expected {c.rules}"⟩]
  return out
where
  describe2 (failing passing : Array V2.Interp2) : String :=
    let keys := (V2.Interp2.answers {}).map (·.1)
    let cs := keys.filterMap fun k =>
      let vals (is : Array V2.Interp2) := (is.toList.filterMap fun i => (V2.Interp2.answers i).lookup k).eraseDups
      let f := vals failing
      let p := vals passing
      if f.all p.contains && p.all f.contains then none else some s!"{k}∈\{{",".intercalate f}}"
    if cs.isEmpty || passing.isEmpty then "under every interpretation" else s!"when {" ".intercalate cs}"

def checkCase (c : Case) : IO (List Finding) := do
  if c.input.toString.endsWith ".jsonl" then return ← checkCaseV2 c
  let interps := Interp.all.filter (Interp.compatible c.assumes)
  if interps.isEmpty then
    return [⟨.unfair, s!"{c.id}: no interpretation the oracle can take satisfies assumes {c.assumes}"⟩]
  let doc ← readDoc c.input
  let env := caseEnv c (← filesBeside c.input)
  let json := doc.map (·.2)
  let mut differ := #[]; let mut same := #[]
  let mut onlyChecker : List String := []; let mut onlySpec : List String := []
  let mut wrong := #[]; let mut right := #[]
  let mut missing := #[]; let mut complete := #[]
  let mut extra : List String := []
  for i in interps do
    let (vs, _) ← check i doc c.filesystem
    let reported := (vs.toList.map (·.rule)).eraseDups
    let specified := Rules.violations i env json
    if reported.all specified.contains && specified.all reported.contains then same := same.push i
    else
      differ := differ.push i
      onlyChecker := (onlyChecker ++ reported.filter (!specified.contains ·)).eraseDups
      onlySpec := (onlySpec ++ specified.filter (!reported.contains ·)).eraseDups
    if vs.isEmpty != c.valid then wrong := wrong.push i else right := right.push i
    if !c.valid && !vs.isEmpty then
      if c.rules.all reported.contains then complete := complete.push i else missing := missing.push i
      extra := (extra ++ reported.filter (!c.rules.contains ·)).eraseDups
  let verdict := if c.valid then "valid" else "invalid"
  let mut out := []
  if !differ.isEmpty then
    out := out ++ [⟨.spec, s!"{c.id}: the oracle reports {onlyChecker} and the specification {onlySpec} beyond each other {describe differ same} ({differ.size}/{interps.length})"⟩]
  if !wrong.isEmpty then
    out := out ++ [⟨.unfair, s!"{c.id} [{c.status}]: expected {verdict}, but the oracle disagrees {describe wrong right} ({wrong.size}/{interps.length} interpretations)"⟩]
  if !missing.isEmpty then
    out := out ++ [⟨.unfair, s!"{c.id} [{c.status}]: rejected without the expected {c.rules} {describe missing complete} ({missing.size}/{interps.length})"⟩]
  if !extra.isEmpty then
    out := out ++ [⟨.multi, s!"{c.id} [{c.status}]: also breaks {extra.mergeSort} besides the expected {c.rules}"⟩]
  return out

/-- The open questions this check varies: those the oracle can answer more than one way. -/
def explored : List String :=
  (Interp.answers {}).map (·.1) |>.filter fun k =>
    ((Interp.all.filterMap fun i => (Interp.answers i).lookup k).eraseDups).length > 1

/-- The AMB-xxx ids in `spec/v1.8/ambiguities.md`. -/
def questions (file : System.FilePath) : IO (List String) := do
  let text ← IO.FS.readFile file
  return ((text.splitOn "| AMB-").drop 1).filterMap (fun part => (part.take 3).toString.toNat?.map (fun _ => s!"AMB-{part.take 3}")) |>.eraseDups

/-! ## Mutated documents

The cases do not reach every place where the oracle's checker and the specification could
differ, so each case document is also mutated, one field at a time, and the two compared on the
result: under the default interpretation and under every change of one answer from it. -/

inductive PathStep | key (k : String) | index (i : Nat)

def PathStep.render : PathStep → String | .key k => k | .index i => toString i

/-- The path of every value inside `j`. -/
partial def paths : Json → List (List PathStep)
  | .obj kvs => kvs.toList.flatMap fun (k, v) => [.key k] :: (paths v).map (.key k :: ·)
  | .arr xs => xs.toList.zipIdx.flatMap fun (v, i) => [.index i] :: (paths v).map (.index i :: ·)
  | _ => []

/-- Replaces (`some`) or deletes (`none`) the value at a path. -/
partial def update (j : Json) (path : List PathStep) (v : Option Json) : Json :=
  match path, j with
  | [.key k], .obj kvs => .obj (match v with | some x => kvs.insert k x | none => kvs.erase k)
  | [.index i], .arr xs => match v with
    | some x => .arr (xs.set! i x)
    | none => .arr (xs.eraseIdxIfInBounds i)
  | .key k :: rest, .obj kvs => match kvs.get? k with
    | some c => .obj (kvs.insert k (update c rest v))
    | none => j
  | .index i :: rest, .arr xs => if h : i < xs.size then .arr (xs.set! i (update xs[i] rest v)) else j
  | _, _ => j

def replacements : List (String × Option Json) :=
  [("deleted", none), ("null", some .null), ("7", some (.num 7)), ("-1", some (.num (JsonNumber.fromInt (-1)))),
   ("1.5", some (.num ⟨15, 1⟩)), ("\"x\"", some (.str "x")), ("[]", some (.arr #[])), ("{}", some (Json.mkObj [])),
   ("true", some (.bool true))]

/-- The default interpretation, and every change of one answer from it. -/
def nearDefault : List Interp :=
  let d : Interp := {}
  let base := Interp.answers d
  Interp.all.filter fun i => ((Interp.answers i).filter (fun kv => !base.contains kv)).length ≤ 1

/-- Each difference between the checker and the specification on mutations of one case: the rules
only the checker reports, only the specification does, and an example. -/
def mutationDiffsOf (interps : List Interp) (c : Case) : IO (List (List String × List String × String)) := do
  let mut seen : List (List String × List String) := []
  let mut out := []
  if let some (file, j) := (← readDoc c.input).toOption then
    let env := caseEnv c (← filesBeside c.input)
    for path in paths j do
      for (name, v) in replacements do
        let doc := update j path v
        for i in interps do
          let (vs, _) ← check i (.ok (file, doc)) c.filesystem
          let reported := (vs.toList.map (·.rule)).eraseDups
          let specified := Rules.violations i env (.ok doc)
          let onlyChecker := reported.filter (!specified.contains ·)
          let onlySpec := specified.filter (!reported.contains ·)
          if !(onlyChecker.isEmpty && onlySpec.isEmpty) && !seen.contains (onlyChecker, onlySpec) then
            seen := (onlyChecker, onlySpec) :: seen
            let changed := (Interp.answers i).filter (fun kv => !(Interp.answers {}).contains kv)
            out := out ++ [(onlyChecker, onlySpec,
              s!"oracle {onlyChecker}, specification {onlySpec}: {c.id} with /{"/".intercalate (path.map (·.render))} {name} {changed}")]
  return out

/-! ### ATIF v2 mutations

Every field of every record replaced or deleted (as above, one at a time), and every line deleted,
repeated, or swapped with the next: the cross-record rules depend on which records there are and
in what order. -/

/-- The v2 default interpretation, and every change of one answer from it. -/
def nearDefault2 : List V2.Interp2 :=
  let base := V2.Interp2.answers {}
  V2.Interp2.all.filter fun i => ((V2.Interp2.answers i).filter (fun kv => !base.contains kv)).length ≤ 1

/-- The mutated texts of a v2 document, each with a description. -/
def mutations2 (text : String) : List (String × String) :=
  let lines := text.splitOn "\n"
  let join (ls : List String) := "\n".intercalate ls
  let fieldMuts := lines.zipIdx.flatMap fun (l, n) =>
    match Json.parse l with
    | .ok j => (paths j).flatMap fun path => replacements.map fun (name, v) =>
        (join (lines.set n (update j path v).compress),
         s!"line {n + 1} /{"/".intercalate (path.map (·.render))} {name}")
    | .error _ => []
  let lineMuts := (List.range lines.length).flatMap fun n =>
    [(join (lines.eraseIdx n), s!"line {n + 1} deleted"),
     (join ((lines.take (n + 1)) ++ (lines.drop n)), s!"line {n + 1} repeated")] ++
    (if n > 1 then
      [(join ((lines.take 1) ++ [lines[n]!] ++ ((lines.drop 1).eraseIdx (n - 1))), s!"line {n + 1} moved to line 2")]
     else []) ++
    (if n + 1 < lines.length then
      [(join ((lines.eraseIdx n) ++ [lines[n]!]), s!"line {n + 1} moved to the end")]
     else []) ++
    (if n + 1 < lines.length then
      [(join ((lines.take n) ++ [lines[n + 1]!, lines[n]!] ++ lines.drop (n + 2)), s!"lines {n + 1} and {n + 2} swapped")]
     else [])
  fieldMuts ++ lineMuts

def mutationDiffsOf2 (c : Case) : IO (List (List String × List String × String)) := do
  let text ← IO.FS.readFile c.input
  let mut seen : List (List String × List String) := []
  let mut out := []
  for (doc, what) in mutations2 text do
    for i in nearDefault2 do
      let (vs, _) := V2.check i doc
      let reported := (vs.toList.map (·.rule)).eraseDups
      let specified := V2.Rules.violations i doc
      let onlyChecker := reported.filter (!specified.contains ·)
      let onlySpec := specified.filter (!reported.contains ·)
      if !(onlyChecker.isEmpty && onlySpec.isEmpty) && !seen.contains (onlyChecker, onlySpec) then
        seen := (onlyChecker, onlySpec) :: seen
        let changed := (V2.Interp2.answers i).filter (fun kv => !(V2.Interp2.answers {}).contains kv)
        out := out ++ [(onlyChecker, onlySpec, s!"oracle {onlyChecker}, specification {onlySpec}: {c.id} with {what} {changed}")]
  return out

/-- Runs `f` on every case at once, one task each. -/
def parallel (cases : List Case) (f : Case → IO α) : IO (List α) := do
  let tasks ← cases.mapM fun c => IO.asTask (f c)
  tasks.mapM fun t => do IO.ofExcept (← IO.wait t)

def mutationDiffs (cases : List Case) : IO (List String) := do
  let interps := nearDefault
  let all := (← parallel cases fun c =>
    if c.input.toString.endsWith ".jsonl" then mutationDiffsOf2 c else mutationDiffsOf interps c).flatten
  let mut seen : List (List String × List String) := []
  let mut out := []
  for (a, b, text) in all do
    if !seen.contains (a, b) then
      seen := (a, b) :: seen
      out := out ++ [text]
  return out

def main (args : List String) : IO UInt32 := do
  let root : System.FilePath := args.headD "../cases"
  let manifests := #[root / "v1" / "generated" / "manifest.json", root / "v1" / "candidates" / "manifest.json",
    root / "v2" / "generated" / "manifest.json", root / "v2" / "upstream" / "manifest.json"]
  try
    let present ← manifests.toList.filterM (·.pathExists)
    let cases ← present.foldlM (fun acc m => return acc ++ (← readCases m)) []
    -- Mutated: every v1 case, and the valid v2 cases (the invalid ones are mutations of them).
    let mutated := cases.filter fun c => !c.input.toString.endsWith ".jsonl" || c.valid
    let findings := ((← parallel cases checkCase).flatten).toArray
    let unfair := findings.filter (·.part == .unfair)
    let multi := findings.filter (·.part == .multi)
    let spec := findings.filter (·.part == .spec)
    IO.println s!"{cases.length} cases, each under every interpretation it does not skip (of {Interp.all.length} for ATIF v1, {V2.Interp2.all.length} for v2)"
    let unexplored := (← questions (root / ".." / "spec" / "v1.8" / "ambiguities.md")).filter (!explored.contains ·)
    let unexplored2 := (← questions (root / ".." / "spec" / "v2.0" / "ambiguities.md")).filter
      (fun q => !(V2.Interp2.answers {}).any (fun (k, _) => k == q && q != "AMB-109"))
    IO.println s!"Varied: {", ".intercalate explored}; for v2: {", ".intercalate (((V2.Interp2.answers {}).map (·.1)).filter (· != "AMB-109"))}"
    IO.println s!"Not varied (the oracle has one answer or none, so a case that depends on these without assuming them goes unnoticed): {", ".intercalate (unexplored ++ unexplored2)}"
    IO.println s!"\nUnfair to some correct implementation: {unfair.size}"
    for f in unfair do IO.println s!"  {f.text}"
    IO.println s!"\nInvalid cases that break more than the expected rules: {multi.size}"
    for f in multi do IO.println s!"  {f.text}"
    IO.println s!"\nWhere the oracle and the specification (Atif.V1.Rules, Atif.V2.Rules) disagree: {spec.size}"
    for f in spec do IO.println s!"  {f.text}"
    let diffs ← mutationDiffs mutated
    IO.println s!"\nWhere they disagree on mutated documents (one example of each difference): {diffs.length}"
    for m in diffs do IO.println s!"  {m}"
    return if findings.isEmpty && diffs.isEmpty then 0 else 1
  catch e =>
    IO.eprintln s!"error: {e}"
    return 2
