/-!
# ISO 8601 timestamps (AMB-009 = "iso8601-extended")

Accepted: ISO 8601 extended-format calendar date and time of day,

    YYYY-MM-DD "T" hh:mm[:ss[(.|,)f+]] [Z | ±hh[:mm] | ±hhmm]

with range checks (month length and leap years, hour 0–23, minute 0–59, second 0–60).
Rejected: date only, basic format, space separator, lowercase designators, hour 24.
-/
namespace Atif.V1.Timestamp

private def digitVal (c : Char) : Option Nat :=
  if c.isDigit then some (c.toNat - '0'.toNat) else none

/-- Read exactly `n` digits. -/
private def digits : Nat → List Char → Option (Nat × List Char)
  | 0, cs => some (0, cs)
  | n + 1, c :: cs => do
    let d ← digitVal c
    let (rest, cs') ← digits n cs
    pure (d * 10 ^ n + rest, cs')
  | _ + 1, [] => none

private def isLeap (y : Nat) : Bool := (y % 4 == 0 && y % 100 != 0) || y % 400 == 0

private def daysIn (y m : Nat) : Nat :=
  match m with
  | 1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
  | 4 | 6 | 9 | 11 => 30
  | 2 => if isLeap y then 29 else 28
  | _ => 0

private def expect (c : Char) : List Char → Option (List Char)
  | x :: xs => if x == c then some xs else none
  | [] => none

private def fraction : List Char → Option (List Char)
  | c :: cs =>
    if c == '.' || c == ',' then
      let ds := cs.takeWhile Char.isDigit
      if ds.isEmpty then none else some (cs.dropWhile Char.isDigit)
    else some (c :: cs)
  | [] => some []

private def zone : List Char → Bool
  | [] => true
  | ['Z'] => true
  | s :: rest =>
    if s == '+' || s == '-' then
      match digits 2 rest with
      | some (h, []) => h ≤ 23
      | some (h, ':' :: rest') =>
        match digits 2 rest' with
        | some (m, []) => h ≤ 23 && m ≤ 59
        | _ => false
      | some (h, rest') =>
        match digits 2 rest' with
        | some (m, []) => h ≤ 23 && m ≤ 59
        | _ => false
      | none => false
    else false

def valid (s : String) : Bool := Option.isSome <| Id.run do
  let cs := s.toList
  let some (y, cs) := digits 4 cs | return none
  let some cs := expect '-' cs | return none
  let some (mo, cs) := digits 2 cs | return none
  let some cs := expect '-' cs | return none
  let some (d, cs) := digits 2 cs | return none
  let some cs := expect 'T' cs | return none
  let some (h, cs) := digits 2 cs | return none
  let some cs := expect ':' cs | return none
  let some (mi, cs) := digits 2 cs | return none
  let (sec, cs) := match cs with
    | ':' :: rest => match digits 2 rest with
      | some (sv, rest') => (some sv, fraction rest')
      | none => (some 99, none)
    | _ => (none, some cs)
  let some cs := cs | return none
  if !(mo ≥ 1 && mo ≤ 12 && d ≥ 1 && d ≤ daysIn y mo && h ≤ 23 && mi ≤ 59) then return none
  if let some sv := sec then if sv > 60 then return none
  if !zone cs then return none
  return some ()

end Atif.V1.Timestamp
