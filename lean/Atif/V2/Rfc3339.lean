/-!
# RFC 3339 timestamps (ATIF v2.0 `Timestamp`)

RFC 3339 §5.6 `date-time`:

    full-date "T" partial-time time-offset
    full-date    = YYYY "-" MM "-" DD
    partial-time = hh ":" mm ":" ss ["." 1*DIGIT]
    time-offset  = "Z" / ("+" / "-") hh ":" mm

`T` and `Z` may be lower case (§5.6, NOTE). Seconds may be 60 (leap second, §5.7); the month
length and leap years are checked (§5.7). A space separator, a missing offset, or a missing
seconds field are not RFC 3339.
-/
namespace Atif.V2.Rfc3339

private def digitVal (c : Char) : Option Nat :=
  if c.isDigit then some (c.toNat - '0'.toNat) else none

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

private def expectCI (c : Char) : List Char → Option (List Char)
  | x :: xs => if x.toUpper == c then some xs else none
  | [] => none

private def fraction : List Char → Option (List Char)
  | '.' :: cs =>
    let rest := cs.dropWhile Char.isDigit
    if rest.length == cs.length then none else some rest
  | cs => some cs

private def offset : List Char → Bool
  | [c] => c.toUpper == 'Z'
  | s :: cs =>
    (s == '+' || s == '-') && (do
      let (h, cs) ← digits 2 cs
      let cs ← expect ':' cs
      let (m, cs) ← digits 2 cs
      pure (h ≤ 23 && m ≤ 59 && cs.isEmpty)).getD false
  | [] => false

def valid (s : String) : Bool :=
  (do
    let cs := s.toList
    let (y, cs) ← digits 4 cs
    let cs ← expect '-' cs
    let (mo, cs) ← digits 2 cs
    let cs ← expect '-' cs
    let (d, cs) ← digits 2 cs
    let cs ← expectCI 'T' cs
    let (h, cs) ← digits 2 cs
    let cs ← expect ':' cs
    let (mi, cs) ← digits 2 cs
    let cs ← expect ':' cs
    let (se, cs) ← digits 2 cs
    let cs ← fraction cs
    pure (1 ≤ mo && mo ≤ 12 && 1 ≤ d && d ≤ daysIn y mo && h ≤ 23 && mi ≤ 59 && se ≤ 60 && offset cs)
  ).getD false

end Atif.V2.Rfc3339
