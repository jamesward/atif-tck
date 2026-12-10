import Atif.Adapter

/-!
# `atif-check-cases`: is every expected verdict fair to every correct implementation?

    atif-check-cases [CASES_DIR]

The runner skips a case only when an adapter's answer to an open question contradicts the case's
`assumes`. So a case is fair only if, under *every* combination of answers it does not skip, the
oracle

1. gives the expected verdict (else some correct implementation fails it), and
2. for an invalid case, reports every expected rule ID (else an implementation that reports rule
   IDs fails it).

This checks both exhaustively, over every interpretation the oracle can take (31,104 of them).
Questions the oracle answers only one way, or not at all, cannot be varied; the output lists them.
3. for an invalid case, reports no rule beyond the expected ones. Every invalid case expects one
   rule, so this lets an implementation stop at its first violation (the protocol allows it).

Exit status: 0 when every case passes all three, 1 otherwise, 2 for a usage or read error.
-/
open Atif Atif.Adapter

/-- Every interpretation the oracle can take (AMB-011 bounded to the RFC's versions, 1.0–1.8). -/
def allInterps : Array Interp := Id.run do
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
  return out

def answers (i : Interp) : List (String × String) :=
  match i.toJson with
  | .obj kvs => kvs.toList.filterMap fun (k, v) => match v with | .str s => some (k, s) | _ => none
  | _ => []

/-- Does the runner run a case assuming `assumes` against an adapter declaring `i`? -/
def compatible (assumes : List (String × String)) (i : Interp) : Bool :=
  let a := answers i
  assumes.all fun (k, v) => match a.lookup k with
    | some x => (v.splitOn "|").contains x
    | none => false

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
  let keys := (answers {}).map (·.1)
  keys.filterMap fun k =>
    let vals (is : Array Interp) := (is.toList.filterMap fun i => (answers i).lookup k).eraseDups
    let f := vals failing
    let p := vals passing
    if f.all p.contains && p.all f.contains then none
    else some s!"{k}∈\{{",".intercalate f}}"

def describe (failing passing : Array Interp) : String :=
  match culprits failing passing with
  | cs@(_ :: _) => if passing.isEmpty then "under every interpretation" else s!"when {" ".intercalate cs}"
  | [] => "under every interpretation"

structure Finding where
  unfair : Bool
  text : String

def checkCase (c : Case) : IO (List Finding) := do
  let interps := allInterps.filter (compatible c.assumes)
  if interps.isEmpty then
    return [⟨true, s!"{c.id}: no interpretation the oracle can take satisfies assumes {c.assumes}"⟩]
  let doc ← readDoc c.input
  let mut wrong := #[]; let mut right := #[]
  let mut missing := #[]; let mut complete := #[]
  let mut extra : List String := []
  for i in interps do
    let (vs, _) ← check i doc c.filesystem
    let reported := (vs.toList.map (·.rule)).eraseDups
    if vs.isEmpty != c.valid then wrong := wrong.push i else right := right.push i
    if !c.valid && !vs.isEmpty then
      if c.rules.all reported.contains then complete := complete.push i else missing := missing.push i
      extra := (extra ++ reported.filter (!c.rules.contains ·)).eraseDups
  let verdict := if c.valid then "valid" else "invalid"
  let mut out := []
  if !wrong.isEmpty then
    out := out ++ [⟨true, s!"{c.id} [{c.status}]: expected {verdict}, but the oracle disagrees {describe wrong right} ({wrong.size}/{interps.size} interpretations)"⟩]
  if !missing.isEmpty then
    out := out ++ [⟨true, s!"{c.id} [{c.status}]: rejected without the expected {c.rules} {describe missing complete} ({missing.size}/{interps.size})"⟩]
  if !extra.isEmpty then
    out := out ++ [⟨false, s!"{c.id} [{c.status}]: also breaks {extra.mergeSort} besides the expected {c.rules}"⟩]
  return out

/-- The open questions this check varies: those the oracle can answer more than one way. -/
def explored : List String :=
  (answers {}).map (·.1) |>.filter fun k =>
    ((allInterps.toList.filterMap fun i => (answers i).lookup k).eraseDups).length > 1

/-- The AMB-xxx ids in `spec/ambiguities.md`. -/
def questions (file : System.FilePath) : IO (List String) := do
  let text ← IO.FS.readFile file
  return ((text.splitOn "| AMB-").drop 1).filterMap (fun part => (part.take 3).toString.toNat?.map (fun _ => s!"AMB-{part.take 3}")) |>.eraseDups

def main (args : List String) : IO UInt32 := do
  let root : System.FilePath := args.headD "../cases"
  let manifests := #[root / "generated" / "manifest.json", root / "candidates" / "manifest.json"]
  try
    let cases ← manifests.toList.foldlM (fun acc m => return acc ++ (← readCases m)) []
    let mut findings : Array Finding := #[]
    for c in cases do
      findings := findings ++ (← checkCase c)
    let unfair := findings.filter (·.unfair)
    let multi := findings.filter (!·.unfair)
    IO.println s!"{cases.length} cases, each under every interpretation it does not skip (of {allInterps.size})"
    let unexplored := (← questions (root / ".." / "spec" / "ambiguities.md")).filter (!explored.contains ·)
    IO.println s!"Varied: {", ".intercalate explored}"
    IO.println s!"Not varied (the oracle has one answer or none, so a case that depends on these without assuming them goes unnoticed): {", ".intercalate unexplored}"
    IO.println s!"\nUnfair to some correct implementation: {unfair.size}"
    for f in unfair do IO.println s!"  {f.text}"
    IO.println s!"\nInvalid cases that break more than the expected rules: {multi.size}"
    for f in multi do IO.println s!"  {f.text}"
    return if findings.isEmpty then 0 else 1
  catch e =>
    IO.eprintln s!"error: {e}"
    return 2
