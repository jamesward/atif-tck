/-!
# ATIF semantic core

Only the parts of a trajectory that the RFC's cross-field rules talk about are modelled here.
The JSON layer (`Atif.V1.Validate`) decodes documents into these types; the rules over them are
stated as `Prop`s in `Atif.V1.Spec`, and the checker decides those same `Prop`s, so the checker and
the specification cannot drift apart.
-/
namespace Atif.V1

inductive Source where
  | system | user | agent
  deriving DecidableEq, Repr

structure Ref where
  trajectoryId   : Option String := none
  trajectoryPath : Option String := none
  sessionId      : Option String := none
  deriving DecidableEq, Repr

structure ObsResult where
  sourceCallId : Option String := none
  hasContent   : Bool := false
  refs         : List Ref := []
  deriving DecidableEq, Repr

structure Step where
  /-- `none` when `step_id` is missing or not an integer (reported separately). -/
  stepId          : Option Int
  source          : Option Source
  toolCallIds     : List String := []
  results         : List ObsResult := []
  hasMetrics      : Bool := false
  hasReasoning    : Bool := false
  llmCallCount    : Option Nat := none
  isCopiedContext : Option Bool := none
  /-- `extra.context_management.boundary = "replace"` on this step. -/
  boundaryReplace : Bool := false
  deriving DecidableEq, Repr

inductive Trajectory where
  | mk (trajectoryId : Option String) (steps : List Step) (subagents : List Trajectory)
  deriving Repr

namespace Trajectory
def trajectoryId : Trajectory → Option String | mk id _ _ => id
def steps        : Trajectory → List Step     | mk _ s _ => s
def subagents    : Trajectory → List Trajectory | mk _ _ s => s
end Trajectory

end Atif.V1
