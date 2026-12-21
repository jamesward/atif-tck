import Atif.Adapter

/-!
# `atif-lean`: the Lean oracle as a conformance adapter

Speaks the adapter protocol (`protocol/adapter-protocol.md`): one JSON request per line on
stdin, one JSON response per line on stdout.

    atif-lean [--interp AMB-xxx=value]... [--tck-version V]
-/
open Atif Atif.V1 Atif.Adapter

partial def loop (o : Options) (stdin : IO.FS.Stream) (stdout : IO.FS.Stream) : IO Unit := do
  let line ← stdin.getLine
  if line.isEmpty then return
  let line := line.trimAscii.toString
  if line.isEmpty then loop o stdin stdout else
  stdout.putStrLn (← respond o line)
  stdout.flush
  let op := match Json.parse line with
    | .ok req => (req.getObjStr? "op").getD ""
    | .error _ => ""
  if op == "shutdown" then return
  loop o stdin stdout

def main (args : List String) : IO UInt32 := do
  match parseArgs (args.contains "--lenient") args {} with
  | .error e => IO.eprintln e; return 2
  | .ok o =>
    loop o (← IO.getStdin) (← IO.getStdout)
    return 0
